/// The canonical capability surfaces MLXEngine exposes.
///
/// Capability is the *contract*: each case is a tool surface with one canonical input
/// schema and one canonical output artifact type. The enum is core-owned and **additive
/// only** — new cases arrive at minor contract versions and never invalidate existing
/// packages, *provided consumers switch with `@unknown default`* (C12). Contributors do
/// not add cases unilaterally; an addition is a versioned core change.
public enum Capability: String, Codable, Sendable, CaseIterable, Hashable {
    case tts
    case textToImage
    case imageEdit
    case textToVideo
    case llm
    case imageAnalysis
    case videoAnalysis
    case audioSeparation
    case speechEmotion
    case audioCodec
    case audioPolish
    case imageQualityScore
    case imageRestore
    case imageUpscale
    case videoUpscale
    case frameInterpolate
    case contentClassify
    case opticalFlow
    case soundEffect
    /// Instruction-driven **video** editing — source video (+ optional reference
    /// images) + prompt → edited video. Contract 1.3.0; introduced by Bernini-R's
    /// v2v/rv2v. (Image editing is `imageEdit`; reference-conditioned *generation*
    /// rides `textToVideo.referenceImages`, and audio-driven *generation* rides
    /// `textToVideo.initAudio` (1.40.0) — an edit has a source video, a2v does not.)
    case videoEdit
    /// Audio-driven **lip-sync / face reenactment** — a source face video + driving audio →
    /// a video whose mouth/lower-face is regenerated to match the speech. Contract 1.4.0;
    /// introduced by MuseTalk. (Distinct from `textToVideo`: conditioned on a source face and
    /// an audio track, not a text prompt.)
    case talkingHead
    /// Foreground **matte extraction** — an image → a single-channel matte (alpha / coverage map,
    /// 0 = background … 1 = foreground). Binary segmentation vs. soft alpha is chosen per-request
    /// (`MattingRequest.preferredKind`). The matte is a **first-class, reusable signal** — other
    /// capabilities consume it as a weight map (region-aware `imageRestore`/`imageUpscale`,
    /// `opticalFlow`-guided temporal propagation), so background removal is one consumer, not the
    /// only one. Contract 1.5.0; introduced by BiRefNet. (Distinct from `imageEdit`, which returns a
    /// full edited `Image`; matting returns the alpha, not a composited cutout.)
    case matting
    /// **Defect detection** — an image → a mask of physical damage on it (scratches, tears, dust,
    /// cracks). The DETECTION half of automatic damage repair: its canonical consumer is
    /// `imageInpaint` (detect → mask → fill — no hand-painted brush mask). Distinct from `matting`
    /// (what is the foreground?) and `promptSegment` (segment the indicated object): this asks
    /// *what should not be here*. Returns a `Matte` — binary (inpaint-ready) or soft (raw
    /// probability) per the request. Contract 1.31.0; introduced by the BOPBTL scratch detector.
    case defectDetect
    /// **Character animation / motion transfer** — a reference character `Image` + a driving
    /// `Video` → a video of that character performing the driving performance. Two semantics ride
    /// the `mode` tag: `.animation` (the reference identity performs the driving motion) and
    /// `.replacement` (the reference identity is swapped into the driving clip). An optional
    /// `drivingMask` video supplies spatial control and an optional `prompt` adds text steering.
    /// Contract 1.6.0; introduced by SCAIL-2, and the lane shared by Wan2.2-Animate (model-specific
    /// driver encodings — color-coded masks, pose/face extraction — stay package-internal
    /// preprocessing, not request fields). (Distinct from `textToVideo` — conditioned on a
    /// reference identity + a driving video, not a text prompt; distinct from `videoEdit` — the
    /// driving clip is a performance source, not the artifact being edited; distinct from
    /// `talkingHead` — full-body video-driven, not audio-driven facial.)
    case characterAnimation
    /// **Automatic colorization** — a grayscale / desaturated `Image` → a plausibly colorized
    /// `Image` at the same dimensions. Color is *invented* (no reference), so unlike `imageRestore`
    /// there is no full-reference quality floor — it's an opt-in enhance-style transform. Contract
    /// 1.7.0; introduced by DDColor. (Distinct from `imageEdit`, which is instruction-driven and may
    /// restructure content; from `imageRestore`, which cleans artifacts without adding color; and
    /// from `imageUpscale`, which changes resolution.)
    case imageColorize
    /// **Promptable segmentation** — an `Image` + point/box prompts → a single-channel `Matte` of the
    /// indicated object. Interactive (the caller clicks/boxes the thing to segment), unlike `matting`'s
    /// automatic foreground extraction. Output is the same `Matte` artifact, so consumers (Extract's
    /// cutout, Erase's fill mask) treat it uniformly. Contract 1.9.0; introduced by EdgeTAM (on-device
    /// SAM 2). (Distinct from `matting` — promptable vs automatic, same `.matte` output; the shared
    /// promptable-mask lane for Extract Stage-2 click-select and Erase click-to-erase.)
    case promptSegment
    /// **Object removal / inpainting** — an `Image` + a `mask` (white = remove) → an `Image` with the
    /// masked region plausibly filled from surrounding context, at the same dimensions. The fill is
    /// *invented* (no full-reference floor) — an opt-in transform. Contract 1.8.0; introduced by LaMa
    /// (+ MI-GAN fast tier). The two-input (image **and** mask) shape is unique to this surface.
    /// (Distinct from `imageEdit` — instruction-driven, may add new content; from `matting` — returns
    /// the mask, not a filled image. The "what to remove" mask is produced upstream, e.g. by `matting`.)
    case imageInpaint
    /// **Promptable video object tracking** — a `Video` + point/box prompts on one frame → a per-frame
    /// `Matte` track of the indicated object across the whole clip (masklet propagation). The temporal
    /// extension of `promptSegment`: click an object once, get its mask on every frame. Output is a
    /// **sequence** of `Matte`s (`CanonicalOutput.matteSequence`), lossless per-frame (not a re-encoded
    /// mask video). Contract 1.11.0; introduced by EdgeTAM (on-device SAM 2). (Distinct from
    /// `promptSegment` — propagates through time vs a single still; from `matting` — promptable +
    /// temporal. The video masklet lane for Erase click-to-erase across frames + Extract video cutout.)
    case trackObject
    /// **Single-image → 3D** — one `Image` → a 3D triangle mesh (`CanonicalOutput.mesh`, GLB bytes).
    /// The geometry is *invented* from a single view (no multi-view reconstruction). Resolution tier
    /// (voxel grid 512/1024/1536) rides `mode`. Contract 1.12.0; introduced by Pixal3D / TRELLIS.2.
    /// (Distinct from every existing surface — the first capability whose artifact is a 3D mesh, not a
    /// 2D image / video / matte. Background removal of the input is package-internal preprocessing,
    /// reusing the shipped BiRefNet `matting`, not a request field.)
    case imageTo3D
    /// **Text embedding** — a batch of texts → one dense vector per text, for semantic retrieval.
    /// Asymmetric-retrieval-aware: `inputType` distinguishes query-side texts (which receive an
    /// instruction prefix) from stored document-side texts (which don't), and an optional
    /// Matryoshka `dimensions` truncates before L2-normalization so a consumer can shrink its
    /// index. Vectors ride the response directly (`EmbedResponse.vectors`, the
    /// `imageQualityScore` non-Artifact precedent) — an index must never mix models or
    /// dimensions, so the response also carries `modelID` + `dimension` provenance. Contract
    /// 1.15.0; introduced by Qwen3-Embedding-0.6B. (Distinct from `llm` — deterministic
    /// text → vector encoding, no generation; from `MLXRetrievalKit` — that is web search,
    /// not vector production.)
    case embed
    /// **Late-interaction (multi-vector) embedding** — a batch of texts → one **per-token vector
    /// matrix** per text, for ColBERT-style retrieval scored by MaxSim (sum over query tokens of
    /// the max dot against document tokens). Query-side texts are encoded with the model's
    /// trained fixed-length expansion; document-side texts are variable-length with model-side
    /// token filtering (e.g. a punctuation skiplist). Matrices ride the response directly
    /// (`MultiVectorEmbedResponse.multiVectors`, the `embed` non-Artifact precedent) with
    /// `modelID` + `dimension` provenance — an index must never mix models or dimensions.
    /// Contract 1.32.0; introduced by LFM2.5-ColBERT-350M. (Distinct from `embed` — that is one
    /// dense vector per text and the two are not interchangeable: a multi-vector matrix cannot
    /// ride `EmbedResponse.vectors` without breaking its one-vector-per-text order contract, and
    /// pooling a ColBERT head into a single vector emits a wrong-space vector. The scoring
    /// helper lives on `MultiVectorEmbedContract.maxSim` so every consumer scores identically.)
    case multiVectorEmbed
    /// **Speech-to-text** — a speech `Audio` clip (+ optional BCP-47 `language` hint, nil = auto-detect)
    /// → the transcript with native punctuation/capitalization, plus timestamped segments and the
    /// detected language. Utterance-shaped and one-shot: the caller sends a complete utterance; live
    /// partial hypotheses are NOT this surface (that is the deferred token-streaming contract,
    /// companion N2 — same boundary `RunPhase` drew in 1.18.0). Contract 1.20.0; introduced by
    /// Nemotron 3.5 ASR streaming (cache-aware FastConformer-RNNT; the model's internal chunked
    /// streaming is package-internal memory discipline, not a request surface). (Distinct from
    /// `speechEmotion` — transcription, not classification; from `llm` — deterministic audio → text
    /// recognition, not generation.)
    case stt
    /// **Mesh auto-rigging** — a 3D triangle `Mesh` (GLB) → the SAME mesh with a skeleton + skin
    /// weights injected (`CanonicalOutput.mesh`, rigged GLB bytes). Two modes ride `mode`
    /// (`MeshRigContract.auto` = generate skeleton + skin · `.skinOnly` = predict skin for a
    /// caller-provided skeleton). Contract 1.19.0; introduced by SkinTokens. (Distinct from
    /// `imageTo3D`: that INVENTS geometry from an image; this takes existing geometry and adds a
    /// rig — mesh-in / rigged-mesh-out, the first surface whose input AND output are `Mesh`.
    /// The companion-character path: a VRM's own skeleton → `skinOnly` → skinned VRM.)
    case meshRig
    /// **Exposure / lighting correction** — an `Image` → the SAME scene re-exposed (lifted shadows,
    /// recovered mid-tones) at the same dimensions, plus a `strength` dial. Contract 1.29.0;
    /// introduced by HVI-CIDNet.
    ///
    /// Deliberately NOT folded into `imageRestore`. Three reasons: the request carries a
    /// **strength** parameter that restoration has no notion of; the operation is **continuously
    /// dialable and reversible in intent** (an exposure choice) rather than a defect being removed;
    /// and it needs a **bypass** — low-light models drive output toward a target mean luma
    /// regardless of input, so on an already-correctly-exposed image they *degrade* it (measured:
    /// 16–23 dB across HVI-CIDNet's checkpoints). A planner asking "restore this" must not
    /// silently re-expose a correctly-exposed photo, and a user asking "brighten this" would not
    /// think to look under restoration.
    ///
    /// (Distinct from `imageRestore` — that removes defects at fixed appearance; from `imageEdit` —
    /// instruction-driven and free to invent content; from `imageColorize` — adds chroma to
    /// greyscale rather than redistributing luminance.)
    case imageRelight
    /// **Layer decomposition** — one flattened design `Image` → an ordered stack of RGBA layers
    /// (front-most first, straight alpha, all at one size) that composites back to it, plus the
    /// model's full-canvas composite when it produces one. Driven by an optional per-layer `spec` and
    /// a `layerCount`. The canonical consumer is an editor's "import a flat design as editable layers".
    /// Contract 1.48.0; introduced by Ming-Image-0.1-Design-Layer.
    ///
    /// (Distinct from `matting` — one foreground alpha; from `promptSegment` — one indicated object;
    /// from `imageEdit` — one edited image: this returns the whole design as layers.)
    case layerDecompose
    /// **Speech editing** — an existing speech take (`Audio`) + its transcript → the SAME words in the
    /// SAME voice, re-delivered per one `SpeechEditOperation`: another emotion or speaking style,
    /// inserted non-verbal sounds, denoised, or with its silences trimmed. Contract 1.50.0; introduced
    /// by Step-Audio-EditX.
    ///
    /// (Distinct from `tts` — there is no text to synthesise, the take IS the input; from `audioPolish`
    /// — signal-domain mastering that preserves content by construction, whereas this REGENERATES the
    /// take, so its words need checking afterwards; from `audioSeparation` — that splits a mix.)
    case speechEdit
    /// **Music (lyrics-to-song)** — a style `caption` + `lyrics` with section tags (+ a length, a seed,
    /// a guidance scale) → one stereo song (`Audio`, `.wav`) and whether it was cut short. Three models
    /// that share no protocol land on it, so everything beyond that core is a PACKAGE-DECLARED FEATURE
    /// (`MusicControls.features`, required on every music surface): score planning in and the ABC score
    /// out (YuE2-3B), a timbre reference clip, a source clip to cover / repaint / extend, bpm / key /
    /// time-signature anchors, a vocal language and timed lyrics out (ACE-Step 1.5), or none of them
    /// (MiniMax Music 3). The engine refuses an undeclared input feature before admission. Contract
    /// 1.56.0; introduced for mlx-yue2-swift (AB-A-0201) and shaped for all three (AB-A-0202).
    ///
    /// (Distinct from `tts` — sung music with structure, not speech; from `soundEffect` — a prompt and a
    /// duration with no lyrics, no plan and no editable score; from `speechEdit` / `audioPolish` — those
    /// take an existing take, this writes a song. A cover of a source clip rides this surface's `edit`,
    /// not `speechEdit`, because the output is a new performance of a SONG, not the same words
    /// re-delivered.)
    case music
    /// **Character part** — a reference of ONE part of a character (a picture of the character plus
    /// the box the part is read from, or a point cloud of the part's shape) + optionally the BODY it
    /// goes on (a VRM / rigged GLB) → that part as an ITEM (`CanonicalOutput.mesh`, GLB bytes): its own
    /// geometry, skinned to bones named as on the body, placed on the body, with secondary-motion
    /// physics (`VRMC_springBone`) where the surface declares it. Which parts a surface makes (hair,
    /// garment, accessory), which sources it reads and which levers it honors are a PACKAGE
    /// DECLARATION (`CharacterPartControls`, required), and the engine refuses the rest before
    /// admission. Contract 1.63.0; introduced by HairDeck (`mlx-hairdeck-swift`, AB-A-0277).
    ///
    /// (Distinct from `imageTo3D` — that INVENTS a free-standing object from a picture and has no
    /// body, no box and no rig, so a planner asking "make this picture 3D" must never be handed hair
    /// alone; and its `image` is required, where a part can come from a point cloud. Distinct from
    /// `meshRig` — that rigs geometry the caller already has; this GENERATES the geometry and returns
    /// it already rigged and fitted. Merging the item into the avatar file is the consumer's step.)
    case characterPart
    /// **Image locate** — a picture + a phrase naming what to find (+ how many) → WHERE those things
    /// are, as typed boxes best first (`ImageLocateResponse.boxes`; `CanonicalOutput.structuredText`):
    /// shares of the upright image from its top-left corner, an optional label and score each. An
    /// empty list is a success ("not there"). How many boxes a surface returns and whether it scores
    /// them are a PACKAGE DECLARATION (`ImageLocateControls`, required). Contract 1.66.0; introduced
    /// for MES `image.locate` (RFC 0010) and `mlx-locate-swift` (AB-A-0295).
    ///
    /// (Distinct from `imageAnalysis` — that answers in free text, whatever the model chose to say;
    /// boxes as JSON in that text are untyped and a cap in `metaData` is a C5 lever. Distinct from
    /// `promptSegment` — that takes the place (points / a box) as INPUT and returns a mask; this
    /// FINDS the place from words and returns a box a client can pass on.)
    case imageLocate
    /// **Image vectorize** — a raster picture → an SVG document that draws it
    /// (`ImageVectorizeResponse.svg`, media type `image/svg+xml`; `CanonicalOutput.structuredText`),
    /// with whether it parses (`wellFormed`) and whether the model finished it (`truncated`). An
    /// ill-formed or truncated document is RETURNED FLAGGED, never thrown. No prompt: the model's
    /// instruction is fixed by training. The token cap, its default and whether the surface samples
    /// are a PACKAGE DECLARATION (`ImageVectorizeControls`, required). Contract 1.70.0; introduced for
    /// `unlimited-svg-swift` (baidu/Unlimited-SVG, mlx-think, AB-A-0367).
    ///
    /// (Distinct from `imageAnalysis` — that answers a prompt in free text; SVG in that text has no
    /// truncation flag, its levers ride `metaData` (C5), and a vectorizer registered first there
    /// answers every imageAnalysis request with SVG. Distinct from `textToImage` / `imageEdit` — those
    /// return pixels.)
    case imageVectorize
    /// **Motion capture** — a video of a person → how their body moves (`MotionCaptureResponse.motion`,
    /// `CanonicalOutput.motion`): a clip over VRM's humanoid bones that a player puts on a character.
    /// Optionally which stretch, which person, how the camera moved and its angle. Nobody found is an
    /// answer (`motion` nil), and a person lost for part of the span is reported, never hidden. The
    /// longest video, the cameras, whether it follows a point, reads fingers and gives contacts are a
    /// PACKAGE DECLARATION (`MotionCaptureControls`, required). Contract 1.72.0; introduced for MES
    /// `motion.capture` (RFC 0016) and `mlx-gemx-swift` (AB-A-0439).
    ///
    /// (Distinct from `videoAnalysis` — that answers a prompt in free text; a clip in that text is
    /// untyped, and its levers ride `metaData` (C5). Distinct from `characterAnimation` — that takes a
    /// driving video too, and returns PIXELS of a character moving like it; this returns the motion, for
    /// any character. Distinct from `trackObject` — that says where a thing is in each frame, not how a
    /// body turns.)
    case motionCapture
}

/// The fixed output artifact kind for a capability. Not negotiable per package (C2).
public enum CanonicalOutput: String, Codable, Sendable {
    case audio
    case image
    case video
    case text
    case structuredText
    case codes
    case flow
    /// A single-channel matte / alpha map (grayscale). The canonical output of `matting`.
    case matte
    /// A time-ordered **sequence** of mattes (one per video frame) — a masklet. The canonical output of
    /// `trackObject`. Lossless per-frame (each element is a `Matte`), distinct from `.video` so generic
    /// consumers don't treat a mask track as a single playable clip.
    case matteSequence
    /// A 3D triangle **mesh** (vertices + faces), serialized as GLB bytes. The canonical output of
    /// `imageTo3D`, `meshRig` and `characterPart`. Net-new artifact kind (all others are 2D image / video / audio / text / matte) —
    /// distinct from `.image`/`.video` so generic consumers don't treat geometry as a rendered frame.
    case mesh
    /// A humanoid **motion** over time (`Motion`), serialized as a VRM Animation. The canonical output of
    /// `motionCapture`. Its bytes are a GLB like a mesh's, and it has no surface: distinct from `.mesh` so
    /// a consumer doesn't try to render it (contract 1.72.0).
    case motion
}

extension Capability {
    /// The canonical output for this capability (TTS -> .wav audio, T2I -> image, ...).
    public var canonicalOutput: CanonicalOutput {
        switch self {
        case .tts: return .audio
        case .textToImage: return .image
        case .imageEdit: return .image
        case .textToVideo: return .video
        case .llm: return .text
        case .imageAnalysis, .videoAnalysis: return .structuredText
        case .audioSeparation: return .audio
        case .speechEmotion: return .structuredText
        case .audioCodec: return .codes
        case .audioPolish: return .audio
        case .imageQualityScore: return .structuredText
        case .imageRestore: return .image
        case .imageUpscale: return .image
        case .videoUpscale: return .video
        case .frameInterpolate: return .video
        case .contentClassify: return .structuredText
        case .opticalFlow: return .flow
        case .soundEffect: return .audio
        case .videoEdit: return .video
        case .talkingHead: return .video
        case .matting: return .matte
        case .defectDetect: return .matte
        case .characterAnimation: return .video
        case .imageColorize: return .image
        case .imageInpaint: return .image
        case .promptSegment: return .matte
        case .trackObject: return .matteSequence
        case .imageTo3D: return .mesh
        case .embed: return .structuredText
        case .multiVectorEmbed: return .structuredText
        case .stt: return .text
        case .meshRig: return .mesh
        case .imageRelight: return .image
        case .layerDecompose: return .image
        case .speechEdit: return .audio
        case .music: return .audio
        case .characterPart: return .mesh
        case .imageLocate: return .structuredText
        case .imageVectorize: return .structuredText
        case .motionCapture: return .motion
        }
    }
}
