//
//  ImageTo3DGuideMeshContractTests.swift
//  MLXToolKitTests
//
//  Contract 1.71.0 (AB-A-0403) — a guide mesh on imageTo3D for refiners (Direct3D-V3 refining a
//  TRELLIS.2 mesh) and the shared object frame `.yUpFront`. These pin the guide mesh's shape rules, the
//  declaration and its problems, the refusals (undeclared, wrong frame, required but missing, a shared
//  output frame not declared), the descriptor, and the wire forms including pre-1.71 JSON. Offline.
//

import XCTest
@testable import MLXToolKit

final class ImageTo3DGuideMeshContractTests: XCTestCase {
    private let photo = Image(format: .png, data: Data([1]), width: 512, height: 512)
    private let rough = Mesh(data: Data([1, 2, 3]))

    /// The Direct3D-V3 shape: a guide-only refiner, no camera features, the guide mesh required in
    /// `.yUpFront`.
    private let refiner = ImageTo3DControls(guideMesh: ImageTo3DGuideMeshSupport(frames: [.yUpFront], required: true))
    /// The TRELLIS.2 shape: a producer that returns `.yUpFront` on request, takes no guide mesh.
    private let producer = ImageTo3DControls(outputFrames: [.yUpFront])
    /// A producer that can also refine: the guide mesh optional.
    private let optionalRefiner = ImageTo3DControls(
        guideMesh: ImageTo3DGuideMeshSupport(frames: [.yUpFront], required: false), outputFrames: [.yUpFront])

    private func guided(_ frame: ImageTo3DFrame, cameras: [ImageTo3DCamera]? = nil) -> ImageTo3DRequest {
        ImageTo3DRequest(image: photo, cameras: cameras, guideMesh: ImageTo3DGuideMesh(mesh: rough, frame: frame))
    }

    func testVersionAndTheSharedFrame() {
        XCTAssertGreaterThanOrEqual(ContractVersion.current, SemanticVersion(major: 1, minor: 71, patch: 0))
        XCTAssertEqual(ImageTo3DFrame.yUpFront.rawValue, "yUpFront")
        XCTAssertEqual(ImageTo3DFrame.shared, [.yUpFront])
        XCTAssertTrue(ImageTo3DFrame.yUpFront.isShared)
        // `.front` keeps its meaning (package-own) and is not a shared frame; `.world` neither.
        XCTAssertEqual(ImageTo3DFrame.front.rawValue, "front")
        XCTAssertFalse(ImageTo3DFrame.front.isShared)
        XCTAssertFalse(ImageTo3DFrame.world.isShared)
        XCTAssertNil(ImageTo3DRequest(image: photo).guideMesh)
    }

    func testGuideMeshShapeRules() {
        XCTAssertNil(guided(.yUpFront).shapeProblem)
        let empty = ImageTo3DRequest(image: photo, guideMesh: ImageTo3DGuideMesh(mesh: Mesh(data: Data()), frame: .yUpFront))
        XCTAssertEqual(empty.shapeProblem, "guideMesh — the mesh has no bytes")
        XCTAssertTrue(guided(.front).shapeProblem?.hasPrefix("guideMesh.frame(\"front\") — \"front\" is each package's own") == true)
        XCTAssertTrue(guided(.world).shapeProblem?.hasPrefix("guideMesh.frame(\"world\") — the world frame") == true)
        let posed = [ImageTo3DCamera(cameraToWorld: [1, 0, 0, 0, 0, 0, -1, -2.8, 0, 1, 0, 0, 0, 0, 0, 1])]
        XCTAssertNil(guided(.world, cameras: posed).shapeProblem)
        // The shape problem wins over every declaration, the refiner's included.
        XCTAssertTrue(refiner.refusal(for: guided(.front))?.hasPrefix("guideMesh.frame(\"front\")") == true)
    }

    func testAGuideOnlyRefinerIsACoherentDeclaration() {
        XCTAssertEqual(refiner.declarationProblems, [])
        XCTAssertEqual(producer.declarationProblems, [])
        XCTAssertEqual(optionalRefiner.declarationProblems, [])
        XCTAssertTrue(refiner.features.isEmpty)
    }

    func testDeclarationProblems() {
        func problems(_ c: ImageTo3DControls) -> [String] { c.declarationProblems }
        XCTAssertTrue(problems(ImageTo3DControls(guideMesh: ImageTo3DGuideMeshSupport(frames: [], required: true)))
            .contains { $0.hasPrefix("guideMesh declares no frames") })
        XCTAssertTrue(problems(ImageTo3DControls(guideMesh: ImageTo3DGuideMeshSupport(frames: [.front], required: true)))
            .contains { $0.hasPrefix("guideMesh.frames contains \"front\"") })
        XCTAssertTrue(problems(ImageTo3DControls(guideMesh: ImageTo3DGuideMeshSupport(frames: [.world], required: true)))
            .contains { $0.hasPrefix("guideMesh.frames contains \"world\" without pose") })
        XCTAssertEqual(problems(ImageTo3DControls(features: [.pose],
                                                  guideMesh: ImageTo3DGuideMeshSupport(frames: [.world], required: false))), [])
        XCTAssertTrue(problems(ImageTo3DControls(guideMesh: ImageTo3DGuideMeshSupport(frames: ["zUpFront"], required: true)))
            .contains { $0 == "guideMesh.frames — not frames this contract defines: zUpFront" })
        XCTAssertTrue(problems(ImageTo3DControls(outputFrames: [.world]))
            .contains { $0.hasPrefix("outputFrames contains \"front\" or \"world\"") })
        XCTAssertTrue(problems(ImageTo3DControls(outputFrames: ["screen"]))
            .contains { $0 == "outputFrames — not frames this contract defines: screen" })
    }

    func testRefusals() {
        // An undeclared surface (stock, no declaration) and a camera-only surface refuse a guide mesh.
        for declared in [nil, ImageTo3DControls(features: [.fov])] as [ImageTo3DControls?] {
            XCTAssertTrue(ImageTo3DControls.refusal(for: guided(.yUpFront), declared: declared)?
                .hasPrefix("guideMesh — this surface refines no guide mesh") == true)
        }
        XCTAssertTrue(producer.refusal(for: guided(.yUpFront))?.hasPrefix("guideMesh — this surface refines no guide mesh") == true)

        // The refiner: takes the guide mesh in its frame, refuses it in another, requires one.
        XCTAssertNil(refiner.refusal(for: guided(.yUpFront)))
        let posed = [ImageTo3DCamera(cameraToWorld: [1, 0, 0, 0, 0, 0, -1, -2.8, 0, 1, 0, 0, 0, 0, 0, 1])]
        let worldPosedButNoPose = ImageTo3DControls(features: [.pose],
                                                    guideMesh: ImageTo3DGuideMeshSupport(frames: [.yUpFront], required: true))
        XCTAssertEqual(worldPosedButNoPose.refusal(for: guided(.world, cameras: posed)),
                       "guideMesh.frame(\"world\") — this surface takes a guide mesh in \"yUpFront\" "
                           + "(ImageTo3DControls.guideMesh.frames); give the mesh in one of those — ask its "
                           + "producer for that frame — never re-oriented by guess")
        XCTAssertEqual(refiner.refusal(for: ImageTo3DRequest(image: photo)),
                       "guideMesh — this surface refines a guide mesh and requires one "
                           + "(ImageTo3DControls.guideMesh.required); give the rough mesh in \"yUpFront\"")

        // Optional: runs with or without one.
        XCTAssertNil(optionalRefiner.refusal(for: ImageTo3DRequest(image: photo)))
        XCTAssertNil(optionalRefiner.refusal(for: guided(.yUpFront)))
    }

    func testASharedOutputFrameIsDeclarationGated() {
        let ask = ImageTo3DRequest(image: photo, frame: .yUpFront)
        XCTAssertNil(producer.refusal(for: ask))
        XCTAssertTrue(producer.returns(.yUpFront) && producer.returns(.front) && !producer.returns(.world))
        XCTAssertTrue(ImageTo3DControls.refusal(for: ask, declared: nil)?
            .hasPrefix("frame(\"yUpFront\") — this surface does not return that frame") == true)
        XCTAssertTrue(refiner.refusal(for: ImageTo3DRequest(image: photo, frame: .yUpFront,
                                                            guideMesh: ImageTo3DGuideMesh(mesh: rough, frame: .yUpFront)))?
            .hasPrefix("frame(\"yUpFront\") — this surface does not return that frame") == true)
        XCTAssertEqual(ImageTo3DControls.refusal(for: ImageTo3DRequest(image: photo, frame: "screen"), declared: producer),
                       "frame(\"screen\") — not a frame this contract defines (front / world / yUpFront)")
    }

    func testDescriptorAdvertisesTheGuideMeshAndOutputFrames() throws {
        let d3d = ImageTo3DContract.descriptor(name: "direct3d-v3", summary: "s", controls: refiner)
        XCTAssertEqual(d3d.parameters.map(\.name), ["image", "mode", "guideMesh"])
        let guide = try XCTUnwrap(d3d.parameters.last)
        XCTAssertEqual(guide.kind, .mesh)
        XCTAssertTrue(guide.required)
        XCTAssertTrue(guide.summary?.contains("\"yUpFront\"") == true)
        XCTAssertEqual(d3d.imageTo3DControls, refiner)
        XCTAssertTrue(d3d.controlsMatchCapability)

        let optional = ImageTo3DContract.descriptor(name: "both", summary: "s", controls: optionalRefiner)
        XCTAssertEqual(optional.parameters.map(\.name), ["image", "mode", "frame", "guideMesh"])
        XCTAssertFalse(optional.parameters.last?.required ?? true)

        let trellis = ImageTo3DContract.descriptor(name: "trellis2", summary: "s", controls: producer)
        XCTAssertEqual(trellis.parameters.map(\.name), ["image", "mode", "frame"])
        XCTAssertTrue(trellis.parameters.last?.summary?.contains("\"yUpFront\" (Y-up, right-handed") == true)
        XCTAssertFalse(trellis.parameters.last?.summary?.contains("\"world\"") ?? true)
    }

    func testWireFormsRoundTripAndPre171JSONDecodes() throws {
        let request = ImageTo3DRequest(image: photo, mode: ImageTo3DContract.res1024,
                                       guideMesh: ImageTo3DGuideMesh(mesh: rough, frame: .yUpFront))
        let decoded = try JSONDecoder().decode(ImageTo3DRequest.self, from: JSONEncoder().encode(request))
        XCTAssertEqual(decoded.guideMesh, request.guideMesh)

        for controls in [refiner, producer, optionalRefiner] {
            let back = try JSONDecoder().decode(SurfaceControls.self,
                                                from: JSONEncoder().encode(SurfaceControls.imageTo3D(controls)))
            XCTAssertEqual(back, .imageTo3D(controls))
        }

        // A 1.70-era declaration (features + range only) decodes with no guide mesh and no output frames,
        // and a camera-only declaration still encodes without the new keys.
        let legacyJSON = Data(#"{"features":["fov","pose"],"fovXDegreesRange":[1,120]}"#.utf8)
        let legacy = try JSONDecoder().decode(ImageTo3DControls.self, from: legacyJSON)
        XCTAssertEqual(legacy, ImageTo3DControls(features: [.fov, .pose], fovXDegreesRange: 1...120))
        XCTAssertNil(legacy.guideMesh)
        XCTAssertTrue(legacy.outputFrames.isEmpty)
        let encoded = try XCTUnwrap(String(data: JSONEncoder().encode(legacy), encoding: .utf8))
        XCTAssertFalse(encoded.contains("guideMesh") || encoded.contains("outputFrames"))

        // A 1.70-era request (no guideMesh key) decodes.
        struct OldRequest: Encodable { let image: Image; let frame: ImageTo3DFrame; let metaData: MetaData }
        let old = try JSONDecoder().decode(ImageTo3DRequest.self,
                                           from: JSONEncoder().encode(OldRequest(image: photo, frame: .front, metaData: [:])))
        XCTAssertNil(old.guideMesh)

        let response = ImageTo3DResponse(mesh: rough, frame: .yUpFront)
        XCTAssertEqual(try JSONDecoder().decode(ImageTo3DResponse.self, from: JSONEncoder().encode(response)).frame, .yUpFront)
    }
}
