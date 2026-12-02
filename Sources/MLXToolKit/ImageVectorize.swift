import Foundation

// Image vectorize (contract 1.70.0, AB-A-0367): a raster picture → an SVG document that draws it.
//
// Introduced for `unlimited-svg-swift` (mlx-think, baidu/Unlimited-SVG, a DeepSeek-OCR fine-tune).
// The model's prompt is fixed by training, so the request carries none. It writes the whole document
// token by token and can loop until the token cap (30k tokens, ~140 s, measured on a network
// diagram), so the response says whether the document was cut short and whether it parses — an
// ill-formed or truncated SVG is RETURNED FLAGGED, never thrown: a caller may still render or repair
// most of it. Before this, the package served `imageAnalysis` with mode `vectorize` and the SVG in
// `ImageAnalysisResponse.text`: a prompt the model ignores, no truncation flag, the cap and the
// sampling temperature in `metaData` (C5), and a surface that answered "describe this image" with
// SVG on a host that registered it first.

/// What an **`imageVectorize`** surface can do (contract 1.70.0): how long a document it may write,
/// what it writes when not told, and whether it samples. Required on every vectorize surface
/// (`ImageVectorizeContract.descriptor(controls:)` will not build one without it): a model that can
/// loop to its cap needs the cap known before the run.
public struct ImageVectorizeControls: Sendable, Codable, Equatable {
    /// The most tokens one request may ask for (`ImageVectorizeRequest.maxTokens`), at least 1. A
    /// request above it is refused before admission, never silently cut.
    public let maxTokens: Int
    /// The cap that applies when a request sends none, 1 … `maxTokens`. Declared separately so a
    /// surface whose model can loop does not hand every caller its largest cap by default.
    public let defaultMaxTokens: Int
    /// The surface samples at a temperature above 0 (true). False: it decodes greedily only, and a
    /// request with a temperature above 0 is refused — the caller asked for variety it would not get.
    /// A temperature of 0 is always accepted (it is greedy).
    public let sampling: Bool
    /// The result depends on `ImageVectorizeRequest.seed` (true; requires `sampling`). False: a seed
    /// changes nothing, and it is accepted and ignored, never refused.
    public let seeded: Bool

    public init(maxTokens: Int, defaultMaxTokens: Int, sampling: Bool, seeded: Bool = false) {
        self.maxTokens = maxTokens
        self.defaultMaxTokens = defaultMaxTokens
        self.sampling = sampling
        self.seeded = seeded
    }

    /// Internal inconsistencies of the declaration. Empty for a coherent one. A package's manifest
    /// test asserts this is empty (C11).
    public var declarationProblems: [String] {
        var problems: [String] = []
        if maxTokens < 1 { problems.append("maxTokens is \(maxTokens); a vectorize surface writes at least one token") }
        if defaultMaxTokens < 1 || defaultMaxTokens > maxTokens {
            problems.append("defaultMaxTokens is \(defaultMaxTokens); it must be 1 … maxTokens (\(maxTokens))")
        }
        if seeded && !sampling { problems.append("seeded without sampling: a greedy decode has nothing to seed") }
        return problems
    }

    /// The token cap a request runs under: its own `maxTokens`, or `defaultMaxTokens`.
    public func effectiveMaxTokens(for request: ImageVectorizeRequest) -> Int {
        request.maxTokens ?? defaultMaxTokens
    }

    /// Why this surface cannot take `request`, or nil when it can. The engine's pre-flight throws it
    /// as `PackageError.unsupportedRequestFeature` before admission; a package driven directly may
    /// call it first for the same refusal.
    public func refusal(for request: ImageVectorizeRequest) -> String? {
        if let problem = request.shapeProblem { return problem }
        if let asked = request.maxTokens, asked > maxTokens {
            return "maxTokens(\(asked)) — this surface writes at most \(maxTokens) tokens "
                + "(ImageVectorizeControls.maxTokens); ask for fewer, or choose a package that declares more"
        }
        if let temperature = request.temperature, temperature > 0, !sampling {
            return "temperature(\(temperature)) — this surface decodes greedily only "
                + "(ImageVectorizeControls.sampling is false); send 0 or nil, or choose a sampling package"
        }
        return nil
    }

    /// What is wrong with a response to `request` from this surface, empty when nothing is: a
    /// negative token count, more tokens than the cap that applied, a `wellFormed` flag that
    /// disagrees with `ImageVectorizeResponse.isWellFormedSVG(svg)`. The package conformance check
    /// (C2) for an `imageVectorize` surface. A truncated or ill-formed document flagged as such is
    /// a success, never a problem.
    public func responseProblems(_ response: ImageVectorizeResponse,
                                 for request: ImageVectorizeRequest) -> [String] {
        var problems: [String] = []
        let cap = effectiveMaxTokens(for: request)
        if response.tokenCount < 0 { problems.append("tokenCount is \(response.tokenCount)") }
        if response.tokenCount > cap {
            problems.append("\(response.tokenCount) tokens written under a cap of \(cap)")
        }
        let parses = ImageVectorizeResponse.isWellFormedSVG(response.svg)
        if response.wellFormed != parses {
            problems.append(parses
                ? "wellFormed is false, and the svg parses as an XML document with an <svg> root"
                : "wellFormed is true, and the svg is not an XML document with an <svg> root")
        }
        return problems
    }
}

/// Canonical **image vectorize** request (contract 1.70.0, AB-A-0367): a picture to draw as SVG.
///
/// No prompt: a vectorize model's instruction is fixed by its training. Every lever is a typed field;
/// `metaData` is for package-only levers (an n-gram loop guard, an input resolution), never the cap,
/// the temperature or the seed (C5).
public struct ImageVectorizeRequest: CapabilityRequest, Codable {
    public static var capability: Capability { .imageVectorize }

    /// The picture, read upright (EXIF orientation applied).
    public let image: Image
    /// The most tokens to write, at least 1. Nil → the surface's
    /// `ImageVectorizeControls.defaultMaxTokens`. Above its `maxTokens` is refused.
    public let maxTokens: Int?
    /// Sampling temperature, 0 or more. Nil → the surface's own default (its summary says which;
    /// Unlimited-SVG's upstream suggests 0–0.3 for diagrams and 0.5–0.8 for photos). Above 0 on a
    /// greedy-only surface is refused.
    public let temperature: Double?
    /// Sampling seed, where the surface is seeded (`ImageVectorizeControls.seeded`). Nil → the
    /// package picks one. Ignored, never refused, by an unseeded surface.
    public let seed: UInt64?
    public let mode: Mode?
    public let metaData: MetaData

    public init(image: Image, maxTokens: Int? = nil, temperature: Double? = nil, seed: UInt64? = nil,
                mode: Mode? = nil, metaData: MetaData = [:]) {
        self.image = image
        self.maxTokens = maxTokens
        self.temperature = temperature
        self.seed = seed
        self.mode = mode
        self.metaData = metaData
    }

    /// What is wrong with the request on ANY surface, or nil: a cap below 1, a temperature that is
    /// negative or not a finite number.
    public var shapeProblem: String? {
        if let maxTokens, maxTokens < 1 {
            return "maxTokens(\(maxTokens)) — a vectorize request writes at least one token"
        }
        if let temperature, !(temperature.isFinite && temperature >= 0) {
            return "temperature(\(temperature)) — a sampling temperature is a finite number, 0 or more"
        }
        return nil
    }
}

/// Canonical **image vectorize** response: the SVG document as written, and what is known about it.
///
/// **An ill-formed or truncated document is a success, flagged** — never thrown, never repaired
/// silently. A package may close an unterminated document itself only if it says so in its
/// descriptor summary, and the flags describe what it returns.
public struct ImageVectorizeResponse: CapabilityResponse, Codable {
    /// The media type of `svg`.
    public static let mediaType = "image/svg+xml"

    /// The SVG document as text (UTF-8 when written out), exactly as returned.
    public let svg: String
    /// `svg` parses as an XML document whose root element is `svg`
    /// (`ImageVectorizeResponse.isWellFormedSVG`). It says nothing about how well it draws the picture.
    public let wellFormed: Bool
    /// The model did not finish the document: generation stopped at the token cap, or at a package's
    /// own loop guard, before the model ended it.
    public let truncated: Bool
    /// Tokens the model wrote for this document (the prompt not counted).
    public let tokenCount: Int

    public init(svg: String, wellFormed: Bool, truncated: Bool, tokenCount: Int) {
        self.svg = svg
        self.wellFormed = wellFormed
        self.truncated = truncated
        self.tokenCount = tokenCount
    }

    /// A response whose `wellFormed` is computed from `svg` by the contract's own check — the way a
    /// package should build one, so every provider means the same thing by the flag.
    public static func checked(svg: String, truncated: Bool, tokenCount: Int) -> ImageVectorizeResponse {
        ImageVectorizeResponse(svg: svg, wellFormed: isWellFormedSVG(svg), truncated: truncated,
                               tokenCount: tokenCount)
    }

    /// Whether `svg` is a well-formed XML document whose root element is `svg` (any namespace
    /// prefix). An XML declaration, comments and a DOCTYPE before the root are allowed; anything
    /// that is not well-formed XML (an unclosed element, a missing `</svg>`, trailing text after
    /// the root) is not.
    public static func isWellFormedSVG(_ svg: String) -> Bool {
        guard let data = svg.data(using: .utf8), !data.isEmpty else { return false }
        let parser = XMLParser(data: data)
        let root = RootElementReader()
        parser.delegate = root
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), let name = root.name else { return false }
        return name.split(separator: ":").last == "svg"
    }
}

/// Reads the name of an XML document's root element.
private final class RootElementReader: NSObject, XMLParserDelegate {
    var name: String?
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if name == nil { name = elementName }
    }
}

/// The canonical descriptor for an image-vectorize tool. The declaration is required; the cap's
/// range, the temperature and the seed are advertised from it.
public enum ImageVectorizeContract {
    public static func descriptor(name: String, summary: String, modes: [Mode] = [],
                                  controls: ImageVectorizeControls) -> ToolDescriptor {
        var parameters: [ParameterSchema] = [
            ParameterSchema(name: "image", kind: .image, required: true,
                            summary: "The picture to draw as SVG."),
            ParameterSchema(name: "maxTokens", kind: .integer, required: false,
                            summary: "The most tokens to write, 1 – \(controls.maxTokens). "
                                + "Default \(controls.defaultMaxTokens)."),
        ]
        if controls.sampling {
            parameters.append(ParameterSchema(name: "temperature", kind: .number, required: false,
                                              summary: "Sampling temperature, 0 or more (0 = greedy)."))
        }
        if controls.seeded {
            parameters.append(ParameterSchema(name: "seed", kind: .integer, required: false,
                                              summary: "Sampling seed."))
        }
        return ToolDescriptor(name: name, capability: .imageVectorize, summary: summary,
                              parameters: parameters, supportedModes: modes,
                              controls: .imageVectorize(controls))
    }
}
