//
//  ImageTo3DGuideMeshEngineTests.swift
//  MLXServeCoreTests
//
//  Contract 1.71.0 (AB-A-0403) — the engine pre-flight for the guide mesh on imageTo3D: a refiner that
//  requires one refuses a request without one, a surface that declares none refuses a request carrying
//  one, and a guide mesh in a frame the refiner does not take is refused — all before admission (the
//  package is never loaded). A declared guide mesh reaches the refiner intact, and the producer →
//  refiner chain on `.yUpFront` runs end to end through two lanes. Offline, mock packages.
//

import Foundation
import Synchronization
import Testing
import MLXToolKit
@testable import MLXServeCore

private func reconManifest(sourceRepo: String, surfaces: [ToolDescriptor]) -> PackageManifest {
    PackageManifest(
        license: LicenseDeclaration(weightLicense: .mit, portCodeLicense: .mit),
        provenance: Provenance(sourceRepo: sourceRepo, revision: "main", tier: 1),
        requirements: RequirementsManifest(
            footprints: [QuantFootprint(quant: .fp32, residentBytes: 1)],
            requiredBackends: [.metalGPU]),
        surfaces: surfaces)
}

/// Each test registers under its own weights repo, so the load counts of tests running in parallel
/// never mix.
private func mockConfig(_ test: String) -> StandardConfiguration { StandardConfiguration(weightsRepo: "mock/\(test)") }

private func unsupportedFeature(_ error: any Error) -> String? {
    guard case .unsupportedRequestFeature(let detail) = error as? PackageError else { return nil }
    return detail
}

private let photo = Image(format: .png, data: Data([1]), width: 64, height: 64)
private let rough = Mesh(data: Data([4, 5, 6]))

/// Loads per weights repo, so a test can prove a refusal came before admission (the package never
/// loaded).
private let loads = Mutex<[String: Int]>([:])
private func loadCount(_ test: String) -> Int { loads.withLock { $0["mock/\(test)", default: 0] } }

/// The Direct3D-V3 shape: guide-only, the guide mesh required in `.yUpFront`. Returns the guide's bytes
/// with a marker appended, in the guide's frame, so a test sees what crossed the engine.
@InferenceActor
private final class RefinerPackage: ModelPackage {
    typealias Configuration = StandardConfiguration
    nonisolated static var manifest: PackageManifest {
        reconManifest(sourceRepo: "mock/direct3d-v3", surfaces: [ImageTo3DContract.descriptor(
            name: "direct3d-v3", summary: "r",
            controls: ImageTo3DControls(guideMesh: ImageTo3DGuideMeshSupport(frames: [.yUpFront], required: true)))])
    }
    private let repo: String
    nonisolated init(configuration: StandardConfiguration) { repo = configuration.weightsRepo }
    func load() async throws { loads.withLock { $0[repo, default: 0] += 1 } }
    func unload() async {}
    func run(_ request: any CapabilityRequest) async throws -> any CapabilityResponse {
        guard let recon = request as? ImageTo3DRequest, let guide = recon.guideMesh else {
            throw PackageError.unsupportedCapability(request.capability)
        }
        return ImageTo3DResponse(mesh: Mesh(data: guide.mesh.data + [0xD3]), frame: guide.frame)
    }
}

/// The TRELLIS.2 shape: returns `.yUpFront` on request, takes no guide mesh.
@InferenceActor
private final class ProducerPackage: ModelPackage {
    typealias Configuration = StandardConfiguration
    nonisolated static var manifest: PackageManifest {
        reconManifest(sourceRepo: "mock/trellis2", surfaces: [ImageTo3DContract.descriptor(
            name: "trellis2", summary: "t", controls: ImageTo3DControls(outputFrames: [.yUpFront]))])
    }
    private let repo: String
    nonisolated init(configuration: StandardConfiguration) { repo = configuration.weightsRepo }
    func load() async throws { loads.withLock { $0[repo, default: 0] += 1 } }
    func unload() async {}
    func run(_ request: any CapabilityRequest) async throws -> any CapabilityResponse {
        let recon = try #require(request as? ImageTo3DRequest)
        return ImageTo3DResponse(mesh: rough, frame: recon.frame ?? .front)
    }
}

private func expectRefused(_ engine: MLXServeEngine, _ request: ImageTo3DRequest, package: PackageID? = nil,
                           prefix: String, suffix: String) async throws {
    do {
        if let package { _ = try await engine.run(request, package: package) } else { _ = try await engine.run(request) }
        Issue.record("a request the surface cannot take reached the package: \(prefix)")
    } catch {
        let detail = try #require(unsupportedFeature(error))
        #expect(detail.hasPrefix(prefix), "\(detail)")
        #expect(detail.hasSuffix(suffix), "\(detail)")
    }
}

@Test func aRefinerRefusesARequestWithoutTheGuideMeshItRequiresBeforeAdmission() async throws {
    let engine = MLXServeEngine()
    try await engine.register(PackageRegistration.of(RefinerPackage.self), configuration: mockConfig("required"))
    try await expectRefused(engine, ImageTo3DRequest(image: photo),
                            prefix: "guideMesh — this surface refines a guide mesh and requires one",
                            suffix: "[direct3d-v3]")
    try await expectRefused(engine, ImageTo3DRequest(image: photo, guideMesh: ImageTo3DGuideMesh(mesh: rough, frame: .front)),
                            prefix: "guideMesh.frame(\"front\") — \"front\" is each package's own object frame",
                            suffix: "[direct3d-v3]")
    #expect(loadCount("required") == 0, "a refused request must not load the package")
}

@Test func aSurfaceThatDeclaresNoGuideMeshRefusesOneBeforeAdmission() async throws {
    let engine = MLXServeEngine()
    try await engine.register(PackageRegistration.of(ProducerPackage.self), configuration: mockConfig("undeclared"))
    try await expectRefused(engine, ImageTo3DRequest(image: photo, guideMesh: ImageTo3DGuideMesh(mesh: rough, frame: .yUpFront)),
                            prefix: "guideMesh — this surface refines no guide mesh", suffix: "[trellis2]")
    #expect(loadCount("undeclared") == 0, "a refused request must not load the package")
}

@Test func aDeclaredGuideMeshReachesTheRefinerIntact() async throws {
    let engine = MLXServeEngine()
    try await engine.register(PackageRegistration.of(RefinerPackage.self), configuration: mockConfig("declared"))
    let response = try #require(try await engine.run(
        ImageTo3DRequest(image: photo, guideMesh: ImageTo3DGuideMesh(mesh: rough, frame: .yUpFront))) as? ImageTo3DResponse)
    #expect(response.mesh.data == Data([4, 5, 6, 0xD3]))
    #expect(response.frame == .yUpFront)
    #expect(loadCount("declared") == 1, "the admitted request loads the package")
}

/// The chain mlx-3d builds: ask the producer for `.yUpFront`, hand its mesh and reported frame to the
/// refiner. Two lanes on one capability, routed by package; a request sent to the wrong lane is refused,
/// never silently run (default routing does not read declarations, AB-T-0750).
@Test func theProducerToRefinerChainRunsOnTheSharedFrame() async throws {
    let engine = MLXServeEngine()
    try await engine.register(PackageRegistration.of(ProducerPackage.self), configuration: mockConfig("chain-producer"), id: "trellis2")
    try await engine.register(PackageRegistration.of(RefinerPackage.self), configuration: mockConfig("chain-refiner"), id: "direct3d-v3")
    #expect(await engine.registrationReplacements.isEmpty)

    let produced = try #require(try await engine.run(ImageTo3DRequest(image: photo, frame: .yUpFront), package: "trellis2")
                                as? ImageTo3DResponse)
    let frame = try #require(produced.frame)
    #expect(frame == .yUpFront)
    let refined = try #require(try await engine.run(
        ImageTo3DRequest(image: photo, guideMesh: ImageTo3DGuideMesh(mesh: produced.mesh, frame: frame)),
        package: "direct3d-v3") as? ImageTo3DResponse)
    #expect(refined.mesh.data == Data([4, 5, 6, 0xD3]))
    #expect(refined.frame == .yUpFront)

    // Misrouted: the refinement to the producer, the plain photo to the refiner.
    try await expectRefused(engine, ImageTo3DRequest(image: photo, guideMesh: ImageTo3DGuideMesh(mesh: rough, frame: .yUpFront)),
                            package: "trellis2", prefix: "guideMesh — this surface refines no guide mesh", suffix: "[trellis2]")
    try await expectRefused(engine, ImageTo3DRequest(image: photo), package: "direct3d-v3",
                            prefix: "guideMesh — this surface refines a guide mesh and requires one", suffix: "[direct3d-v3]")
}
