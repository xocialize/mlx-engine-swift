import Foundation

// Motion capture (contract 1.72.0, AB-A-0439): a video of a person → how their body moves, as a clip
// that any VRM humanoid can play.
//
// Introduced for MES `motion.capture` (media-engine-spec RFC 0016, the Motion profile) and its first
// provider, `mlx-gemx-swift` (NVIDIA GEM-X). Before this, the provider stood in on `videoAnalysis`
// with a magic prompt, the clip as base64 in `VideoAnalysisResponse.text` and the camera's angle in
// `metaData`: the wrong capability, untyped output and a C5 lever.

/// How the camera that filmed a video is taken to move (contract 1.72.0). Open tag, like `Mode`.
public struct MotionCaptureCamera: RawRepresentable, Sendable, Codable, Equatable, Hashable,
                                   ExpressibleByStringLiteral {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }

    /// The camera stands still. One that does move shows up in the person's path and heading.
    public static let still: MotionCaptureCamera = "still"
    /// The camera moves, and the package works out how and takes it out of the person's motion.
    public static let free: MotionCaptureCamera = "free"
}

/// Which person to follow: a point on them, `x` and `y` in SHARES of the upright picture from its
/// top-left corner (0 to 1, the convention of `ImageLocateBox`), at `time` in seconds of the video.
public struct MotionCaptureSubject: Sendable, Codable, Equatable {
    /// Nil → the start of the span that is read.
    public let time: Double?
    public let x: Double
    public let y: Double

    public init(time: Double? = nil, x: Double, y: Double) {
        self.time = time
        self.x = x
        self.y = y
    }

    /// What is wrong with the point, or nil.
    public var shapeProblem: String? {
        guard x.isFinite, y.isFinite, (0...1).contains(x), (0...1).contains(y) else {
            return "subject — x and y are shares of the upright picture from its top-left corner, 0 to 1"
        }
        if let time, !(time.isFinite && time >= 0) {
            return "subject.time(\(time)) — a moment of the video, in seconds from its start"
        }
        return nil
    }
}

/// How sure the model is that a bone stays where it is until the next frame, for each frame of the
/// motion it comes with. A player uses it to keep a planted foot from sliding on a character with
/// other proportions.
public struct MotionContacts: Sendable, Codable, Equatable {
    /// The motion's own rate and number of frames.
    public let fps: Double
    public let frames: Int
    /// VRM 1.0 humanoid bone names.
    public let bones: [String]
    /// `still[frame][i]`, 0 to 1, for `bones[i]`.
    public let still: [[Double]]

    public init(fps: Double, frames: Int, bones: [String], still: [[Double]]) {
        self.fps = fps
        self.frames = frames
        self.bones = bones
        self.still = still
    }

    public var shapeProblem: String? {
        if bones.isEmpty || Set(bones).count != bones.count { return "contacts name no bone, or one twice" }
        if still.count != frames { return "contacts have \(still.count) rows for \(frames) frames" }
        if still.contains(where: { row in row.count != bones.count || row.contains { !(0...1).contains($0) } }) {
            return "a row of contacts isn't one number from 0 to 1 for each of its \(bones.count) bones"
        }
        return nil
    }
}

/// What a **`motionCapture`** surface can do (contract 1.72.0). MES reads these as an offer's
/// `limits.max_duration_s` and its `supports` keys.
///
/// Required on every motion-capture surface (`MotionCaptureContract.descriptor(controls:)` will not
/// build one without it, the `imageLocate` precedent): an ignored point follows somebody else, an
/// ignored camera angle puts the person at the wrong distance, and nothing in the clip says so.
public struct MotionCaptureControls: Sendable, Codable, Equatable {
    /// The longest stretch of video one request may read, in seconds. Longer is refused, never cut.
    public let maxSeconds: Double
    /// The camera behaviours it can work with, its default first. At least one.
    public let cameras: [MotionCaptureCamera]
    /// It follows the person at `MotionCaptureRequest.subject`. False: it picks one itself.
    public let subject: Bool
    /// It uses `MotionCaptureRequest.fieldOfViewDegrees`. False: it works the lens out itself.
    public let fieldOfView: Bool
    /// The clip has finger bones. False: it has none, and never one held in a still pose.
    public let fingers: Bool
    /// The response carries `contacts`.
    public let contacts: Bool
    /// The hips travel through the room as the person did. False: they stay over the origin.
    public let worldPath: Bool
    /// It notices a cut in the video (`MotionCaptureResponse.cutFound`). False: it makes no promise
    /// about a video with cuts, and may follow somebody else after one without knowing.
    public let cuts: Bool
    /// The same request gives the same clip.
    public let deterministic: Bool

    public init(maxSeconds: Double, cameras: [MotionCaptureCamera] = [.still], subject: Bool = false,
                fieldOfView: Bool = false, fingers: Bool = false, contacts: Bool = false,
                worldPath: Bool = false, cuts: Bool = false, deterministic: Bool = true) {
        self.maxSeconds = maxSeconds
        self.cameras = cameras
        self.subject = subject
        self.fieldOfView = fieldOfView
        self.fingers = fingers
        self.contacts = contacts
        self.worldPath = worldPath
        self.cuts = cuts
        self.deterministic = deterministic
    }

    /// Internal inconsistencies of the declaration. Empty for a coherent one. A package's manifest
    /// test asserts this is empty (C11).
    public var declarationProblems: [String] {
        var problems: [String] = []
        if !(maxSeconds.isFinite && maxSeconds > 0) {
            problems.append("maxSeconds is \(maxSeconds); a motion-capture surface reads some of a video")
        }
        if cameras.isEmpty || Set(cameras).count != cameras.count {
            problems.append("cameras lists none, or one twice; the first is the default")
        }
        let unknown = cameras.filter { $0 != .still && $0 != .free }
        if !unknown.isEmpty {
            problems.append("cameras — not cameras this contract defines: "
                + unknown.map { "\"\($0.rawValue)\"" }.joined(separator: ", "))
        }
        return problems
    }

    /// The camera that applies to a request: its own, or this surface's default.
    public func effectiveCamera(for request: MotionCaptureRequest) -> MotionCaptureCamera {
        request.camera ?? cameras.first ?? .still
    }

    /// Why this surface cannot take `request`, or nil when it can. The engine's pre-flight throws it
    /// as `PackageError.unsupportedRequestFeature` before admission; a package driven directly may
    /// call it first for the same refusal. A length it can only learn by opening the video (a
    /// request that names no `end`, on a `Video` that doesn't say how long it is) is left to the
    /// package, which refuses it the same way.
    public func refusal(for request: MotionCaptureRequest) -> String? {
        if let problem = request.shapeProblem { return problem }
        if let end = request.end ?? request.video.durationSeconds {
            let length = end - (request.start ?? 0)
            if length > maxSeconds + MotionCaptureRequest.edgeSlack {
                return "span(\(MotionCaptureRequest.said(length)) s) — this surface reads at most "
                    + "\(MotionCaptureRequest.said(maxSeconds)) s of video at a time "
                    + "(MotionCaptureControls.maxSeconds); choose a shorter stretch with start and end"
            }
        }
        if let camera = request.camera, !cameras.contains(camera) {
            return "camera(\"\(camera.rawValue)\") — this surface works with "
                + cameras.map { "\"\($0.rawValue)\"" }.joined(separator: ", ")
                + " (MotionCaptureControls.cameras)"
        }
        if request.subject != nil, !subject {
            return "subject — this surface picks the person itself (MotionCaptureControls.subject is "
                + "false); leave it out, or choose a package that follows the one you point at"
        }
        if request.fieldOfViewDegrees != nil, !fieldOfView {
            return "fieldOfViewDegrees — this surface works the lens out itself "
                + "(MotionCaptureControls.fieldOfView is false); leave it out"
        }
        return nil
    }

    /// What is wrong with a response to `request` from this surface, empty when nothing is. The
    /// package conformance check (C2) for a `motionCapture` surface. Nobody found (`motion` nil) is
    /// an answer, never a problem.
    public func responseProblems(_ response: MotionCaptureResponse,
                                 for request: MotionCaptureRequest) -> [String] {
        var problems: [String] = []
        let span = response.span
        if !span.isValid || span.unit != .seconds {
            problems.append("the span that was read isn't a stretch of the video in seconds")
        }
        if let start = request.start, abs(start - span.start) > MotionCaptureRequest.edgeSlack {
            problems.append("start was \(start), and the span that was read starts at \(span.start)")
        }
        if let end = request.end, abs(end - span.end) > MotionCaptureRequest.edgeSlack {
            problems.append("end was \(end), and the span that was read ends at \(span.end)")
        }
        if response.camera != effectiveCamera(for: request) {
            problems.append("the camera was \"\(response.camera.rawValue)\", and "
                + "\"\(effectiveCamera(for: request).rawValue)\" applied")
        }
        if fieldOfView, response.motion != nil, response.fieldOfViewDegrees == nil {
            problems.append("the surface takes a field of view, and the response doesn't say which it used")
        }
        if let asked = request.fieldOfViewDegrees, let used = response.fieldOfViewDegrees,
           abs(asked - used) > 0.01 || response.fieldOfViewAssumed {
            problems.append("fieldOfViewDegrees was \(asked), and the response says \(used)"
                + (response.fieldOfViewAssumed ? ", assumed" : ""))
        }
        for gap in response.lost where !gap.isValid || gap.unit != .seconds
            || gap.start < span.start - 1e-6 || gap.end > span.end + 1e-6 {
            problems.append("a gap (\(gap.start) to \(gap.end)) isn't inside the span that was read, in seconds")
        }
        if zip(response.lost, response.lost.dropFirst()).contains(where: { $0.end > $1.start + 1e-6 }) {
            problems.append("the gaps aren't in order, or overlap")
        }
        if response.cutFound, !cuts { problems.append("a cut is reported by a surface that declares none") }
        guard let motion = response.motion else {
            if response.contacts != nil { problems.append("contacts without a motion") }
            return problems
        }
        if let shape = motion.shapeProblem { problems.append(shape) }
        if motion.fps > 0, abs(motion.durationSeconds - span.length) > 2 / motion.fps + 1e-6 {
            problems.append("the clip is \(MotionCaptureRequest.said(motion.durationSeconds)) s for a span of "
                + "\(MotionCaptureRequest.said(span.length)) s")
        }
        let hands = motion.bones.filter(Motion.isFinger).count
        if fingers != (hands > 0) {
            problems.append(fingers ? "the surface declares fingers, and the clip has none"
                                    : "the surface declares no fingers, and the clip has \(hands) finger bones")
        }
        if contacts != (response.contacts != nil) {
            problems.append(contacts ? "the surface declares contacts, and the response has none"
                                     : "the surface declares no contacts, and the response has some")
        }
        if let given = response.contacts {
            if let shape = given.shapeProblem { problems.append(shape) }
            if given.frames != motion.frames || abs(given.fps - motion.fps) > 1e-6 {
                problems.append("contacts have \(given.frames) frames at \(given.fps) fps, the motion "
                    + "\(motion.frames) at \(motion.fps)")
            }
        }
        return problems
    }
}

/// Canonical **motion capture** request (contract 1.72.0, AB-A-0439): a video, and which person and
/// stretch of it to read.
///
/// Every lever MES's `motion.capture` has is a typed field; `metaData` is for package-only levers,
/// never the span, the subject, the camera or its angle (C5).
public struct MotionCaptureRequest: CapabilityRequest, Codable {
    public static var capability: Capability { .motionCapture }

    /// The video, read upright (the rotation its file asks for applied first). Its sound is ignored.
    public let video: Video
    /// The stretch to read, in seconds of the video. Nil → its beginning, its end. A surface NEVER
    /// shortens it to fit: longer than `MotionCaptureControls.maxSeconds`, or past the video's end,
    /// is refused.
    public let start: Double?
    public let end: Double?
    /// The person to follow. Nil → the package picks (the largest, say) and says when others were
    /// there (`MotionCaptureResponse.severalPeople`).
    public let subject: MotionCaptureSubject?
    /// Nil → the surface's default, the first of `MotionCaptureControls.cameras`.
    public let camera: MotionCaptureCamera?
    /// How much the camera sees from side to side, in degrees. Nil → the package's own assumption.
    public let fieldOfViewDegrees: Double?
    public let mode: Mode?
    public let metaData: MetaData

    public init(video: Video, start: Double? = nil, end: Double? = nil,
                subject: MotionCaptureSubject? = nil, camera: MotionCaptureCamera? = nil,
                fieldOfViewDegrees: Double? = nil, mode: Mode? = nil, metaData: MetaData = [:]) {
        self.video = video
        self.start = start
        self.end = end
        self.subject = subject
        self.camera = camera
        self.fieldOfViewDegrees = fieldOfViewDegrees
        self.mode = mode
        self.metaData = metaData
    }

    /// How far a span may reach past what the video says its length is: containers round.
    public static let edgeSlack = 0.05
    static func said(_ seconds: Double) -> String { String(format: "%.2f", seconds) }

    /// What is wrong with the request on ANY surface, or nil: a stretch that isn't one, a point
    /// outside the picture or outside the stretch, an angle no lens has, or, where the video says how
    /// long it is, a stretch or a moment past its end.
    public var shapeProblem: String? {
        if let start, !(start.isFinite && start >= 0) {
            return "start(\(start)) — seconds from the video's start, 0 or more"
        }
        if let end, !(end.isFinite && end > (start ?? 0)) {
            return "end(\(end)) — the end of the stretch comes after its start (\(start ?? 0))"
        }
        if let fieldOfViewDegrees, !(fieldOfViewDegrees > 0 && fieldOfViewDegrees < 180) {
            return "fieldOfViewDegrees(\(fieldOfViewDegrees)) — an angle between 0 and 180, neither included"
        }
        if let subject {
            if let problem = subject.shapeProblem { return problem }
            if let time = subject.time, time < (start ?? 0) || time > (end ?? .infinity) {
                return "subject.time(\(time)) — outside the stretch that is read"
            }
        }
        if let length = video.durationSeconds {
            for (name, value) in [("start", start), ("end", end), ("subject.time", subject?.time)] {
                if let value, value > length + Self.edgeSlack || (name == "start" && value >= length) {
                    return "\(name)(\(value)) — the video is \(Self.said(length)) s long"
                }
            }
        }
        return nil
    }
}

/// Canonical **motion capture** response: the clip, and what was read and seen.
///
/// **Nobody found is an answer** (`motion` nil, `foundNobody`), never an error, and a package must not
/// make up a still person to avoid it (MES: the job fails with `person_not_found`). A person lost for
/// part of the span is a success: the clip covers the whole span and `lost` says where it is a guess.
public struct MotionCaptureResponse: CapabilityResponse, Codable {
    /// Nil when no person was found in the span, or none at the request's `subject`.
    public let motion: Motion?
    /// Exactly where the surface declares it (`MotionCaptureControls.contacts`).
    public let contacts: MotionContacts?
    /// The stretch of the video that was read, in seconds.
    public let span: VideoSpan
    /// The camera behaviour that applied.
    public let camera: MotionCaptureCamera
    /// The field of view that was used, and whether the package assumed it.
    public let fieldOfViewDegrees: Double?
    public let fieldOfViewAssumed: Bool
    /// Where the person was out of the picture or lost, in seconds of the video, in order.
    public let lost: [VideoSpan]
    /// Others were in view.
    public let severalPeople: Bool
    /// The span has a cut in it (`MotionCaptureControls.cuts`).
    public let cutFound: Bool

    public init(motion: Motion?, contacts: MotionContacts? = nil, span: VideoSpan,
                camera: MotionCaptureCamera = .still, fieldOfViewDegrees: Double? = nil,
                fieldOfViewAssumed: Bool = false, lost: [VideoSpan] = [], severalPeople: Bool = false,
                cutFound: Bool = false) {
        self.motion = motion
        self.contacts = contacts
        self.span = span
        self.camera = camera
        self.fieldOfViewDegrees = fieldOfViewDegrees
        self.fieldOfViewAssumed = fieldOfViewAssumed
        self.lost = lost
        self.severalPeople = severalPeople
        self.cutFound = cutFound
    }

    public var foundNobody: Bool { motion == nil }
}

/// The canonical descriptor for a motion-capture tool. The declaration is required, and only the
/// levers it honors are advertised.
public enum MotionCaptureContract {
    public static func descriptor(name: String, summary: String, modes: [Mode] = [],
                                  controls: MotionCaptureControls) -> ToolDescriptor {
        var parameters: [ParameterSchema] = [
            ParameterSchema(name: "video", kind: .video, required: true,
                            summary: "A video of a person, one shot."),
            ParameterSchema(name: "start", kind: .number, required: false,
                            summary: "Where to start reading, in seconds. Default: the beginning."),
            ParameterSchema(name: "end", kind: .number, required: false,
                            summary: "Where to stop, in seconds. Default: the end. At most "
                                + "\(MotionCaptureRequest.said(controls.maxSeconds)) s are read at a time."),
        ]
        if controls.subject {
            parameters.append(ParameterSchema(
                name: "subject", kind: .object, required: false,
                summary: "The person to follow: x and y in shares of the picture, and a time in seconds."))
        }
        if controls.cameras.count > 1 {
            parameters.append(ParameterSchema(
                name: "camera", kind: .string, required: false,
                summary: "How the camera moves: " + controls.cameras.map(\.rawValue).joined(separator: ", ")
                    + ". Default \(controls.cameras[0].rawValue)."))
        }
        if controls.fieldOfView {
            parameters.append(ParameterSchema(
                name: "fieldOfViewDegrees", kind: .number, required: false,
                summary: "How much the camera sees from side to side, in degrees."))
        }
        return ToolDescriptor(name: name, capability: .motionCapture, summary: summary,
                              parameters: parameters, supportedModes: modes,
                              controls: .motionCapture(controls))
    }
}
