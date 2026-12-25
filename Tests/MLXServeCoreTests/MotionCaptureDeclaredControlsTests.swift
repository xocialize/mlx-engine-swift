//
//  MotionCaptureDeclaredControlsTests.swift
//  MLXServeCoreTests
//
//  Contract 1.72.0 (AB-A-0439) — the engine pre-flight for the motionCapture surface: a request within
//  the declaration reaches the package intact, and nobody found comes back as an answer; a video that is
//  too long, an undeclared camera, subject or field of view, a malformed request and a surface with no
//  declaration are refused before admission; a motion package registered first no longer answers
//  videoAnalysis. Offline, mocks.
//

import Foundation
import Testing
import MLXToolKit
@testable import MLXServeCore

private func motionManifest(surfaces: [ToolDescriptor]) -> PackageManifest {
    PackageManifest(
        license: LicenseDeclaration(weightLicense: .mit, portCodeLicense: .mit),
        provenance: Provenance(sourceRepo: "mock/motion", revision: "main", tier: 1),
        requirements: RequirementsManifest(
            footprints: [QuantFootprint(quant: .fp32, residentBytes: 1)],
            requiredBackends: [.metalGPU]),
        surfaces: surfaces)
}

private func mockConfig() -> StandardConfiguration { StandardConfiguration(weightsRepo: "mock/motion") }

private func unsupportedFeature(_ error: any Error) -> String? {
    guard case .unsupportedRequestFeature(let detail) = error as? PackageError else { return nil }
    return detail
}

private let tenSeconds = Video(format: .mp4, data: Data([1]), durationSeconds: 10, frameRate: 30)
private let unsaid = Video(format: .mp4, data: Data([1]))
private let stillOnly = MotionCaptureControls(maxSeconds: 8, fieldOfView: true)

/// Answers with a clip whose only bone says what it was asked; nobody is in a video with no bytes.
@InferenceActor
private final class CapturePackage: ModelPackage {
    typealias Configuration = StandardConfiguration
    nonisolated static var manifest: PackageManifest {
        motionManifest(surfaces: [MotionCaptureContract.descriptor(name: "capture", summary: "c", controls: stillOnly)])
    }
    nonisolated init(configuration: StandardConfiguration) {}
    func load() async throws {}
    func unload() async {}
    func run(_ request: any CapabilityRequest) async throws -> any CapabilityResponse {
        guard let capture = request as? MotionCaptureRequest else {
            throw PackageError.unsupportedCapability(request.capability)
        }
        let start = capture.start ?? 0, end = capture.end ?? capture.video.durationSeconds ?? 3
        let motion = capture.video.data.isEmpty ? nil
            : Motion(data: Data([7]), fps: 30, frames: Int(((end - start) * 30).rounded()), bones: ["hips"])
        return MotionCaptureResponse(motion: motion, span: .seconds(start, end),
                                     camera: stillOnly.effectiveCamera(for: capture),
                                     fieldOfViewDegrees: capture.fieldOfViewDegrees ?? 53,
                                     fieldOfViewAssumed: capture.fieldOfViewDegrees == nil)
    }
}

/// A surface built by hand with no declaration — what the factory will not produce.
@InferenceActor
private final class UndeclaredCapturePackage: ModelPackage {
    typealias Configuration = StandardConfiguration
    nonisolated static var manifest: PackageManifest {
        motionManifest(surfaces: [ToolDescriptor(name: "bare-capture", capability: .motionCapture, summary: "b")])
    }
    nonisolated init(configuration: StandardConfiguration) {}
    func load() async throws {}
    func unload() async {}
    func run(_ request: any CapabilityRequest) async throws -> any CapabilityResponse {
        MotionCaptureResponse(motion: nil, span: .seconds(0, 1))
    }
}

/// A package that answers questions about a video, to show a motion package registered first does not
/// take its requests.
@InferenceActor
private final class WatcherPackage: ModelPackage {
    typealias Configuration = StandardConfiguration
    nonisolated static var manifest: PackageManifest {
        motionManifest(surfaces: [VideoAnalysisContract.descriptor(name: "watch", summary: "w")])
    }
    nonisolated init(configuration: StandardConfiguration) {}
    func load() async throws {}
    func unload() async {}
    func run(_ request: any CapabilityRequest) async throws -> any CapabilityResponse {
        VideoAnalysisResponse(text: "somebody waves")
    }
}

@Test func aDeclaredCaptureRequestReachesThePackageIntact() async throws {
    let engine = MLXServeEngine()
    try await engine.register(PackageRegistration.of(CapturePackage.self), configuration: mockConfig())
    #expect(await engine.registeredCapabilities.contains(.motionCapture))

    let request = MotionCaptureRequest(video: tenSeconds, start: 1.5, end: 4, camera: .still, fieldOfViewDegrees: 40)
    let answer = try #require(try await engine.run(request) as? MotionCaptureResponse)
    #expect(answer.span == .seconds(1.5, 4))
    #expect(answer.motion?.frames == 75)
    #expect(answer.fieldOfViewDegrees == 40 && !answer.fieldOfViewAssumed)

    // The package's own default camera and lens, and a length nobody said.
    let plain = try #require(try await engine.run(MotionCaptureRequest(video: unsaid)) as? MotionCaptureResponse)
    #expect(plain.camera == .still && plain.fieldOfViewAssumed)

    // Nobody in the video: an answer, not an error.
    let empty = try #require(try await engine.run(MotionCaptureRequest(video: Video(format: .mp4, data: Data())))
                             as? MotionCaptureResponse)
    #expect(empty.foundNobody)
}

@Test func aCaptureRequestOutsideTheDeclarationIsRefusedBeforeTheRun() async throws {
    let engine = MLXServeEngine()
    try await engine.register(PackageRegistration.of(CapturePackage.self), configuration: mockConfig())
    let cases: [(MotionCaptureRequest, String)] = [
        (MotionCaptureRequest(video: tenSeconds), "span(10.00 s) — this surface reads at most 8.00 s"),
        (MotionCaptureRequest(video: unsaid, start: 1, end: 9.5), "span(8.50 s) — this surface reads at most 8.00 s"),
        (MotionCaptureRequest(video: tenSeconds, end: 5, camera: .free), "camera(\"free\") — this surface works with \"still\""),
        (MotionCaptureRequest(video: tenSeconds, end: 5, subject: .init(x: 0.5, y: 0.5)), "subject — this surface picks the person itself"),
        (MotionCaptureRequest(video: tenSeconds, start: 5, end: 5), "end(5.0) — the end of the stretch"),
        (MotionCaptureRequest(video: tenSeconds, start: 5, end: 12), "end(12.0) — the video is 10.00 s long"),
        (MotionCaptureRequest(video: tenSeconds, end: 5, fieldOfViewDegrees: 180), "fieldOfViewDegrees(180.0) — an angle"),
    ]
    for (request, prefix) in cases {
        do {
            _ = try await engine.run(request)
            Issue.record("a request the surface cannot take reached the package: \(prefix)")
        } catch {
            let detail = try #require(unsupportedFeature(error))
            #expect(detail.hasPrefix(prefix), "\(detail)")
            #expect(detail.hasSuffix("[capture]"))
        }
    }
}

@Test func aCaptureSurfaceWithNoDeclarationIsRefused() async throws {
    let engine = MLXServeEngine()
    try await engine.register(PackageRegistration.of(UndeclaredCapturePackage.self), configuration: mockConfig())
    do {
        _ = try await engine.run(MotionCaptureRequest(video: unsaid))
        Issue.record("an undeclared motionCapture surface ran")
    } catch {
        let detail = try #require(unsupportedFeature(error))
        #expect(detail.hasPrefix("motionCapture — bare-capture declares no MotionCaptureControls"))
    }
}

@Test func aMotionPackageRegisteredFirstDoesNotAnswerVideoAnalysis() async throws {
    let engine = MLXServeEngine()
    try await engine.register(PackageRegistration.of(CapturePackage.self), configuration: mockConfig())
    try await engine.register(PackageRegistration.of(WatcherPackage.self), configuration: mockConfig())
    let answer = try #require(try await engine.run(VideoAnalysisRequest(video: tenSeconds, prompt: "what happens?"))
                              as? VideoAnalysisResponse)
    #expect(answer.text == "somebody waves")
}
