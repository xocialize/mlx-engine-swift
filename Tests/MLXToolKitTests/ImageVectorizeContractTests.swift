//
//  ImageVectorizeContractTests.swift
//  MLXToolKitTests
//
//  Contract 1.70.0 (AB-A-0367) — the imageVectorize capability: a picture → an SVG document, returned
//  flagged (wellFormed, truncated) rather than thrown. Pins the request shape, the declaration and its
//  refusals, the well-formedness check, the result check, the descriptor and the wire forms. Offline.
//

import XCTest
@testable import MLXToolKit

final class ImageVectorizeContractTests: XCTestCase {
    private let picture = Image(format: .png, data: Data([1, 2, 3]), width: 1024, height: 768)
    /// The Unlimited-SVG shape: a 30k limit, an 8k default, samples, seeded.
    private let svgModel = ImageVectorizeControls(maxTokens: 30_000, defaultMaxTokens: 8_192,
                                                  sampling: true, seeded: true)
    /// A greedy-only vectorizer.
    private let greedy = ImageVectorizeControls(maxTokens: 4_096, defaultMaxTokens: 2_048, sampling: false)

    private let good = ##"<?xml version="1.0"?><!-- drawn --><svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><rect width="10" height="10" fill="#fff"/></svg>"##

    func testImageVectorizeIsACapabilityWithStructuredOutput() {
        XCTAssertEqual(Capability.imageVectorize.canonicalOutput, .structuredText)
        XCTAssertEqual(ImageVectorizeRequest.capability, .imageVectorize)
        XCTAssertTrue(Capability.allCases.contains(.imageVectorize))
        XCTAssertEqual(ImageVectorizeResponse.mediaType, "image/svg+xml")
        XCTAssertGreaterThanOrEqual(ContractVersion.current, SemanticVersion(major: 1, minor: 70, patch: 0))
    }

    func testRequestShape() {
        let plain = ImageVectorizeRequest(image: picture)
        XCTAssertNil(plain.maxTokens)
        XCTAssertNil(plain.temperature)
        XCTAssertNil(plain.shapeProblem)
        XCTAssertEqual(svgModel.effectiveMaxTokens(for: plain), 8_192, "nil → defaultMaxTokens, not the limit")
        XCTAssertEqual(svgModel.effectiveMaxTokens(for: ImageVectorizeRequest(image: picture, maxTokens: 500)), 500)

        XCTAssertTrue(ImageVectorizeRequest(image: picture, maxTokens: 0).shapeProblem?.hasPrefix("maxTokens(0)") ?? false)
        XCTAssertTrue(ImageVectorizeRequest(image: picture, temperature: -0.1).shapeProblem?.hasPrefix("temperature(") ?? false)
        XCTAssertNotNil(ImageVectorizeRequest(image: picture, temperature: .nan).shapeProblem)
        XCTAssertNotNil(ImageVectorizeRequest(image: picture, temperature: .infinity).shapeProblem)
        XCTAssertNil(ImageVectorizeRequest(image: picture, temperature: 0).shapeProblem)
    }

    func testDeclarationProblems() {
        XCTAssertTrue(svgModel.declarationProblems.isEmpty)
        XCTAssertTrue(greedy.declarationProblems.isEmpty)
        XCTAssertFalse(ImageVectorizeControls(maxTokens: 0, defaultMaxTokens: 0, sampling: false).declarationProblems.isEmpty)
        XCTAssertFalse(ImageVectorizeControls(maxTokens: 100, defaultMaxTokens: 200, sampling: false).declarationProblems.isEmpty)
        XCTAssertFalse(ImageVectorizeControls(maxTokens: 100, defaultMaxTokens: 0, sampling: false).declarationProblems.isEmpty)
        XCTAssertEqual(ImageVectorizeControls(maxTokens: 100, defaultMaxTokens: 50, sampling: false, seeded: true)
                        .declarationProblems.count, 1, "seeded without sampling")
    }

    func testRefusals() {
        XCTAssertNil(svgModel.refusal(for: ImageVectorizeRequest(image: picture, maxTokens: 30_000, temperature: 0.7, seed: 1)))
        XCTAssertTrue(svgModel.refusal(for: ImageVectorizeRequest(image: picture, maxTokens: 30_001))?
                        .hasPrefix("maxTokens(30001) — this surface writes at most 30000") ?? false)
        // Greedy-only: temperature above 0 refused, 0 accepted, a seed ignored.
        XCTAssertTrue(greedy.refusal(for: ImageVectorizeRequest(image: picture, temperature: 0.5))?
                        .hasPrefix("temperature(0.5) — this surface decodes greedily only") ?? false)
        XCTAssertNil(greedy.refusal(for: ImageVectorizeRequest(image: picture, temperature: 0)))
        XCTAssertNil(greedy.refusal(for: ImageVectorizeRequest(image: picture, seed: 42)))
        // A shape problem comes first on any surface.
        XCTAssertTrue(svgModel.refusal(for: ImageVectorizeRequest(image: picture, maxTokens: -3))?
                        .hasPrefix("maxTokens(-3)") ?? false)
    }

    func testWellFormedCheck() {
        XCTAssertTrue(ImageVectorizeResponse.isWellFormedSVG(good))
        XCTAssertTrue(ImageVectorizeResponse.isWellFormedSVG(#"<svg:svg xmlns:svg="http://www.w3.org/2000/svg"/>"#))
        XCTAssertTrue(ImageVectorizeResponse.isWellFormedSVG(
            #"<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd"><svg/>"#))
        // A loop cut at the cap: no </svg>.
        XCTAssertFalse(ImageVectorizeResponse.isWellFormedSVG(#"<svg viewBox="0 0 10 10"><path d="M0 0"/><path d="M0 0"/>"#))
        XCTAssertFalse(ImageVectorizeResponse.isWellFormedSVG(""))
        XCTAssertFalse(ImageVectorizeResponse.isWellFormedSVG("SVG: a picture of a cat"))
        XCTAssertFalse(ImageVectorizeResponse.isWellFormedSVG("<html><body/></html>"), "root must be svg")
        XCTAssertFalse(ImageVectorizeResponse.isWellFormedSVG("<svg></svg><svg></svg>"), "one root")
        XCTAssertFalse(ImageVectorizeResponse.isWellFormedSVG(#"<svg><g></svg>"#), "mismatched tags")

        let checked = ImageVectorizeResponse.checked(svg: good, truncated: false, tokenCount: 40)
        XCTAssertTrue(checked.wellFormed)
        XCTAssertFalse(ImageVectorizeResponse.checked(svg: "<svg><g>", truncated: true, tokenCount: 8).wellFormed)
    }

    func testResponseProblems() {
        let request = ImageVectorizeRequest(image: picture, maxTokens: 1_000)
        // Truncated and ill-formed, flagged honestly: a success.
        let cut = ImageVectorizeResponse.checked(svg: "<svg><path d=\"M0 0\"/>", truncated: true, tokenCount: 1_000)
        XCTAssertTrue(svgModel.responseProblems(cut, for: request).isEmpty)
        XCTAssertTrue(svgModel.responseProblems(ImageVectorizeResponse.checked(svg: good, truncated: false, tokenCount: 40),
                                                for: request).isEmpty)

        let over = ImageVectorizeResponse.checked(svg: good, truncated: false, tokenCount: 1_001)
        XCTAssertEqual(svgModel.responseProblems(over, for: request), ["1001 tokens written under a cap of 1000"])
        // Nil maxTokens: the default cap applies.
        XCTAssertFalse(svgModel.responseProblems(ImageVectorizeResponse.checked(svg: good, truncated: false, tokenCount: 9_000),
                                                 for: ImageVectorizeRequest(image: picture)).isEmpty)
        let lying = ImageVectorizeResponse(svg: "<svg>", wellFormed: true, truncated: true, tokenCount: 2)
        XCTAssertEqual(svgModel.responseProblems(lying, for: request).count, 1)
        let modest = ImageVectorizeResponse(svg: good, wellFormed: false, truncated: false, tokenCount: 2)
        XCTAssertEqual(svgModel.responseProblems(modest, for: request).count, 1)
        let negative = ImageVectorizeResponse.checked(svg: good, truncated: false, tokenCount: -1)
        XCTAssertEqual(svgModel.responseProblems(negative, for: request), ["tokenCount is -1"])
    }

    func testDescriptorAdvertisesOnlyWhatIsDeclared() {
        let sampled = ImageVectorizeContract.descriptor(name: "unlimited-svg", summary: "s", controls: svgModel)
        XCTAssertEqual(sampled.capability, .imageVectorize)
        XCTAssertEqual(sampled.imageVectorizeControls, svgModel)
        XCTAssertTrue(sampled.controlsMatchCapability)
        XCTAssertEqual(sampled.parameters.map(\.name), ["image", "maxTokens", "temperature", "seed"])
        XCTAssertFalse(sampled.parameters.contains { $0.name == "prompt" })
        XCTAssertTrue(sampled.parameters.first { $0.name == "maxTokens" }?.summary?.contains("1 – 30000. Default 8192") ?? false)

        let plain = ImageVectorizeContract.descriptor(name: "greedy", summary: "s", controls: greedy)
        XCTAssertEqual(plain.parameters.map(\.name), ["image", "maxTokens"])

        let mismatched = ToolDescriptor(name: "x", capability: .imageAnalysis, summary: "s",
                                        controls: .imageVectorize(svgModel))
        XCTAssertFalse(mismatched.controlsMatchCapability)
        XCTAssertNil(ImageAnalysisContract.descriptor(name: "a", summary: "s").imageVectorizeControls)
    }

    func testWireRoundTrips() throws {
        let descriptor = ImageVectorizeContract.descriptor(name: "unlimited-svg", summary: "s", controls: svgModel)
        XCTAssertEqual(try JSONDecoder().decode(ToolDescriptor.self, from: JSONEncoder().encode(descriptor)),
                       descriptor)

        XCTAssertTrue(CapabilityWire.requestType(for: .imageVectorize) == ImageVectorizeRequest.self)
        XCTAssertTrue(CapabilityWire.responseType(for: .imageVectorize) == ImageVectorizeResponse.self)
        let request = ImageVectorizeRequest(image: picture, maxTokens: 4_000, temperature: 0.2, seed: 7,
                                            mode: "diagram", metaData: ["ngramGuard": .int(32)])
        let json = try CapabilityWire.encoder().encode(CapabilityRequestEnvelope(request, package: "unlimited-svg"))
        let decoded = try CapabilityWire.decoder().decode(CapabilityRequestEnvelope.self, from: json)
        XCTAssertEqual(decoded.capability, .imageVectorize)
        let typed = try XCTUnwrap(decoded.request as? ImageVectorizeRequest)
        XCTAssertEqual(typed.image, picture)
        XCTAssertEqual(typed.maxTokens, 4_000)
        XCTAssertEqual(typed.temperature, 0.2)
        XCTAssertEqual(typed.seed, 7)
        XCTAssertEqual(typed.mode, "diagram")

        let minimal = try JSONDecoder().decode(
            ImageVectorizeRequest.self,
            from: Data(#"{"image":{"format":"png","data":"AQID"},"metaData":{}}"#.utf8))
        XCTAssertNil(minimal.maxTokens)
        XCTAssertNil(minimal.temperature)
        XCTAssertNil(minimal.seed)

        let response = ImageVectorizeResponse.checked(svg: good, truncated: false, tokenCount: 40)
        let back = try JSONDecoder().decode(ImageVectorizeResponse.self, from: JSONEncoder().encode(response))
        XCTAssertEqual(back.svg, good)
        XCTAssertTrue(back.wellFormed)
        XCTAssertFalse(back.truncated)
        XCTAssertEqual(back.tokenCount, 40)
    }
}
