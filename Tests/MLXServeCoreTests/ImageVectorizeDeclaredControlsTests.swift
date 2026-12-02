//
//  ImageVectorizeDeclaredControlsTests.swift
//  MLXServeCoreTests
//
//  Contract 1.70.0 (AB-A-0367) — the engine pre-flight for the imageVectorize surface: a request
//  within the declaration reaches the package intact and its SVG comes back flagged (a truncated,
//  ill-formed document is a result, not an error); a cap above maxTokens, a temperature on a
//  greedy-only surface, a malformed request and a surface with no declaration are refused before
//  admission; a vectorizer registered first no longer answers imageAnalysis. Offline, mocks.
//

import Foundation
import Testing
import MLXToolKit
@testable import MLXServeCore

private func vectorizeManifest(surfaces: [ToolDescriptor]) -> PackageManifest {
    PackageManifest(
        license: LicenseDeclaration(weightLicense: .mit, portCodeLicense: .mit),
        provenance: Provenance(sourceRepo: "mock/vectorize", revision: "main", tier: 1),
        requirements: RequirementsManifest(
            footprints: [QuantFootprint(quant: .fp32, residentBytes: 1)],
            requiredBackends: [.metalGPU]),
        surfaces: surfaces)
}

private func mockConfig() -> StandardConfiguration { StandardConfiguration(weightsRepo: "mock/vectorize") }

private func unsupportedFeature(_ error: any Error) -> String? {
    guard case .unsupportedRequestFeature(let detail) = error as? PackageError else { return nil }
    return detail
}

private let picture = Image(format: .png, data: Data([1]), width: 256, height: 256)
private let greedyControls = ImageVectorizeControls(maxTokens: 4_096, defaultMaxTokens: 1_024, sampling: false)

/// A greedy vectorizer: a cap below 20 tokens "loops" and is cut (truncated, no </svg>); otherwise a
/// whole document. Echoes the cap it ran under in the SVG so the test sees the default applied.
@InferenceActor
private final class VectorizerPackage: ModelPackage {
    typealias Configuration = StandardConfiguration
    nonisolated static var manifest: PackageManifest {
        vectorizeManifest(surfaces: [ImageVectorizeContract.descriptor(
            name: "vectorize", summary: "v", controls: greedyControls)])
    }
    nonisolated init(configuration: StandardConfiguration) {}
    func load() async throws {}
    func unload() async {}
    func run(_ request: any CapabilityRequest) async throws -> any CapabilityResponse {
        guard let vectorize = request as? ImageVectorizeRequest else {
            throw PackageError.unsupportedCapability(request.capability)
        }
        let cap = greedyControls.effectiveMaxTokens(for: vectorize)
        if cap < 20 {
            return ImageVectorizeResponse.checked(svg: #"<svg viewBox="0 0 1 1"><path d="M0 0"/><path"#,
                                                  truncated: true, tokenCount: cap)
        }
        return ImageVectorizeResponse.checked(svg: #"<svg data-cap="\#(cap)"><rect width="1" height="1"/></svg>"#,
                                              truncated: false, tokenCount: 12)
    }
}

/// A surface built by hand with no declaration — what the factory will not produce.
@InferenceActor
private final class UndeclaredVectorizePackage: ModelPackage {
    typealias Configuration = StandardConfiguration
    nonisolated static var manifest: PackageManifest {
        vectorizeManifest(surfaces: [ToolDescriptor(name: "bare-vectorize", capability: .imageVectorize, summary: "b")])
    }
    nonisolated init(configuration: StandardConfiguration) {}
    func load() async throws {}
    func unload() async {}
    func run(_ request: any CapabilityRequest) async throws -> any CapabilityResponse {
        ImageVectorizeResponse.checked(svg: "<svg/>", truncated: false, tokenCount: 1)
    }
}

/// A plain image-analysis package, to show a vectorizer registered first does not take its requests.
@InferenceActor
private final class DescriberPackage: ModelPackage {
    typealias Configuration = StandardConfiguration
    nonisolated static var manifest: PackageManifest {
        vectorizeManifest(surfaces: [ImageAnalysisContract.descriptor(name: "describe", summary: "d")])
    }
    nonisolated init(configuration: StandardConfiguration) {}
    func load() async throws {}
    func unload() async {}
    func run(_ request: any CapabilityRequest) async throws -> any CapabilityResponse {
        ImageAnalysisResponse(text: "a white square")
    }
}

@Test func aDeclaredVectorizeRequestReturnsTheSVGFlagged() async throws {
    let engine = MLXServeEngine()
    try await engine.register(PackageRegistration.of(VectorizerPackage.self), configuration: mockConfig())
    #expect(await engine.registeredCapabilities.contains(.imageVectorize))

    // No cap sent: the declared default applies, not the limit.
    let request = ImageVectorizeRequest(image: picture, temperature: 0, seed: 9)
    let whole = try #require(try await engine.run(request) as? ImageVectorizeResponse)
    #expect(whole.svg.contains(#"data-cap="1024""#))
    #expect(whole.wellFormed)
    #expect(!whole.truncated)
    #expect(greedyControls.responseProblems(whole, for: request).isEmpty)

    // A document cut at the cap comes back flagged, not thrown.
    let short = ImageVectorizeRequest(image: picture, maxTokens: 10)
    let cut = try #require(try await engine.run(short) as? ImageVectorizeResponse)
    #expect(cut.truncated)
    #expect(!cut.wellFormed)
    #expect(cut.tokenCount == 10)
    #expect(greedyControls.responseProblems(cut, for: short).isEmpty)
}

@Test func aVectorizeRequestOutsideTheDeclarationIsRefusedBeforeTheRun() async throws {
    let engine = MLXServeEngine()
    try await engine.register(PackageRegistration.of(VectorizerPackage.self), configuration: mockConfig())
    let cases: [(ImageVectorizeRequest, String)] = [
        (ImageVectorizeRequest(image: picture, maxTokens: 4_097), "maxTokens(4097) — this surface writes at most 4096"),
        (ImageVectorizeRequest(image: picture, temperature: 0.6), "temperature(0.6) — this surface decodes greedily only"),
        (ImageVectorizeRequest(image: picture, maxTokens: 0), "maxTokens(0) — a vectorize request"),
        (ImageVectorizeRequest(image: picture, temperature: -1), "temperature(-1.0) — a sampling temperature"),
    ]
    for (request, prefix) in cases {
        do {
            _ = try await engine.run(request)
            Issue.record("a request the surface cannot take reached the package: \(prefix)")
        } catch {
            let detail = try #require(unsupportedFeature(error))
            #expect(detail.hasPrefix(prefix), "\(detail)")
            #expect(detail.hasSuffix("[vectorize]"))
        }
    }
}

@Test func aVectorizeSurfaceWithNoDeclarationIsRefused() async throws {
    let engine = MLXServeEngine()
    try await engine.register(PackageRegistration.of(UndeclaredVectorizePackage.self), configuration: mockConfig())
    do {
        _ = try await engine.run(ImageVectorizeRequest(image: picture))
        Issue.record("an undeclared imageVectorize surface ran")
    } catch {
        let detail = try #require(unsupportedFeature(error))
        #expect(detail.hasPrefix("imageVectorize — bare-vectorize declares no ImageVectorizeControls"))
    }
}

@Test func aVectorizerRegisteredFirstDoesNotAnswerImageAnalysis() async throws {
    let engine = MLXServeEngine()
    try await engine.register(PackageRegistration.of(VectorizerPackage.self), configuration: mockConfig())
    try await engine.register(PackageRegistration.of(DescriberPackage.self), configuration: mockConfig())
    let answer = try #require(try await engine.run(ImageAnalysisRequest(image: picture, prompt: "describe this image"))
                              as? ImageAnalysisResponse)
    #expect(answer.text == "a white square")
}
