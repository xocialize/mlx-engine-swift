//
//  MotionCaptureContractTests.swift
//  MLXToolKitTests
//
//  Contract 1.72.0 (AB-A-0439) — the motionCapture capability: a video of a person → a VRM Animation,
//  with what a surface can do declared, nobody found answered rather than thrown, and the C2 check of a
//  result. Offline.
//

import Foundation
import XCTest
@testable import MLXToolKit

/// A VRM Animation with nothing in it but its names: what `Motion.shapeProblem` reads.
func namesOnlyVRMA(_ bones: [String], animations: Int = 1, extensionName: String = "VRMC_vrm_animation") -> Data {
    let human = Dictionary(uniqueKeysWithValues: bones.enumerated().map { ($0.element, ["node": $0.offset]) })
    let json: [String: Any] = ["asset": ["version": "2.0"], "animations": Array(repeating: ["channels": [Any](), "samplers": [Any]()], count: animations),
                               "extensions": [extensionName: ["specVersion": "1.0", "humanoid": ["humanBones": human]]]]
    var chunk = try! JSONSerialization.data(withJSONObject: json)
    while chunk.count % 4 != 0 { chunk.append(0x20) }
    func word(_ v: Int) -> Data { Data((0..<4).map { UInt8((v >> (8 * $0)) & 0xFF) }) }
    return Data("glTF".utf8) + word(2) + word(20 + chunk.count) + word(chunk.count) + word(0x4E4F_534A) + chunk
}

final class MotionCaptureContractTests: XCTestCase {
    private let clip = Video(format: .mp4, data: Data([1, 2]), durationSeconds: 10, frameRate: 24)
    private let unknown = Video(format: .mov, data: Data([1, 2]))
    /// GEM-X's declaration, and one of a surface that does the rest.
    private let gem = MotionCaptureControls(maxSeconds: 60, fieldOfView: true, contacts: true, worldPath: true)
    private let other = MotionCaptureControls(maxSeconds: 5, cameras: [.free, .still], subject: true, fingers: true, cuts: true, deterministic: false)
    private let body = ["hips", "spine", "head", "leftHand"]

    func testMotionCaptureIsACapabilityWithItsOwnOutput() throws {
        XCTAssertEqual(Capability.motionCapture.canonicalOutput, .motion)
        XCTAssertEqual(MotionCaptureRequest.capability, .motionCapture)
        XCTAssertTrue(Capability.allCases.contains(.motionCapture))
        XCTAssertTrue(CapabilityWire.requestType(for: .motionCapture) == MotionCaptureRequest.self)
        XCTAssertTrue(CapabilityWire.responseType(for: .motionCapture) == MotionCaptureResponse.self)
        XCTAssertGreaterThanOrEqual(ContractVersion.current, SemanticVersion(major: 1, minor: 72, patch: 0))
    }

    func testARequestThatMakesNoSenseIsRefusedOnAnySurface() {
        XCTAssertNil(MotionCaptureRequest(video: clip).shapeProblem)
        XCTAssertNil(MotionCaptureRequest(video: clip, start: 2, end: 10.04, subject: .init(time: 3, x: 0, y: 1), fieldOfViewDegrees: 53).shapeProblem)
        let bad: [(MotionCaptureRequest, String)] = [
            (.init(video: clip, start: -1), "start(-1.0)"), (.init(video: clip, start: .nan), "start("),
            (.init(video: clip, start: 3, end: 3), "end(3.0)"), (.init(video: clip, end: 0), "end(0.0)"), (.init(video: clip, end: .infinity), "end("),
            (.init(video: clip, end: 10.2), "end(10.2) — the video is 10.00 s long"), (.init(video: clip, start: 10), "start(10.0) — the video"),
            (.init(video: clip, subject: .init(x: 1.1, y: 0.5)), "subject — x and y"), (.init(video: clip, subject: .init(x: .nan, y: 0.5)), "subject — x and y"),
            (.init(video: clip, subject: .init(time: -1, x: 0.5, y: 0.5)), "subject.time(-1.0)"),
            (.init(video: clip, start: 2, subject: .init(time: 1, x: 0.5, y: 0.5)), "subject.time(1.0) — outside"),
            (.init(video: clip, end: 2, subject: .init(time: 3, x: 0.5, y: 0.5)), "subject.time(3.0) — outside"),
            (.init(video: clip, subject: .init(time: 11, x: 0.5, y: 0.5)), "subject.time(11.0) — the video"),
            (.init(video: clip, fieldOfViewDegrees: 0), "fieldOfViewDegrees(0.0)"), (.init(video: clip, fieldOfViewDegrees: 180), "fieldOfViewDegrees(180.0)"),
            (.init(video: clip, fieldOfViewDegrees: .nan), "fieldOfViewDegrees("),
        ]
        for (request, start) in bad { XCTAssertTrue(request.shapeProblem?.hasPrefix(start) ?? false, "\(start): \(request.shapeProblem ?? "nil")") }
        // Past the end of a video that doesn't say how long it is: only its file knows.
        XCTAssertNil(MotionCaptureRequest(video: unknown, start: 100, end: 110).shapeProblem)
    }

    func testDeclarationsAreCheckedForCoherence() {
        XCTAssertTrue(gem.declarationProblems.isEmpty && other.declarationProblems.isEmpty)
        XCTAssertEqual(MotionCaptureControls(maxSeconds: 0, cameras: []).declarationProblems.count, 2)
        XCTAssertEqual(MotionCaptureControls(maxSeconds: .infinity, cameras: [.still, .still]).declarationProblems.count, 2)
        XCTAssertTrue(MotionCaptureControls(maxSeconds: 1, cameras: ["orbit"]).declarationProblems.first?.contains("\"orbit\"") ?? false)
    }

    func testWhatASurfaceDoesNotDoIsRefusedAndNeverCutOrIgnored() {
        XCTAssertNil(gem.refusal(for: .init(video: clip, camera: .still, fieldOfViewDegrees: 50)))
        XCTAssertTrue(gem.refusal(for: .init(video: clip, camera: .free))?.hasPrefix("camera(\"free\") — this surface works with \"still\"") ?? false)
        XCTAssertTrue(gem.refusal(for: .init(video: clip, subject: .init(x: 0.5, y: 0.5)))?.hasPrefix("subject — ") ?? false)
        XCTAssertTrue(gem.refusal(for: .init(video: unknown, end: 61))?.hasPrefix("span(61.00 s)") ?? false)
        XCTAssertNil(gem.refusal(for: .init(video: unknown, start: 100, end: 160)))
        XCTAssertTrue(other.refusal(for: .init(video: clip))?.hasPrefix("span(10.00 s) — this surface reads at most 5.00 s") ?? false, "a whole video that is too long")
        XCTAssertNil(other.refusal(for: .init(video: clip, start: 5)))
        XCTAssertNil(other.refusal(for: .init(video: unknown)), "only the package can know")
        XCTAssertTrue(other.refusal(for: .init(video: clip, end: 5, fieldOfViewDegrees: 50))?.hasPrefix("fieldOfViewDegrees — ") ?? false)
        XCTAssertTrue(other.refusal(for: .init(video: clip, start: 4, end: 1))?.hasPrefix("end(1.0)") ?? false, "the shape comes first")
        XCTAssertEqual(gem.effectiveCamera(for: .init(video: clip)), .still)
        XCTAssertEqual(other.effectiveCamera(for: .init(video: clip)), .free)
    }

    func testAMotionIsAVRMAnimationWithTheBonesItNames() {
        func motion(_ data: Data, _ bones: [String]? = nil, fps: Double = 30, frames: Int = 60) -> Motion { Motion(data: data, fps: fps, frames: frames, bones: bones ?? body) }
        XCTAssertNil(motion(namesOnlyVRMA(body)).shapeProblem)
        XCTAssertEqual(motion(namesOnlyVRMA(body)).durationSeconds, 2)
        XCTAssertNotNil(motion(Data([9, 9, 9]) + namesOnlyVRMA(body)).shapeProblem, "something before the file")
        XCTAssertNil(Motion(data: (Data([9, 9]) + namesOnlyVRMA(body)).dropFirst(2), fps: 30, frames: 60, bones: body).shapeProblem, "a slice of a larger buffer")
        for (bad, says) in [(motion(Data()), "binary glTF"), (motion(Data("glTF".utf8) + Data(count: 40)), "binary glTF"), (motion(namesOnlyVRMA(body).prefix(60)), "binary glTF"),
                            (motion(namesOnlyVRMA(body, extensionName: "VRMC_vrm")), "VRM Animation"), (motion(namesOnlyVRMA(body, animations: 2)), "exactly one"),
                            (motion(namesOnlyVRMA(body), ["hips"]), "not the same ones"), (motion(namesOnlyVRMA(body), frames: 1), "1 frames"), (motion(namesOnlyVRMA(body), fps: 0), "0.0 fps")] {
            XCTAssertTrue(bad.shapeProblem?.contains(says) ?? false, "\(says): \(bad.shapeProblem ?? "nil")")
        }
        XCTAssertTrue(Motion.isFinger("leftThumbMetacarpal") && Motion.isFinger("rightLittleDistal") && !Motion.isFinger("leftHand") && !Motion.isFinger("leftFoot"))
    }

    func testAResultIsCheckedAgainstWhatWasDeclaredAndAsked() {
        let motion = Motion(data: namesOnlyVRMA(body), fps: 30, frames: 60, bones: body)
        let contacts = MotionContacts(fps: 30, frames: 60, bones: ["leftFoot"], still: Array(repeating: [1], count: 60))
        func answer(_ m: Motion?, _ c: MotionContacts?, _ span: VideoSpan = .seconds(1, 3), camera: MotionCaptureCamera = .still, fov: Double? = 53, assumed: Bool = true,
                    lost: [VideoSpan] = [], cut: Bool = false) -> MotionCaptureResponse {
            .init(motion: m, contacts: c, span: span, camera: camera, fieldOfViewDegrees: fov, fieldOfViewAssumed: assumed, lost: lost, cutFound: cut)
        }
        let asked = MotionCaptureRequest(video: clip, start: 1, end: 3)
        XCTAssertEqual(gem.responseProblems(answer(motion, contacts, lost: [.seconds(1.5, 2), .seconds(2, 3)]), for: asked), [])
        XCTAssertEqual(gem.responseProblems(answer(nil, nil, fov: nil, assumed: false), for: asked), [], "nobody found is an answer")
        XCTAssertTrue(answer(nil, nil).foundNobody)
        let wrong: [(MotionCaptureResponse, String)] = [
            (answer(motion, nil), "declares contacts, and the response has none"), (answer(nil, contacts), "contacts without a motion"),
            (answer(motion, contacts, .seconds(0, 2)), "start was 1.0"), (answer(motion, contacts, .seconds(1, 2)), "end was 3.0"),
            (answer(Motion(data: namesOnlyVRMA(body), fps: 30, frames: 30, bones: body), contacts), "the clip is 1.00 s for a span of 2.00 s"),
            (answer(motion, contacts, camera: .free), "the camera was \"free\""), (answer(motion, contacts, fov: nil), "doesn't say which it used"),
            (answer(motion, contacts, lost: [.seconds(0, 2)]), "isn't inside the span"), (answer(motion, contacts, lost: [.seconds(2, 3), .seconds(1, 2.5)]), "aren't in order"),
            (answer(motion, contacts, cut: true), "a cut is reported"), (answer(motion, .init(fps: 30, frames: 60, bones: ["leftFoot"], still: [[1]])), "1 rows for 60 frames"),
            (answer(motion, .init(fps: 30, frames: 1, bones: ["leftFoot"], still: [[0.5]])), "1 frames at 30.0 fps, the motion 60"),
            (answer(motion, .init(fps: 30, frames: 60, bones: ["leftFoot"], still: Array(repeating: [1.5], count: 60))), "from 0 to 1"),
        ]
        for (response, says) in wrong {
            let problems = gem.responseProblems(response, for: asked)
            XCTAssertTrue(problems.contains { $0.contains(says) }, "\(says): \(problems)")
        }
        let given = MotionCaptureRequest(video: clip, start: 1, end: 3, fieldOfViewDegrees: 40)
        XCTAssertTrue(gem.responseProblems(answer(motion, contacts), for: given).contains { $0.contains("was 40.0, and the response says 53.0, assumed") })
        XCTAssertEqual(gem.responseProblems(answer(motion, contacts, fov: 40, assumed: false), for: given), [])
        // Fingers exactly where they are declared.
        let hands = body + ["leftIndexProximal"], fingered = Motion(data: namesOnlyVRMA(hands), fps: 30, frames: 60, bones: hands)
        XCTAssertTrue(gem.responseProblems(answer(fingered, contacts), for: asked).contains { $0.contains("1 finger bones") })
        XCTAssertEqual(other.responseProblems(answer(fingered, nil, camera: .free), for: asked), [])
        XCTAssertTrue(other.responseProblems(answer(motion, nil, camera: .free), for: asked).contains { $0.contains("declares fingers, and the clip has none") })
    }

    func testTheDescriptorAdvertisesOnlyWhatIsDeclared() {
        let a = MotionCaptureContract.descriptor(name: "gem-x", summary: "s", controls: gem), b = MotionCaptureContract.descriptor(name: "o", summary: "s", controls: other)
        XCTAssertEqual(a.parameters.map(\.name), ["video", "start", "end", "fieldOfViewDegrees"])
        XCTAssertEqual(b.parameters.map(\.name), ["video", "start", "end", "subject", "camera"])
        XCTAssertEqual(a.motionCaptureControls, gem)
        XCTAssertTrue(a.controlsMatchCapability)
        XCTAssertFalse(ToolDescriptor(name: "x", capability: .videoAnalysis, summary: "s", controls: .motionCapture(gem)).controlsMatchCapability)
        XCTAssertNil(VideoAnalysisContract.descriptor(name: "a", summary: "s").motionCaptureControls)
    }

    func testEverythingTravelsAndTheClipCanTravelAsAFile() throws {
        let descriptor = MotionCaptureContract.descriptor(name: "gem-x", summary: "s", controls: other)
        XCTAssertEqual(try JSONDecoder().decode(ToolDescriptor.self, from: JSONEncoder().encode(descriptor)), descriptor)
        let request = MotionCaptureRequest(video: clip, start: 1, end: 3, subject: .init(time: 2, x: 0.25, y: 0.5), camera: .free, fieldOfViewDegrees: 40, metaData: ["x": .int(1)])
        let there = try JSONDecoder().decode(MotionCaptureRequest.self, from: JSONEncoder().encode(request))
        XCTAssertTrue(there.video == clip && there.start == 1 && there.end == 3 && there.subject == request.subject && there.camera == .free && there.fieldOfViewDegrees == 40)

        let motion = Motion(data: namesOnlyVRMA(body), fps: 29.97, frames: 60, bones: body)
        let response = MotionCaptureResponse(motion: motion, contacts: .init(fps: 29.97, frames: 1, bones: ["leftFoot"], still: [[0.5]]), span: .seconds(1, 3), lost: [.seconds(1, 2)], severalPeople: true)
        let folder = FileManager.default.temporaryDirectory.appending(path: "motion-spool-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for spool in [nil, ArtifactSpool(directory: folder)] {
            let bytes = try CapabilityWire.encoder(spool: spool).encode(response)
            let back = try JSONDecoder().decode(MotionCaptureResponse.self, from: bytes)
            XCTAssertTrue(back.motion == motion && back.contacts == response.contacts && back.span == response.span && back.lost == response.lost && back.severalPeople && !back.cutFound)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).map { ($0 as NSString).pathExtension }, ["vrma"])
    }
}
