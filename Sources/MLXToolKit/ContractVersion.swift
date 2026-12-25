// MLXToolKit — the MLXEngine contract surface.
//
// MLXEngine is a runtime *coordinator*, not an inference engine. Packages do inference;
// the engine instantiates, holds, drives, and evicts them (inversion of control). These
// types are the contract a package conforms to so the engine can own its lifecycle and
// expose it uniformly. Build via Xcode / xcodebuild (macOS 26.2+).

/// A simple semantic version.
public struct SemanticVersion: Sendable, Codable, Equatable, Comparable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public var description: String { "\(major).\(minor).\(patch)" }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

/// The conformance-contract version this build of MLXToolKit defines.
///
/// Every conformant package declares the contract version it targets (C0). The contract is
/// additive at minor versions; breaking changes bump the major and carry a deprecation window.
public enum ContractVersion {
    // 1.1.0 (2026-06-10, additive): TTSRequest.referenceTranscript (ICL cloning transcript,
    // promoted from metaData when the second package needed it) + Quant.int5/.int6
    // (mlx-community ships 5/6-bit conversions broadly).
    // 1.2.0 (2026-06-12, additive): two capabilities landed together —
    //   • `imageEdit` (+ IEditRequest/IEditResponse/IEditContract) — instruction-driven editing,
    //     multi-image-first (introduced by Qwen-Image-Edit-2511; planned since the Lance scoping).
    //   • `soundEffect` (+ SoundEffectRequest/Response/Contract) — text → SFX audio (MOSS-SoundEffect).
    // 1.3.0 (2026-06-13, additive): video editing + reference-conditioned generation —
    //   • `videoEdit` (+ VEditRequest/VEditResponse/VEditContract) — source video (+ optional
    //     reference images) + prompt → edited video (introduced by Bernini-R's v2v/rv2v).
    //   • `T2VRequest.referenceImages` — subject-consistent reference-to-video generation (r2v),
    //     promoted to a canonical field (mirrors `initImage` for i2v).
    // 1.4.0 (2026-06-14, additive): audio-driven lip-sync —
    //   • `talkingHead` (+ TalkingHeadRequest/Response/Contract) — source face video + driving
    //     audio → re-lip-synced video (introduced by MuseTalk).
    // 1.5.0 (2026-06-18, additive): foreground matte extraction —
    //   • `matting` (+ MattingRequest/Response/Contract) — image → single-channel `Matte`
    //     (binary segmentation or soft alpha, per `preferredKind`); introduced by BiRefNet.
    //   • `CanonicalOutput.matte` + the `Matte` artifact — a first-class, reusable matte signal
    //     (consumed as a weight map by region-aware restore/upscale + flow-guided propagation).
    // 1.6.0 (2026-06-22, additive): character animation / motion transfer —
    //   • `characterAnimation` (+ CharacterAnimationRequest/Response/Contract) — reference character
    //     `Image` + driving `Video` → video of that character performing the driving performance
    //     (introduced by SCAIL-2; the lane shared by Wan2.2-Animate). Canonical output `Video`.
    //   • `Mode.animation`/`.replacement` — animate-the-reference vs swap-into-the-driving-clip,
    //     a per-request tag (same input artifacts, different output semantics; SCAIL's `replaceFlag`).
    //   • `Specialty.poseless`/`.poseDriven` — distinguishes SCAIL (no skeleton dependency) from
    //     Wan2.2-Animate (explicit pose/face conditioning) for Model-Manager ranking.
    //     The request is LANE-READY: `drivingMask`/`prompt` are optional now so Wan2.2-Animate
    //     plugs into the same capability with no further contract bump.
    // 1.7.0 (2026-06-23, additive): automatic colorization —
    //   • `imageColorize` (+ ColorizeRequest/Response/Contract) — grayscale/desaturated `Image` →
    //     colorized `Image` at the same dimensions (introduced by DDColor). Canonical output `Image`.
    //   • `ColorizeContract.fast`/`.best`/`.artistic` — quality/style tier Modes (DDColor convnext-t
    //     vs convnext-l vs the artistic checkpoint); same input artifact, so a Mode tag (C4), not a surface.
    // 1.8.0 (2026-06-24, additive): object removal / inpainting —
    //   • `imageInpaint` (+ InpaintRequest/Response/Contract) — Image + mask (white=remove) → filled
    //     Image at the same dimensions (introduced by LaMa, + MI-GAN fast tier). Canonical output Image.
    //   • The first **two-input** surface (image AND mask). `InpaintContract.best`(LaMa)/`.fast`(MI-GAN).
    // 1.9.0 (2026-06-24, additive): raw-pixel image boundary —
    //   • `Image.Format.rawBGRA8` (+ `Image.bytesPerRow`, `Image.rawBGRA8(...)`) — raw interleaved
    //     BGRA8 pixel bytes in `data`, skipping the per-tile PNG encode/decode + 8-bit clamp at the
    //     model boundary for in-process consumers (ForgeOptimizer EngineImageEnhancer, BRIDGE-024).
    //   • Still serialized round-trip form (V1 rule holds, no contract fork); `width`/`height` required,
    //     `bytesPerRow` optional (defaults to width*4). png/jpeg call sites untouched (param defaulted).
    //     First adopters: NAFNet (imageRestore) + Real-ESRGAN (imageUpscale); other image capabilities
    //     opt in by branching their Image→pixel-buffer codec. A later `.rawRGBA16Half` is the 16-bit step.
    // 1.10.0 (2026-06-25, additive): promptable segmentation —
    //   • `promptSegment` (+ PromptSegmentRequest/Response/Contract) — Image + point/box prompts →
    //     `Matte` of the prompted object (introduced by EdgeTAM, on-device SAM 2). Reuses the `.matte`
    //     output (shared with `matting`); the interactive click/box-select lane for Extract + Erase.
    // 1.11.0 (2026-06-25, additive): promptable video object tracking —
    //   • `trackObject` (+ TrackObjectRequest/Response/Contract) — `Video` + point/box prompts on one
    //     frame → a per-frame `Matte` track of the object across the clip (masklet propagation); the
    //     temporal extension of `promptSegment` (introduced by EdgeTAM's video memory stack). V1 single
    //     object; the request is lane-ready for multi-object (additive) without a further bump.
    //   • `CanonicalOutput.matteSequence` — a time-ordered sequence of mattes (lossless per-frame, not a
    //     re-encoded mask video — hard edges survive); distinct from `.video` so consumers don't treat a
    //     mask track as a single playable clip. The request carries the whole `Video` (bytes); the
    //     runtime package decodes to frames (`FrameStreamNative`) — same convention as videoUpscale.
    // 1.12.0 (2026-06-26, additive): single-image to 3D —
    //   • `imageTo3D` (+ ImageTo3DRequest/Response/Contract) — one `Image` -> a 3D triangle mesh
    //     (introduced by Pixal3D / TRELLIS.2). Resolution tier (voxel grid 512/1024/1536) rides
    //     `mode` (`ImageTo3DContract.res512`/`.res1024`/`.res1536`); same input artifact, so a Mode
    //     tag (C4), not a surface. Input bg-removal reuses the shipped BiRefNet `matting` internally.
    //   • `CanonicalOutput.mesh` + the `Mesh` artifact (GLB bytes; geometry + vertex color in V1) —
    //     the first non-2D artifact kind (all others image/video/audio/text/matte). A later
    //     PBR-texture bake stays the same `.glb` artifact (no fork).
    // 1.13.0 (2026-06-27, additive): config-aware memory footprint —
    //   • `FootprintConfigured` (opt-in protocol; `var residentBytesHint: UInt64?`) — lets a config
    //     declare the *selected* variant's resident bytes when two modes share a quant so the
    //     `QuantFootprint` (keyed on quant) can't distinguish them (BiRefNet `fast`@1024 ≈ 4.9 GB vs
    //     `best`@2048 ≈ 18.3 GB, both fp16). The engine charges the hint over the quant match over the
    //     largest-that-fits survey; nil is safe. Detected by `as?` at registration like `QuantConfigured`.
    //     The hint is the max-over-phase working set (not the sum) — the manifest principle. Pairs with
    //     the R-MEM-1 real-pressure admission trigger (MLXServeCore) closing the declared-bytes-only gap.
    // 1.14.0 (2026-06-30, additive): persistent/transient footprint split + budget-aware load —
    //   • `QuantFootprint.peakActivationBytes` (default 0) — the transient activation scratch live only
    //     during inference, on top of the persistent `residentBytes` weights. Because inference is
    //     serialized (`@InferenceActor`), the engine reserves ONE max transient across residents instead
    //     of summing per model → more safe co-residency (ComfyUI's minimum_inference_memory idea, made
    //     exact for our serialized execution). Declare it as max-over-phase activation.
    //   • `FootprintConfigured.peakActivationBytesHint` (default nil via extension) — per-mode transient
    //     for same-quant multi-mode configs (BiRefNet best@2048 ≫ fast@1024 activation, both fp16).
    //   • `BudgetAware` (opt-in; `var availableBudgetBytes: UInt64?`) — the engine stamps the headroom a
    //     model is loading into (after admission/eviction) so `load()` can pick a memory-adaptive dtype.
    //   All additive + safe-defaulted: undeclared transient = 0 (reactive R-MEM-1 still covers overflow),
    //   so existing manifests behave exactly as before. `MemorySnapshot.transientReserveBytes` exposes the
    //   reserve. Enables the per-package efficiency sweep (mmap lazy load, per-stage eviction, adaptive dtype).
    // 1.15.0 (2026-07-04, additive): text embedding —
    //   • `embed` (+ EmbedRequest/Response/Contract) — batch of texts → one dense vector per text for
    //     semantic retrieval (introduced by Qwen3-Embedding-0.6B; unblocks MLXCompanion semantic memory,
    //     ENGINE-NEEDS N4). Rich shape: `texts` batch-first (order-preserving), `inputType`
    //     query/document for asymmetric retrieval (query-side texts get the model's instruction prefix,
    //     stored document-side texts don't), optional `instruction` task override, optional Matryoshka
    //     `dimensions` truncation (applied BEFORE L2-normalization; nil = native).
    //   • Vectors ride the response directly (`EmbedResponse.vectors: [[Float]]`) — the
    //     `imageQualityScore` non-Artifact precedent; no `CanonicalOutput.vector` artifact kind (no
    //     consumer needs the vector as a routed artifact — it feeds an index, not a media pipeline;
    //     canonical output maps to `.structuredText` like the other non-Artifact responses).
    //   • `EmbedResponse.dimension`/`normalized`/`modelID` — index-safety provenance: an index must
    //     never mix models or dimensions, so every batch is stamped with what produced it.
    // 1.16.0 (2026-07-05, additive): structured output on the `llm` surface (ENGINE-NEEDS N6) —
    //   • `LLMRequest.responseFormat: ResponseFormat?` — opt-in constrained decoding. A
    //     request-level knob, NOT a new capability (canonical output stays text); `nil` =
    //     freeform, all existing consumers unchanged. Introduced by three MLXCompanion call
    //     sites (parseFacts → JSON array, parseAffect → JSON object, decideSearchQuery) that
    //     regex-scraped free text and silently dropped passes when 0.8–4B models broke format.
    //   • `ResponseFormat.json(container: .any/.object/.array)` — grammar-constrained
    //     syntactically-valid JSON, exactly one top-level value then stop; the container hint
    //     is enforced from the first token. `.jsonSchema(String)` lands lane-ready: V1 packages
    //     satisfy it best-effort (`.json` syntax + container inferred from the schema root),
    //     full schema-DFA enforcement is a package-side upgrade needing no further bump.
    //   • Honest advertisement (C11): `LLMContract.descriptor(supportsStructuredOutput:)`
    //     includes a `responseFormat` ParameterSchema only when the package really constrains.
    //   • `PackageError.unsupportedRequestFeature(String)` — the legible rejection for a
    //     canonical request field a package can't honor; silent-ignore is a contract violation.
    //     Runtime home for the decoder: mlx-constrained-decoding-swift (shared by the llm
    //     packages; the contract stays MLX-free).
    // 1.17.0 (2026-07-09, additive): bundled-weights materialization vocabulary —
    //   • `BundledWeightSource` + `BundledWeightSourcing` — a configuration whose checkpoints are
    //     vendored in the binary's resource bundle declares role→bundle-URL sources; the MAT gate
    //     verifies them PRESENT on a fresh machine (the inverse of `WeightSourcing`'s
    //     required-missing network set). Closes the gap where bundled packages (first case:
    //     Real-ESRGAN's ~2 MB SRVGGNetCompact checkpoints) could honestly pass only MAT-1 —
    //     declaring a network source would either fail MAT-4 or force a pointless download.
    //   • One role namespace across both vocabularies (MAT-3); hybrid packages conform to both
    //     and get each subset checked by its own rule (MAT-4 "fresh-machine posture").
    //   • `MLXServeEngine.needsDownload` reads `false` for a bundled-only configuration whose
    //     sources all resolve — the sanctioned signal, replacing the always-present-prewarmPaths
    //     workaround (`WeightPrewarming` keeps its real job: cold-start page-in before load()).
    // 1.18.0 (2026-07-09, additive): run-phase progress plane (run-lifecycle program V2) —
    //   • `RunPhase` + `RunPhaseReport` + `RunProgress` — an ambient task-local sink mirroring
    //     `WeightDownloadProgress`, for COARSE run-time phases (encode → denoise → upsample →
    //     decode, optional 1-based step/totalSteps + stage/totalStages). No-op unbound; the
    //     engine binds it around `run()` per request (task-local ⇒ no cross-run talk). Born from
    //     the LTX M3 cancel-acceptance pass: a decode-chunk cancel was indistinguishable from a
    //     denoise-step cancel, and 16–21 s compile-heavy worst-case cancels read as hangs.
    //   • `RunPhase` is governed like `Mode`/`Specialty`: open String raw value + canonical
    //     constants (`.encode`/`.denoise`/`.upsample`/`.decode`/`.generate`/`.postprocess`);
    //     consumers tolerate unknown phases. NOT token streaming (companion N2) and NOT a new
    //     response shape. `RunPhaseReport` is a struct so later fields ride in additively.
    //   • `RunMonitor` — the observable engine-owned record (sibling of `PreparationMonitor`,
    //     same capability/package key scheme); `MLXServeEngine.runProgress` exposes it; entries
    //     clear when the run exits (success, failure, or cancellation). First reporter: LTX-2.3;
    //     Wan/Bernini, SeedVR2, IndexTTS2 follow. V3 preemption policy will read this signal
    //     when weighing mid-run eviction victims.
    // 1.19.0 (2026-07-10, additive): mesh auto-rigging —
    //   • `meshRig` (+ MeshRigRequest/Response/Contract) — a 3D triangle `Mesh` (GLB) → the SAME
    //     geometry with a skeleton + skin weights (JOINTS_0/WEIGHTS_0) injected (introduced by
    //     SkinTokens). The first surface whose INPUT and OUTPUT are both `Mesh` (`imageTo3D` only
    //     outputs one). Reuses `CanonicalOutput.mesh` (no new artifact kind).
    //   • `MeshRigContract.auto`/`.skinOnly` — generate-skeleton-and-skin vs skin-a-provided-skeleton
    //     (J-in==J-out, the companion-character VRM path). Same input artifact → a Mode tag (C4).
    //   • `MeshRigRequest.skeleton: Mesh?` — optional explicit skeleton source for `skinOnly` (the
    //     `imageInpaint` two-input precedent); nil = use the mesh's own embedded skeleton (a VRM).
    //   • `ParameterSchema.Kind.mesh` — first mesh-typed INPUT parameter. `meshRig` joins
    //     `longRunCapabilities` (grammar-constrained beam decode is a per-token-checkpoint long run).
    //   (Landed second — filled the 1.19.0 slot the stt branch reserved; stt took 1.20.0.)
    // 1.20.0 (2026-07-10, additive): speech-to-text —
    //   • `stt` (+ STTRequest/STTSegment/STTResponse/STTContract) — one complete spoken utterance
    //     (canonical `Audio`, any rate/channels) + optional BCP-47 `language` hint (nil =
    //     auto-detect) → transcript with native punctuation/capitalization, timestamped
    //     `segments`, and `detectedLanguage`. Canonical output `.text` (the transcript is the
    //     deliverable; segments/locale are response fields, per the embed/imageQualityScore
    //     non-Artifact precedent). Introduced by Nemotron 3.5 ASR streaming (cache-aware
    //     FastConformer-RNNT, 40 locales; unblocks MLXCompanion voice input).
    //   • Utterance-shaped and ONE-SHOT by design: live partial hypotheses remain the deferred
    //     token-streaming contract (companion N2) — the same boundary RunPhase drew in 1.18.0.
    //     The model's internal chunked cache-aware streaming is package-internal memory
    //     discipline (per-chunk RunPhase reports + cancellation checkpoints), not a request
    //     surface.
    //   • `SPDXLicense.openMDW1_1` ("OpenMDW-1.1", LF Open Model/Data/Weights v1.1) added to the
    //     permissive allowlist (C7) — reviewed maximally permissive (no field-of-use/revenue
    //     restriction, no output obligations; attribution + defensive-termination only).
    // 1.21.0 (2026-07-14, additive): multi-view conditioning on the `imageTo3D` surface —
    //   • `ImageTo3DRequest.additionalViews: [Image]?` — optional additional views of the SAME
    //     subject (e.g. a front/¾/side/back turnaround). A package that supports multi-view
    //     concatenates the views' image-conditioner features (resolving back/side ambiguity and
    //     reducing single-view artifacts); a package that doesn't ignores them and uses `image`.
    //     Same canonical output (`.mesh`), same Mode tiers — a request-level field, NOT a new
    //     surface. `nil`/empty = single-view, so every existing consumer is unchanged. Introduced
    //     by the TRELLIS.2 turnaround front door (klein + BiRefNet → 3 matted T-pose views).
    // 1.22.0 (2026-07-22, additive): canonical model-store layout (MS-1) —
    //   • `ModelStore` adopts the **HF cache convention**: `directory(for:)` now computes
    //     `<root>/models--<org>--<name>/` (was `<root>/<org>/<name>/`), which is where every
    //     package's hub client actually materializes weights. The `mlx-package.json` marker is
    //     written at the top of that repo dir (sibling of `refs/`), so the marker, the weights,
    //     and `MLXServeEngine.needsDownload` finally agree on one directory.
    //   • New: `ModelStore.repoFolderName(for:)`, `snapshotDirectory(for:revision:)` (resolves
    //     `refs/<rev>` → `snapshots/<commit>/`, nil when nothing is materialized — the probe seam
    //     MS-2 builds on), `markerURL(for:)` / `hasMarker(for:)`, and `legacyDirectory(for:)`.
    //   • Legacy tolerance: marker READS fall back to the pre-MS-1 `<root>/<org>/<name>/` path for
    //     one release (read-both, write-new). No data migration — markers regenerate on load().
    //     REMOVE `legacyDirectory(for:)` + its fallback at the next minor.
    //   • MS-2: `WeightSourcing.missingWeightSources(storeRoot:)` gains a DEFAULT implementation
    //     (+ `defaultMissingWeightSources(storeRoot:)` to delegate to from an override, and the
    //     `WeightSourceProbe` glob matcher). Packages stop hand-rolling the on-disk probe; a
    //     half-materialized snapshot (a declared glob matching nothing) reads as MISSING rather
    //     than silently degrading. Overriding is still supported — and still required for a
    //     configuration with an explicit local-path escape hatch, which must be honored first.
    //   • MS-4: disk governance to match memory governance — `ModelStore.remove(repo:)` (repo dir
    //     + its `.locks` entries) and `ModelStore.usage(at:)` (`Usage` = deduped bytes + marker
    //     count; an HF snapshot links into `blobs/`, so identity-dedup is what stops a 2×
    //     over-report). The residency guard is engine-side: `MLXServeEngine.deleteWeights(repo:)`
    //     → `EngineError.weightsInUse(repo:packageID:)`.
    //   • MS-3 (NOT in MLXToolKit — recorded here for the program's history): materialization
    //     preview + disk precheck ship in a NEW target `MLXHubMetadata` (Foundation + URLSession,
    //     metadata only, behind `HubMetadataProviding`) so MLXToolKit stays network-free and the
    //     "the engine downloads no weights" stance holds. `MLXServeEngine.materializationPreview`
    //     + `EngineError.insufficientDisk` + `diskPrecheckEnabled` are engine-side.
    //   • MS-5 (docs/comments only): the never-built `HubAssetSource` SHA256-verification claims
    //     are retired across both doc trees. Weight integrity is the hub client's responsibility
    //     (xet chunk hashes / ETag verification in swift-huggingface); the engine verifies
    //     presence, not content. We do not build a parallel hasher.
    // 1.23.0 (2026-07-22, additive): contract hardening (Phase 4 of the 2026-07 execution plan) —
    //   • 3.5 **Specialty vocabulary governance (C6).** `Specialty.registeredVocabulary` (+
    //     `isRegistered`) mirrors `SPDXLicense.permissiveAllowlist`: a core-owned, additive set of
    //     every term the fleet declares, so the namespace can't quietly fork ("line-art" vs
    //     "lineart"). Seeded from the fleet sweep — the tts/animation/3D terms plus `anime`
    //     (promoted from a package-side extension) and the grandfathered kebab-case 3D terms
    //     (`3d-generation`, `mesh-rigging`, `character-rigging` — their raw values already ship in
    //     manifests; new terms use camelCase). **Enforcement is warn-only** at
    //     `MLXServeEngine.register()` (logs + records `engine.unregisteredSpecialties`); hard
    //     rejection would break unknown third-party conformers with no deprecation window.
    //     (Carried as a next-major question until 2026-07-26, then CLOSED as warn-only-permanently —
    //     1.28.0's license change set the uniform rule: report declaration problems, never refuse.)
    //   • 3.2 **Per-surface quant eligibility.** `ToolDescriptor.quantFloor: Quant?` (nil = no
    //     constraint = every existing conformer) — a model can be int4-fine for analysis and
    //     int4-bad for generation, and quant gating was per-PACKAGE. Engine consumption: a surface
    //     whose floor outranks the configuration's `QuantConfigured` quant stops backing THAT
    //     capability while the package's other surfaces still do, and
    //     `admissibility(for:configuration:capability:)` reports the new
    //     `DeviceEligibility.quantBelowSurfaceFloor(capability:required:selected:)`. Comparison
    //     rides `Quant.precisionRank` / `meets(floor:)` — deliberately not `Comparable`, since
    //     fp16 and bf16 share a rank (and mxfp4 ranks with int4).
    // MS-6 (2026-07-23, engine-side behavior — no contract type change, recorded here for the
    // MS program's history): variant-aware install markers. `MLXServeEngine` now stamps one
    // `mlx-package.json` per declared `WeightSource` repo after load() (provenance.sourceRepo only
    // for configurations that declare no sources; a source's pinned revision rides its marker,
    // nil pin → "main"), and `needsDownload` probes the declared sources via the MS-2 missing-set
    // instead of the provenance marker. Closes the variant-multiplexing gap (Mage turbo/base/edit,
    // Klein base tier): the marker used to land under the STATIC family-primary repo while the
    // weights materialized under the variant's repos, so storage-panel counts credited the wrong
    // row and MaterializationBench read a false marker=NO. TestKit's bench now verifies markers
    // against the configuration's declared sources (caller-passed sourceRepo = fallback only).
    // Stale family-primary markers are harmless residue, deletable via the storage panel.
    // 1.24.0 (2026-07-23, additive): ENGINE-EXECUTED materialization — the executor moves
    //   engine-side; `load()` just loads.
    //   • `MLXServeEngine.resident()` now downloads a `WeightSourcing` configuration's missing
    //     sources into the store BEFORE constructing the package (`WeightMaterializer` in
    //     MLXServeCore: chunk-delegate streaming, 8-way ranged chunks for xet-backed files
    //     ≥ 64 MB, byte-accurate `WeightDownloadProgress` via an AsyncStream task-context
    //     bridge — lifted from the mage-flow reference executor, commits cf45682/6faa4cb).
    //     Every package gains first-run download for free; the per-package WeightMaterializer
    //     copies (MLXLTX2/MLXKlein/MLXZImage/MLXMageFlow) become deletable, and a package that
    //     still self-materializes stays correct — its own missing-check runs after the
    //     engine's pass and finds nothing left.
    //   • `SelfMaterializing` (marker protocol, this file's sibling in WeightSources.swift):
    //     the opt-out for packages whose downloads the generic executor can't do (non-HF
    //     hosts, wrappers whose runtime fetches internally). Bundled-only packages need
    //     nothing — their missing-set is empty.
    //   • MS-2 default probe extension: `defaultMissingWeightSources` accepts the
    //     engine-executed FLAT layout (files directly under `ModelStore.directory(for:)` — the
    //     fleet convention the per-package executors established) alongside the hub-client
    //     snapshot layout; `WeightSourceProbe.flatDirectory(_:satisfies:)` excludes hub-cache
    //     bookkeeping (`snapshots/`, `refs/`, `blobs/`) and the install marker so a
    //     half-materialized hub layout can't read as a satisfied flat one.
    //   • Engine seam: `MLXServeEngine.init(materializer:)` injects a `WeightMaterializing`
    //     executor (tests run the pre-load hook offline; default = live `WeightMaterializer`
    //     sharing the engine's `hubMetadata` listing — enumeration stays one public tree GET,
    //     still no hub-client dependency in the engine).
    // 1.25.0 (2026-07-24, additive): STREAMING TTS OUTPUT (ENGINE-NEEDS N2) — the token-
    //   streaming question RunPhase deliberately deferred (1.18.0), answered for audio first.
    //   • `TTSStreamChunk` (TTS.swift): mono normalized PCM `samples` + `sampleRate` + strictly
    //     monotonic `index` + exactly-once-last `isFinal`. NOT an `Audio` artifact — a per-chunk
    //     .wav container has no standalone semantics; the canonical artifact contract is
    //     untouched (the aggregated response is still always `.wav`). No timing field — timing
    //     rides `RunProgress`, the observability plane.
    //   • `StreamEmitting` (Streaming.swift, opt-in, `as?`-detected like `SelfMaterializing`):
    //     `runStream(_:emit:)` on `@InferenceActor` — the package calls a plain @Sendable
    //     closure SYNCHRONOUSLY from its run loop (so the `RunProgress.$sink` task-local
    //     binding and cancellation checkpoints hold — the WeightMaterializer task-context
    //     lesson, made structural) and still returns the aggregated canonical response, so the
    //     engine's run-handle machinery is reused unchanged. First realization: GepardPackage
    //     (causal NanoCodec decode every K frames, exact by causality).
    //   • `ToolDescriptor.streaming: StreamGranularity?` (nil = batch-only = every existing
    //     conformer; v1 vocabulary: `.audioChunk`). `TTSContract.descriptor` passes it through.
    //     Inert on the MCP wire in V1 (no streaming transport — mcp-wire-fidelity-spike.md).
    //   • Engine seam (MLXServeCore, recorded here for the program's history):
    //     `MLXServeEngine.stream(_:package:bufferingPolicy:)` → `TTSStreamHandle` (chunk stream
    //     + aggregated-response task). Streams are NON-requeueable: once chunks are delivered a
    //     from-scratch requeue would replay audio, so a governor preemption surfaces as the new
    //     `EngineError.streamPreempted` — a caller-distinguishable failure, never a
    //     `CancellationError` the caller didn't cause (the V3 invariant, preserved). An
    //     abandoned chunk stream cancels the run (no orphan GPU work); completion-only callers
    //     use `run()`. Buffering default `.unbounded` — dropping audio is corruption
    //     (~176 KB/s worst case, bounded by utterance length).
    //   • STR gate (MLXServeConformance/StreamingConformance.swift): offline STR-1..3
    //     (advertisement⇔conformance coherence, pre-cancelled runStream, posture declaration)
    //     + live STR-4..7 in the package CLI lane (sequence integrity, aggregation parity,
    //     task-context emission, mid-stream cancel). Latency is a TestKit bench
    //     (`StreamingBench`, the `[STR]` line), not a gate.
    // 1.26.0 (2026-07-24, additive): MEASURED LLM USAGE (ENGINE-NEEDS) — `LLMResponse` carried
    //   no token counts and, unlike `LLMRequest`, no `metaData` channel either, so a package had
    //   literally nowhere to put them. Every throughput consumer therefore FAKED it: the Liquid
    //   LFM 2.5 Demo's metrics harness computed `chars / 4 / runSeconds` and printed a caveat
    //   saying so. Meanwhile the real numbers were already arriving and being discarded —
    //   mlx-swift-lm's `GenerateCompletionInfo` rides the `Generation` stream as `.info`, and
    //   every package's `switch` swallowed it under `default: break`.
    //   • `LLMUsage` (LLM.swift): promptTokens / generationTokens / promptSeconds /
    //     generateSeconds, + derived `generationTokensPerSecond` / `promptTokensPerSecond`
    //     (Optional, nil rather than 0 when the phase was too short to time — a 0 would read as
    //     "measured slow"). Seconds are `Double`, not `TimeInterval`, so LLM.swift stays
    //     Foundation-free.
    //   • `LLMResponse.usage: LLMUsage?` — defaulted `nil` in the initializer, so all 31 existing
    //     construction sites (6 in packages, 25 engine test mocks) compile untouched. `nil` means
    //     "package doesn't report usage" and is NOT zero; consumers must not substitute an
    //     estimate for it — that substitution is the gap being closed.
    //   • MEASURED-NEVER-ESTIMATED is the contract: a package populates `usage` only from counts
    //     its runtime actually reported (the `.info` event, or its own token loop on a
    //     constrained-decoding path). Deriving them from the text is a contract violation.
    //   • Cross-package caveat, documented ON the field: `promptTokens` is not comparable
    //     between packages that differ in KV-cache reuse — a package holding a `ChatSession`
    //     across turns (qwen v0.3.0 prompt caching) prefills only the new suffix, while one
    //     building a fresh session per turn (lfm) re-counts the conversation. `generationTokens`
    //     / `generateSeconds` — decode throughput — is the comparable axis, and is the number a
    //     model bake-off should quote.
    //   • Ride-along fidelity fix: `GenerateCompletionInfo.stopReason` (`GenerateStopReason`,
    //     .stop/.length/.cancelled) maps 1:1 onto `FinishReason`, so capturing `.info` also
    //     retires the hardcoded `finishReason: .stop` on the freeform paths — a `maxTokens`
    //     truncation previously reported as a natural stop. Same code site, no new surface.
    //   • First adopter: mlx-lfm-llm-swift (both paths — `.info` capture on the freeform
    //     `streamDetails` drive; self-counted on the structured `TokenIterator` drive).
    //     qwen/gemma adopt incrementally: their freeform paths sit on `ChatSession.respond`
    //     (string plane), which does NOT surface `.info` — adoption there is a `streamDetails`
    //     migration, scoped separately.
    // 1.27.0 (2026-07-25, additive): INFERENCE MODE — the C14 conformance item + its INF gate.
    //   No contract TYPE changes: C14 is a checklist item and a test-facing seam, so every
    //   existing manifest is unchanged and no package is retroactively non-conformant. Recorded
    //   here because the conformance surface is what the version tracks.
    //   • Motivating defect (mlx-birefnet-swift, 2026-07-25): `MLXNN.Module.training` defaults to
    //     **true**, and in that state `BatchNorm.callAsFunction` normalizes by the CURRENT batch's
    //     statistics and OVERWRITES the checkpoint's `running_mean`/`running_var` every forward
    //     (mlx-swift `Source/MLXNN/Normalization.swift`). The trained statistics were never read
    //     and repeated calls on one instance drifted. Invisible to eyeball validation — the matte
    //     still looked like a matte while the PROD fast tier over-segmented by 68 % (foreground
    //     fraction 0.42 vs the PyTorch oracle's 0.25) and e2e logits cosine was 0.264. One
    //     `model.train(false)` at the pipeline construction choke point → 0.99999.
    //   • `Dropout` is the SAME hazard class and is NOT identity-safe: it short-circuits only at
    //     `p == 0` or `!training` (`Source/MLXNN/Dropout.swift`), so a port carrying its upstream
    //     `p` randomly zeroes activations at inference. Fleet sweep (2026-07-25) found exactly one
    //     live instantiation — kokoro-mlx-swift's Albert (`p` = hidden_dropout_prob, default 0.1)
    //     — whose `train(false)` is therefore load-bearing, not hygiene. Norms with no running
    //     statistics (LayerNorm/RMSNorm/GroupNorm) never read `training` and are unaffected.
    //   • INF gate (`MLXServeConformance/InferenceModeConformance.swift`): INF-1 every module in
    //     the LOADED graph reports `training == false` (an empty graph fails rather than passing
    //     vacuously — the "ran it before load()" trap); INF-2 a package with no module graph (a
    //     functional port reading running statistics straight from the weight dict, or a non-MLX
    //     package) declares `.notApplicable(reason:)`, an exemption that FAILS if the walk
    //     observed modules anyway. Presence of inference mode on the real graph is the criterion —
    //     never output plausibility (weights can make batch stats ≈ running stats by luck), and
    //     never the presence of `.train(false)` in source (it may sit on an untaken path).
    //   • `InferenceModeInspectable` (test-facing seam) — the package exposes its loaded graph's
    //     flags; only it knows where its models live. The shared `Module` walk ships in the NEW
    //     `MLXServeConformanceNN` product, split out so `MLXServeConformance` stays MLX-free
    //     (`mlx-audio-polish-swift`, the non-MLX capability seam, consumes the suite).
    //   • INF-3 idempotence is a TestKit bench (`InferenceModeBench`, the `[INF]` line), not a
    //     gate: two `run()` calls on ONE loaded instance must produce identical output. It catches
    //     the failure CLASS rather than the known mechanism — statistic drift, live Dropout, and
    //     anything training-mode-sensitive not yet met — which is what would have caught BiRefNet
    //     without anyone knowing BatchNorm was the mechanism.
    // 1.28.0 (2026-07-26, additive API / CHANGED DEFAULT): C7/C8 BECOME DECLARATION REQUIREMENTS,
    //   not load-time blockers. The two-layer license declaration is unchanged and still mandatory;
    //   what changes is what the ENGINE does when a declared license falls outside the policy.
    //   • Rationale: the gate existed to stop early, careless mistakes while the fleet was small and
    //     it was still being learned which model licenses are shippable. That job is done — 41
    //     published packages, and every entry on `permissiveAllowlist` carries a written, reviewed
    //     rationale. The blocker now costs more than it buys: it converts a DOCUMENTATION problem
    //     (an unreviewed license) into a RUNTIME failure, inside the one package every other package
    //     depends on. License diligence is not relaxed — its enforcement point moves from load time
    //     to review time, where the judgment actually happens.
    //   • New `LicenseEnforcement` { .advisory, .blocking }, and `MLXServeEngine.init` takes
    //     `licenseEnforcement: = .advisory`. NO case was added to `LicensePolicy` — separating "what
    //     counts as permissive" (policy) from "does it block" (enforcement) keeps every existing
    //     exhaustive switch source-compatible. `.permissiveOnly` remains the default POLICY, so the
    //     classifier is unchanged; only the consequence flipped.
    //   • New `LicenseAdvisory` (repo, layer, license, policy, `summary`) + `LicenseGateResult
    //     .advisory(repo:policy:)`, surfaced on `MLXServeEngine.licenseAdvisories` (deduped).
    //     Deliberately user-facing, not just diagnostic: "these weights are non-commercial" is more
    //     useful shown in a model list than thrown at load. Mirrors the C6 specialty-vocabulary
    //     precedent (warn + record at `register()`, contract 1.23.0).
    //   • BEHAVIOR CHANGE to be aware of when pinning: a package whose weight or port-code license
    //     is outside `.permissiveOnly` now REGISTERS on a default engine where it previously threw
    //     `EngineError.licenseRejected`. Hosts that must not load such weights (commercial
    //     distribution, or a CI job asserting the fleet stays clean) pass
    //     `licenseEnforcement: .blocking` and get the pre-1.28.0 behavior exactly, layer-naming
    //     included. `evalAcknowledgedAllowlist` / `.permissiveOrAcknowledged` are untouched and
    //     still meaningful — they now describe classification rather than admission.
    // 1.29.0 (2026-07-27, additive): EXPOSURE / LIGHTING CORRECTION — new `Capability
    //   .imageRelight` (`CanonicalOutput.image`) with `ImageRelightRequest` /
    //   `ImageRelightResponse` / `ImageRelightContract`. Introduced by HVI-CIDNet (CVPR 2025).
    //   • Deliberately NOT a second package on `imageRestore`, and the reason is behavioural, not
    //     taxonomic. Low-light models drive their output toward a target mean luma REGARDLESS of
    //     input, so on an already-correctly-exposed image they degrade it — measured across
    //     HVI-CIDNet's three published checkpoints at 23.37 / 20.99 / 16.10 dB against the correct
    //     exposure. A planner told to "restore" an image must not silently re-expose it.
    //   • The request carries `strength` (0…1); restoration has no such notion. The response
    //     carries `appliedStrength` and `bypassed` as TYPED fields rather than `metaData`, because
    //     "I declined to enhance this" is something a caller acts on — a before/after UI has
    //     nothing to show, and a pipeline may skip a downstream stage.
    //   • Purely additive: one enum case, one contract file. Existing exhaustive switches over
    //     `Capability` in package code are `@unknown default`-guarded (C12), and no existing
    //     request/response type changed.
    // 1.30.0 (2026-07-27, additive): OPTIONAL STRENGTH ON `imageRestore` — introduced by DRUNet.
    //   • `ImageRestoreRequest.strength: Float?` (0…1, nil = the package's default) and
    //     `ImageRestoreResponse.appliedStrength: Float?`. Both defaulted, so the three existing
    //     backers (NAFNet, FFTformer, Restormer) stay source-compatible and simply ignore it.
    //   • Why the capability grew a parameter rather than DRUNet getting its own: most restoration
    //     models bake the level into the checkpoint — you pick a model, not a level — but some take
    //     it as a genuine INPUT. DRUNet consumes a noise-level plane as a 4th channel, so one set of
    //     weights spans a continuous range. The request/response shape is otherwise identical to
    //     `imageRestore`, which made a separate capability weaker justification than `imageRelight`
    //     had; the alternative was untyped `metaData`, where no planner would find it.
    //   • `appliedStrength == nil` is the honest signal that a backer has NO dial, as distinct from
    //     a dial that did nothing. A UI greys the control; a planner routes elsewhere.
    //   • `ImageRestoreContract.descriptor(supportsStrength:)` gates whether the parameter appears
    //     on a given package's surface, so a planner is never offered a knob that is ignored.
    // 1.31.0 (2026-08-01, additive): `defectDetect` — introduced by the BOPBTL scratch detector.
    //   • New capability + `DefectDetectRequest`/`Response`/`Contract`. Image → damage `Matte`
    //     (binary thresholded, inpaint-ready, or softAlpha raw probability), `appliedThreshold`
    //     reporting what made a binary mask.
    //   • Why a new capability rather than riding `matting`/`promptSegment`: the question differs
    //     ("what should not be here" vs "what is the foreground" / "segment what I indicated"),
    //     and the canonical consumer differs (`imageInpaint`). A planner must be able to route
    //     damage repair without pattern-matching on package names.
    // 1.32.0 (2026-08-05, additive): `multiVectorEmbed` — introduced by LFM2.5-ColBERT-350M.
    //   • New capability + `MultiVectorEmbedRequest`/`Response`/`Contract`. Texts → one
    //     PER-TOKEN vector matrix per text (ColBERT late interaction), scored by MaxSim —
    //     the scoring helper ships ON the contract (`MultiVectorEmbedContract.maxSim`) so
    //     every consumer scores identically and offline tests can pin it without a model.
    //   • Why a new capability rather than riding `embed`: the OUTPUT SHAPE differs (a matrix
    //     per text cannot ride `EmbedResponse.vectors` without breaking its one-vector-per-text
    //     order contract), the comparison function differs (MaxSim, not cosine), and the sides
    //     differ structurally (query expansion vs document token filtering) rather than by
    //     prefix. Pooling a ColBERT head into one dense vector emits a wrong-space vector —
    //     the exact failure LFMEmbeddingPackage.WrongModelError guards against — so a planner
    //     must be able to route late-interaction encode without pattern-matching package names.
    //   • Purely additive: one enum case, one contract file. Existing exhaustive switches over
    //     `Capability` in package code are `@unknown default`-guarded (C12), and no existing
    //     request/response type changed.
    // 1.33.0 (2026-08-16, additive): CANONICAL LLM SEED — `LLMParameters.seed: UInt64?`.
    //   • The gap (audited by LTX, bridge AB-R-0079 / ask AB-A-0009): `.llm` was the only
    //     capability with a canonical SAMPLING block (`LLMParameters`) that had no seed in it.
    //     Six siblings carry `public let seed: UInt64?` — TextToVideo, TextToImage, ImageEdit,
    //     VideoEdit, SoundEffect, CharacterAnimation — so within the set of capabilities that
    //     already expose their generation envelope, `.llm` was the omission, not the pattern.
    //   • SCOPE — this does NOT make every generative capability pinnable, and no consumer should
    //     read it that way. Still seedless after 1.33.0: `imageTo3D` (its own doc: "an opt-in
    //     generative transform", geometry "invented"), `imageInpaint` (fill "invented"),
    //     `imageColorize` (color "invented"), `tts`, `talkingHead`. Each samples, none has a
    //     canonical pin, and a pipeline that routes through one is irreproducible even with
    //     every `.llm` and artifact seed fixed. Promoting those is separate, unlanded work —
    //     a reproducibility claim spanning them is not supported by this contract today.
    //   • Why it binds beyond "nice to have": prompt ENHANCEMENT is an `.llm` call that rewrites
    //     the prompt a generation then consumes. With an unpinnable enhancer, fixing the
    //     generation seed does NOT make a run reproducible — the video changes because its prompt
    //     changed. MEASURED (AB-A-0009 reply, 2026-08-16): the same enhancement prompt run twice
    //     with no seed produced two different strings, diverging at char 12 (636 vs 642 chars).
    //     No consumer could honour "same seed ⇒ same output" while enhancement was in the path.
    //   • Canonical rather than another `metaData` dialect. The escape hatch already worked —
    //     mlx-lfm-llm-swift reads `metaData["seed"]` (C5 sampling extras, alongside
    //     topK/minP/repetitionPenalty) — but a dialect means a consumer must know WHICH package
    //     answered in order to pin it, and it did not rescue callers that build the request
    //     through a shared kit (`PromptEnhanceKit` sends no `metaData` at all). Recognised-need +
    //     every-package-would-want-it is exactly the metaData→schema promotion rule.
    //   • Additive and inert by default: `seed` is the LAST init parameter and defaults to `nil`
    //     ("seed from system entropy" — today's behaviour), so every existing construction site
    //     compiles untouched and no existing caller's output changes. Optional property ⇒ the
    //     synthesized `Codable` decodes pre-1.33.0 JSON that has no `seed` key. Inert at
    //     `temperature == 0`, where decoding is already greedy.
    //   • Package obligation: a package that SAMPLES must honour it (mlx-swift-lm consumers:
    //     `GenerateParameters.seed`, available since 3.31.x — a one-line forward, no dependency
    //     work). One that decodes greedily may ignore it, since its output does not vary.
    //   • Gate shape — BOTH halves, or the gate is worthless: same (prompt, seed) across two
    //     separate model loads ⇒ byte-identical, AND a different seed ⇒ a different string. A
    //     reproducibility-only check passes green on a package that ignores the seed entirely,
    //     and on anyone quietly setting temperature to 0. A third case (seed `nil` drifts) is
    //     worth REPORTING but must not gate: a sampler is permitted to coincide, and failing a
    //     build on an unlucky-but-legal repeat makes the gate flaky. Reference implementation:
    //     `RunLTX2 --enhancer-seed-gate` (AB-R-0075); per-package: `RunGemmaLLM --seed-gate`.
    //   • First adopters: mlx-gemma-llm-swift + mlx-qwen-llm-swift (forward to
    //     `GenerateParameters.seed`); mlx-lfm-llm-swift reads the canonical field and KEEPS
    //     `metaData["seed"]` working as an override for its existing callers.
    // 1.34.0 (2026-08-21, additive): WEIGHTS-VOLUME FLOOR — `QuantFootprint.
    //   minSustainedReadBytesPerSecond: UInt64?` (the reserved §5.6 bandwidth field) +
    //   `PackageError.weightsVolumeBelowFloor` + `VolumeCharacterization`. The engine measures the
    //   weights volume at prepare() (F_NOCACHE sequential read of a real weight file, plus
    //   protocol/removability/free space) and refuses a below-floor volume for variants that
    //   declare one — the I9 crash class (bf16-on-USB 0/7, GPU-watchdog aborts inside live
    //   command buffers; prewarm does not save it) detected BEFORE the first command buffer
    //   instead of crashing inside it. Floors are enforced only when the config also adopts
    //   `WeightPrewarming` (the probe needs real file paths); non-declaring packages and
    //   pre-1.34 manifests are byte-identical in behavior. Override:
    //   `MLXServeEngine.setStorageFloorPolicy(.warnOnly)`. AB-T-0070.
    // 1.35.0 (2026-08-21, additive): STORAGE ADVISORIES — closes AB-A-0013's three gaps in the
    //   1.34.0 floor. (1) `StorageAdvisory` recorded per package at prepare (LicenseAdvisory
    //   precedent) + `engine.storageAdvisories(package:)` — `.warnOnly` was print-only, i.e. the
    //   posture an operator chooses for UX produced nothing an app could show; the crash-floor
    //   advisory is now recorded under BOTH policies (before the throw under .enforce), and the
    //   unverifiable case is recorded too. (2) `setStorageFloorPolicy(_:package:)` — per-package
    //   override over the engine-global default, so a host can warn on slowness for one package
    //   while refusing a certain crash for another. (3) the PERFORMANCE declaration:
    //   `QuantFootprint.expectedWeightReadBytesPerRun` + lane-resolved
    //   `FootprintConfigured.expectedWeightReadBytesPerRunHint` (defaulted; conformers
    //   unaffected) — streamed variants re-read their sweep every step (LTX compact24 ~147 GiB
    //   per clip: 33 s of I/O at 4.4 GiB/s, 334 s at USB speed, correct output throughout), so
    //   the engine projects I/O time from its own measured B/s and records a `projectedIO`
    //   advisory instead of every app hardcoding per-tier sweep arithmetic. No thresholds, no
    //   refusals on the performance path — slowness is not a crash.
    // 1.36.0 (2026-08-22, additive): MACHINE-WIDE FIT + PRESSURE — closes AB-A-0014. Admission
    //   could answer "does this fit my budget?" but never "does this fit this machine, right
    //   now?": physFootprint() is THIS-PROCESS, R-MEM-1 is deliberately self-scoped, and Metal's
    //   number reserves nothing. (1) `HostMemory.machineMemory()` (host_statistics64 /
    //   HOST_VM_INFO64) → `MachineMemory` with the "available = free + inactive" judgment defined
    //   in ONE place. (2) `engine.machineFitAdvisory(_:package:)` — the launch gate's number,
    //   fresh per call: ADDITIONAL projected bytes (residency + resolved split − current
    //   footprint) vs machine availability; at launch the process is near zero and the peak
    //   arrives tens of minutes in, so comparing current usage would pass trivially. Advisory by
    //   definition (AB-D-0038): the host decides warning vs closed door. Honest only if the
    //   declared split is (a measured peak above declaration is a declaration bug). (3)
    //   `engine.memoryPressureEvents()` — kernel DispatchSource pressure events with a machine
    //   reading attached; the mid-run overlay signal a host cannot build from its own
    //   phys_footprint. The long-exclusive-job envelope hint (ask 4) is deliberately DEFERRED:
    //   no engine behavior would change on it yet, and speculative surface is how contracts rot.
    // 1.37.0 (2026-08-22, additive): RESILIENT, AUTHENTICATED MATERIALIZATION — closes AB-A-0016.
    //   The engine could download a 60 GB pack but not survive a blip in one, and a sandboxed app
    //   could not authenticate at all. (1) CHUNK-GRANULAR RESUME: `WeightMaterializer` records each
    //   completed ≥64 MB ranged chunk in a `<file>.partial.ranges` sidecar (fsync'd AFTER the data
    //   it describes) and keeps the partial on failure, so an interruption costs one chunk instead
    //   of the file — the field receipt was a dropped connection 21 minutes into a ~60 GB pull
    //   discarding ~28 GB of a ~35 GB file, twice in one afternoon. The delete-on-error it replaces
    //   was NOT paranoia: a preallocated partial is byte-identical to a complete file full of
    //   zero-holes, so the size guard would have waved a corrupt weight file through. The ledger is
    //   what makes keeping it safe, and `isComplete` — not file size — is now the completeness
    //   guard on that path. (2) BOUNDED RETRY: transient `URLError`s (-1005/-1001/-1009 and kin)
    //   plus 408/429/5xx retry inside the executor on `WeightMaterializer.RetryPolicy` (default:
    //   4 attempts, 15/45/120 s), with the failed attempt's bytes rolled back out of the progress
    //   total so a retry cannot report >100%. Cancellation and 401/403/404 are never retried.
    //   (3) ONE TOKEN CHAIN, KEYCHAIN-BACKED: `HFTokenStore` (MLXHubMetadata) resolves `HF_TOKEN` /
    //   `HUGGING_FACE_HUB_TOKEN`, then the Keychain, then the CLI token file — resolved PER REQUEST
    //   through a `@Sendable () -> String?` provider that both hub call sites now share.
    //   `HubMetadataClient` previously captured `HF_TOKEN` once at init, so a listing could
    //   authenticate while the download behind it did not, and in an App Sandbox both non-Keychain
    //   sources are dead (no inherited environment; the container's home is not where
    //   `huggingface-cli` wrote). `MLXServeEngine(hfTokenProvider:materializationRetryPolicy:)`
    //   injects both; `MLXEngineUI` gains a Hugging Face settings panel with hub-verified tokens
    //   (`HubMetadataClient.whoami()`). A Keychain that cannot be read is never an error — it falls
    //   through to the next source, because a credential lookup must not break an anonymous
    //   download that would have worked. Additive with one caveat: `MaterializeError` gains
    //   `.truncated`, so an exhaustive `switch` over it in consumer code needs a new case.
    // 1.38.0 (2026-09-08, additive): THE AUDIO CONTROLS PASS — closes AB-A-0061 / AB-A-0063 /
    //   AB-A-0064 (+ AB-A-0049 parts 1-2) and AB-A-0029, in one coherent pass because all four
    //   were the same shape of gap: a shipped app needs a field the contract does not have, and
    //   reaches it through `metaData` or a hardcoded per-engine table instead.
    //   • `SurfaceControls` + `ToolDescriptor.controls` (nil = every pre-1.38 conformer) — ONE
    //     optional field carrying a per-capability block of ROUTING-TIME declarations, read
    //     through the `ttsControls` / `sttControls` accessors. An enum rather than a member per
    //     capability, which is where the ask started: `quantFloor` and `streaming` are
    //     capability-NEUTRAL, so `ttsControls:` would have been the first capability-specific
    //     member on a shared type, and with 34 capabilities that shape rots. The governing rule
    //     is written on the enum: a capability earns a case only when a consumer must choose a
    //     package BEFORE running it. Anything learnable from the response is not a declaration.
    //   • `TTSControls` (emotionModes + supportsTargetDuration) — E12's control plane, promoted
    //     on the trigger E12 set for itself. IndexTTS2 shipped the first realization via metaData
    //     2026-07-09; ML[X] Audio Studio's Dub section became the second 2026-09-01. The cost of
    //     not having it was concrete: `VoiceLane.TTSControls` hardcodes
    //     `TTSEngine.supportsNativeDuration`, a routing table that duplicates what the packages
    //     already know and goes staler with each new one. Subsumes E6's speaker/emotion catalog.
    //   • `TTSRequest.emotion: TTSEmotion?` + `.targetDuration: TimeInterval?` — the
    //     `referenceTranscript` promotion rule applied again (its own doc comment records it:
    //     "promoted from metaData when the second package needed it", 1.1.0). `TTSEmotion` is
    //     shaped like `VoiceSelector.Selection`, its sibling in the same file — several genuinely
    //     different mechanisms through one canonical field, one of them an `Audio` artifact —
    //     with `.categorical(String)` OPEN, because the emotion vocabulary is the audio packages'
    //     to agree on (E12's 9→8 map) and freezing one model family's taxonomy into the contract
    //     is what `Mode`/`Specialty`/`RunPhase` governance exists to prevent.
    //   • `STTSegment.speaker: String?` — speaker-attributed ASR (VibeVoice-ASR{,-Streaming},
    //     Sortformer pairings) had nowhere to put "who said this", so a package that knew either
    //     discarded it or smuggled it into `text` as prose. A `String?`, not an `Int?`: models
    //     that emit named speakers stay representable and enrolled-speaker naming needs no second
    //     migration. Opaque + session-scoped — "Speaker 0" in two responses is not one person.
    //   • `STTRequest.context: [String]?` — hotword / recognition biasing, near-universal in the
    //     current ASR generation (VibeVoice `context_info`; the Python mlx-audio STT family's
    //     shared `merge_hotwords`) and the highest-leverage knob for the domain vocabulary our own
    //     apps transcribe. A list, not prose: it is the shape callers hold, and each package
    //     formats it for its own prompt convention.
    //   • `STTControls` (attributesSpeakers + supportsContextBiasing) — NOT asked for, added
    //     because shipping `speaker` alone reproduces AB-A-0064's exact defect inside the same
    //     pass: `speaker == nil` reads identically for "one person spoke" and "this model cannot
    //     diarize", so an app would hardcode which STT package diarizes, the routing table E12
    //     was promoted to delete. Neither member is answerable from a response.
    //   • DECLARATION DRIVES ADVERTISEMENT. `TTSContract.descriptor(controls:)` and
    //     `STTContract.descriptor(controls:)` DERIVE the `emotion`/`targetDuration`/`context`
    //     ParameterSchema entries from the declaration (the `ImageRestoreContract
    //     .descriptor(supportsStrength:)` precedent, 1.30.0), so a planner is never offered a knob
    //     that is ignored and the advertised schema cannot drift from `controls`.
    //   • ENGINE-ENFORCED, NOT PACKAGE-ENFORCED. `MLXServeEngine.run`/`stream` refuse a control
    //     the resolved surface does not declare with `PackageError.unsupportedRequestFeature`,
    //     before admission. Silent-ignore of a canonical field is a contract violation (1.16.0),
    //     but enforcing that package-side would make every shipped TTS/STT conformer retroactively
    //     non-conformant — which 1.27.0 and 1.28.0 both refused to do. The coordinator already
    //     holds manifest and request, so it enforces declaration-vs-use for free and a package
    //     that has not adopted the plane never sees the field. `metaData` stays the compat path
    //     for everything shipping today, unchanged.
    //   • `RunPhase.screen` (AB-A-0029) — a mandatory upstream gating classifier that can REFUSE
    //     the run, minted by mage-flow-swift v0.5.0 and promoted to a canonical constant here.
    //     Not `encode`: it conditions nothing, it throws where encode does not, it carries its own
    //     weights (an 8.3 GB VLM on the evicted-conditioner tier), and it is skipped when a caller
    //     bypasses the filter. Not cosmetic either — AB-R-0150 measured 4.1 s of a 6.6 s edit run
    //     (62%), so consumers rendering only canonical phases showed a stall for most of a Turbo
    //     generation. Zero package change: `RunPhase` is an open String and the raw value is
    //     unchanged.
    //   • NOT landed, deliberately: the live-STT plane (AB-A-0062 / companion N2). Designed in
    //     full — `LiveTranscribing` + `STTSession` + `STTStreamChunk` with a `committedThrough`
    //     watermark instead of a partial/final Bool, + the LIV-1..6 gate — and specified in
    //     `capability-contract.md`, but held until a SECOND implementation exists to test it
    //     against. `StreamEmitting.runStream` cannot model it: it holds `@InferenceActor` for the
    //     length of a run, so a live microphone session would hold the fleet's serialized
    //     inference for as long as someone keeps talking. See AB-D-0069.
    //   All additive and inert by default: every new field is optional with a defaulted `nil`,
    //   every new descriptor parameter is defaulted, and the synthesized `Codable`s decode
    //   pre-1.38.0 JSON. No existing construction site changes.
    // 1.39.0 (2026-09-08, additive): THE LIVE-STT PLANE — companion N2, closing AB-A-0062.
    //   Designed in full in 1.38.0 and deliberately held (AB-D-0069) until a second
    //   implementation existed to test it against. That trigger is met: mlx-audio's
    //   VibeVoice-ASR-Streaming-7B port is at V4-V7 with the Python-MLX streaming loop
    //   token-exact and weights published (AB-R-0218 / AB-R-0219), and its V6 is a live session
    //   built to this shape. The design landed as specified except where implementing it proved
    //   the design wrong; those three places are called out below.
    //   • `LiveTranscribing` — a SECOND opt-in protocol, `as?`-detected like `StreamEmitting`:
    //     `startLiveTranscription(_ request: STTSessionRequest) async throws -> any STTSession`.
    //     Not a flag on `StreamEmitting`, because `runStream` is `@InferenceActor` and takes a
    //     COMPLETE request: a session that waits on a microphone inside it holds the fleet's
    //     serialized inference for as long as someone keeps talking. Streaming TTS streams
    //     output from a fixed input; live STT streams output from an input that does not exist
    //     yet at call time. That asymmetry is structural, not a flag.
    //   • `STTSession` — `updates` + `finish()` + `cancel()`, plus a `nonisolated`
    //     `push(_:sampleRate:) -> PushOutcome`. Push, not an `AsyncSequence` input: every real
    //     source is a callback (AVAudioEngine tap, CoreAudio IOProc), so an AsyncSequence input
    //     only relocates the adapter into the caller, and `nonisolated` + copy-only makes the
    //     never-run-MLX-on-an-audio-thread rule enforceable (LIV-3) rather than aspirational.
    //     Back-pressure is EXPLICIT — the session declares `maxBufferedSeconds` and `push`
    //     answers `.overrun` past it, where the shipped Nemotron session's unbounded input
    //     continuation hid a caller outrunning the model as unbounded memory growth.
    //   • `PushOutcome` has THREE cases, not the designed two. `.ended` exists because an
    //     AVAudioEngine tap delivers buffers after `finish()` returns — the `pendingStop` race
    //     ML[X] Audio Studio already paid for once — and answering `.accepted` to audio that was
    //     dropped is a lie the caller cannot detect.
    //   • `STTStreamChunk` — partial-vs-final is a WATERMARK, not a Bool. `committedThrough` is
    //     the audio time before which text will not be revised; `isFinal` marks the end of the
    //     SESSION, not the settledness of the text. `processedSeconds` is the only honest
    //     progress axis when the input has no known length. Nil-ness of the watermark is
    //     constant for a session (LIV-4), so a caption UI decides once how to render.
    //   • `STTStreamDiscipline` (`.cumulative` / `.incremental`) DECLARED on
    //     `STTControls.liveDiscipline` — non-nil ⇔ `LiveTranscribing` conformance (LIV-1).
    //     Assembly cannot be inferred per chunk: guess wrong and you duplicate the transcript or
    //     drop half of it. It lands inside `STTControls` rather than as a `StreamGranularity`
    //     case (whose documented invariant is "non-nil requires StreamEmitting" — what STR-1
    //     asserts) and rather than as a bare `ToolDescriptor` member (1.38.0's rule: a shared
    //     descriptor does not grow capability-specific members). `.incremental` chunk text
    //     concatenates VERBATIM — the package carries any separator, because whether two chunks
    //     want a space between them is a fact only the package knows.
    //   • DISCIPLINE AND WATERMARK ARE ORTHOGONAL, which the design's own prose got wrong. It
    //     described Nemotron as "cumulative REVISABLE" with "only the last ~1.12 s provisional".
    //     `decodePromptedChunk` only ever appends to `state.hypothesis` — greedy RNN-T over a
    //     cache-aware encoder never retracts a token, and the right-context frames are consumed
    //     inside the chunk before any of its tokens are emitted. The shipped Nemotron adapter is
    //     `.cumulative` with `committedThrough == processedSeconds`: cumulative is a DELIVERY
    //     rule ("replace what you hold"), not a claim that anything may change.
    //   • `STTSessionRequest` is a `CapabilityRequest` (`.stt`) so the 1.38.0 declared-control
    //     pre-flight refuses an undeclared `context` on the live path through the SAME code as
    //     `run(STTRequest)` — one enforcement site cannot drift. `run(_:)` refuses the type with
    //     a message naming `transcribeLive`, so the conformance costs no footgun.
    //   • `MLXServeEngine.transcribeLive(_:package:) -> STTLiveHandle` — `async throws`, unlike
    //     `stream()`: there is nothing a caller can do with a session that does not exist yet.
    //     Residency is held for the session and counts for admission, but the session does NOT
    //     occupy `@InferenceActor` between buffers. A package with an open session is never an
    //     idle LRU victim; the governor may still take one, but only AFTER idle residents and
    //     in-flight batch runs, because a preempted run requeues and loses nothing while a
    //     preempted session loses audio nobody can replay. It surfaces as
    //     `EngineError.livePreempted`, never a `CancellationError` the caller did not cause.
    //     `LiveSessionPolicy.idleTimeout` (default 300 s of no `push`) stops a dropped handle
    //     pinning residency → `EngineError.liveSessionIdle`. Sessions are tracked separately
    //     from `activeRuns` on purpose: an `ActiveRun` is a task the engine can AWAIT, and a
    //     session's task ends when the speaker does.
    //   • LIV-1..6 (`MLXServeConformance.LiveTranscriptionConformance`) — advertisement ⇔
    //     conformance and session ⇔ declaration (LIV-1), declared discipline vs observed
    //     assembly (LIV-2), `push` non-blocking with `@InferenceActor` held (LIV-3, the STR-6
    //     analogue and the one that prevents the known failure), sequence integrity incl.
    //     monotonic `committedThrough ≤ processedSeconds` (LIV-4), final parity vs
    //     `run(STTRequest)` on the same audio (LIV-5, the STR-5 analogue), cancel semantics
    //     (LIV-6). Latency is a bench, not a gate.
    //   Additive: three new `EngineError` cases (error enums, not declaration enums — consumers
    //     `catch`), one defaulted member on `STTControls`, one defaulted argument on
    //     `MLXServeEngine.init`. No existing construction site changes, and pre-1.39 descriptor
    //     JSON decodes unchanged.
    // 1.40.0 (2026-09-11, additive): a2v RIDES t2v — `T2VRequest.initAudio`, closing AB-A-0023
    //   (nudged by AB-A-0066). LTX-2.5 shipped audio-to-video as videoEdit mode "audio_to_video"
    //   with the track smuggled inside `VEditRequest.video` — a carrier hack (the retake-span
    //   precedent, AB-A-0021) that could not express "no source video" honestly, because
    //   `VEditRequest.video` is non-optional and having a source video IS the videoEdit capability.
    //   • `T2VRequest.initAudio: Audio?` — the third conditioning input on t2v, exactly parallel
    //     to `initImage` (i2v) and `referenceImages` (r2v, 1.3.0): t2v already means "generate a
    //     video, optionally conditioned on something I hand you". The whole clip is generated
    //     AGAINST the track (music, ambience, speech) and the track is returned untouched in the
    //     output container. NOT a new `.audioToVideo` capability: same canonical output, same
    //     geometry envelope, same seed — the C4 test says conditioning input, not surface
    //     (`imageRelight` earned its own capability because its BEHAVIOUR differed).
    //   • DECLARATION-GATED, unlike `initImage`/`referenceImages` — the consumer's own verdict
    //     (mlx-ltx on AB-A-0066: gated). Those two degrade when ignored; an ignored `initAudio`
    //     returns a video unrelated to the supplied track — wrong output a caller cannot detect.
    //     So: `T2VControls(supportsInitAudio:)` on `ToolDescriptor.controls` as
    //     `SurfaceControls.textToVideo`, read via `t2vControls`; `T2VContract.descriptor(controls:)`
    //     DERIVES the `initAudio` ParameterSchema from the declaration (1.30.0's supportsStrength
    //     rule); and `MLXServeEngine.run` refuses an undeclared `initAudio` before admission with
    //     `PackageError.unsupportedRequestFeature` — the `targetDuration` rule (1.38.0), same
    //     pre-flight site (`checkDeclaredControls`). The only implementer today (LTX-2.5) pays one
    //     declaration; every other t2v package sees nothing.
    //   • Compatibility: `mode: "audio_to_video"` on videoEdit stays as LTX's alias, exactly as
    //     planned for retake's span keys. Nothing is removed.
    //   Additive: one defaulted member + init argument on `T2VRequest`, one defaulted argument on
    //     `T2VContract.descriptor`, one new struct, and one new `SurfaceControls` case — an enum
    //     consumers already switch with `@unknown default` (the 1.38.0 note). Pre-1.40 descriptor
    //     JSON decodes unchanged; no existing construction site changes.
    // 1.41.0 (2026-09-11, additive): ACTIVATION AS A FUNCTION OF WORKLOAD — closes AB-A-0069
    //   (mlx-audio; the follow-up AB-A-0014 ask 4 asked for), decided in AB-D-0075.
    //   `QuantFootprint.peakActivationBytes` is a scalar, `machineFitAdvisory` (1.36.0) compares
    //   it against live availability, and for a whole class of packages activation is a FUNCTION
    //   of a run-time input — session length (VibeVoice-ASR-Streaming: 0.182 GB/min on
    //   `phys_footprint`, unbounded), a caller-settable token budget (mage-vl: 6.5 GB declared at
    //   4096, 14.19 GB measured at 8192), output geometry (LTX max128: 48.59 GB inside its cap,
    //   97.54 outside it). The advisory inherited each declaration's error exactly and produced a
    //   confident number that was wrong. Five instances, resolved by hand five times, because the
    //   contract could not express the shape.
    //   • `ActivationScaling` (axis · baseBytes · bytesPerUnit · measuredCeiling) on
    //     `QuantFootprint.activationScaling` (per quant, beside the scalar — never instead of it)
    //     and `FootprintConfigured.activationScalingHint` (per lane, wins — a tier's geometry cap
    //     and a configuration's token budget are lane properties, the 1.35.0 hint rule). A
    //     first-order model, `base + slope × units`, and the largest workload it was MEASURED at.
    //     The three rules live on the type: the line sits on or above every measured point up to
    //     the ceiling (convex curves declare the chord through the ceiling point); the ceiling is
    //     the largest workload measured, never the largest imaginable; and the reserve covers the
    //     model at the ceiling. Deliberately NOT the maximum a package can be driven to — a
    //     60-minute-meeting envelope would refuse the package on machines that run a short clip.
    //   • `WorkloadAxis` — OPEN (`RunPhase` idiom): `audioSeconds` / `tokens` / `visualTokens` /
    //     `outputPixels` / `pixelFrames` / `frames` as canonical constants; a package mints a new
    //     unit without a contract bump and no exhaustive enum grows a case. Capability-neutral —
    //     not a member on any shared descriptor (the 1.38.0 rule).
    //   • `WorkloadDeclaring` — on the CONFIGURATION, `as?`-detected at registration like
    //     `FootprintConfigured`, NOT on the instance like `StreamEmitting`: the ceiling check runs
    //     BEFORE admission, and the instance does not exist yet. `workloadUnits(for:) -> Double?`
    //     maps a request to the declared axis; mage-vl answers its `visualTokenBudget` for every
    //     request (the budget IS the workload), VibeVoice the audio seconds of an `STTRequest`;
    //     `nil` = unknowable (a live session at open time) and is never refused.
    //   • ENGINE-ENFORCED CEILING: `run` / `stream` / `transcribeLive` share one `preflight`
    //     (the 1.38.0 `checkDeclaredControls` site, so the three doors cannot drift) and refuse a
    //     workload beyond `measuredCeiling` with `EngineError.workloadExceedsDeclaredCeiling`
    //     before weights are touched — the ask's option (b): a caller cannot raise an input past
    //     what the declaration was measured at and be admitted against a number that no longer
    //     applies.
    //   • `machineFitAdvisory(_:package:workload:)` — option (a): the declared model evaluated at
    //     THIS workload in place of the resolved transient, same ADDITIONAL-bytes arithmetic, with
    //     `MachineFitAdvisory.workload: WorkloadFit?` (units, ceiling, `withinCeiling`, projected
    //     vs reserved activation) and `.activationScaling` (both defaulted). Beyond the ceiling
    //     it answers `fits == false` whatever the machine has — the engine will refuse that run —
    //     with the extrapolation shown. A package declaring no scaling THROWS
    //     `EngineError.activationScalingUndeclared` rather than answering with the scalar: an
    //     unevaluated workload that reads as "fits" is the false green the harness lesson exists
    //     to prevent. `declaredActivationScaling(_:package:)` + `workloadUnits(for:package:)` let
    //     a host compose the question from what it holds. The scalar form is unchanged for every
    //     package; for a declaring one its message names the ceiling.
    //   • RESERVE SEMANTICS UNCHANGED. Admission still reserves the resolved scalar or lane hint.
    //     Rejected: reserving `max(scalar, model@ceiling)` (over-reserves the config-level case —
    //     mage-vl at budget 4096 charged the 8192 figure, the VibeVoice objection); refusing a run
    //     whose projection exceeds the reserve inside the ceiling (over-strict for a first-order
    //     model; exceeding the reserve is R-MEM-1's domain, not a known-crash class per
    //     AB-D-0038); re-sizing the per-run reserve from the workload (changes admission — file a
    //     follow-up against AB-D-0075 when a package needs it); cutting a live session at the
    //     ceiling (loses audio nobody can replay — advisory for open-ended sessions).
    //   • `MLXServeConformance.FootprintConformance` — the FIT gate: FIT-1 well-formed, FIT-2 the
    //     reserve covers the model at the ceiling, FIT-3 a scaling configuration adopts
    //     `WorkloadDeclaring`. The engine logs `[Footprint]` at registration when the RESOLVED
    //     pair violates FIT-1/2 and never refuses registration (the 1.28.0 stance: a
    //     declaration-shape error is a conformance failure, not a runtime brick).
    //   Additive: one defaulted member + init argument on `QuantFootprint`, one defaulted
    //     requirement on `FootprintConfigured` (extension default), two defaulted members + init
    //     arguments on `MachineFitAdvisory`, two new `EngineError` cases (error enum — consumers
    //     `catch`, the 1.39.0 precedent), three new types, one new protocol, one overload. No
    //     existing construction site changes; pre-1.41 footprint JSON decodes unchanged.
    // 1.42.0 (2026-09-12, additive): PER-RUN RESERVE SIZING — the AB-D-0075 §6 follow-up, asked
    //   by mlx-audio as AB-A-0075 the day VibeVoice adopted 1.41.0 and found the scalar reserve
    //   forcing a LANE ENUM on its configuration: with admission at the scalar, the ten-minute
    //   reserve (4.60 GB, 16 GB-deployable) and a meeting-length one (8.0 GB) had to be two
    //   registrations a host picks between — a 128 GB machine on the default lane refused a
    //   20-minute file at the ceiling, a 16 GB machine could not register the wide lane at all.
    //   • Admission sizes the transient PER RUN: `max(scalar, projectedBytes(at: workload))` when
    //     the resolved package declares `ActivationScaling` AND its configuration maps the request
    //     (`WorkloadDeclaring`); the scalar otherwise. Applied at `run` and `stream` (the `.active`
    //     wired ticket carries it; `transcribeLive` opens on the scalar — a session's workload is
    //     nil at open time; SUPERSEDED for a planned session in 1.47.0, which reserves at its
    //     `plannedDuration` for its lifetime). The scalar stays the IDLE reserve (`residentTransient`) and what
    //     registration checks, so a package keeps fitting the machines its representative case
    //     fits; a run that needs more reserves more for exactly its duration — the in-flight
    //     transient rides `transientReserve` alongside the residents', so a co-admission during
    //     the run accounts for it. A resident package is not a free pass: a larger run makes
    //     headroom under the same eviction ladder as a fresh admission.
    //   • `EngineError.workloadExceedsMemoryBudget(package:axis:requested:required:budget:)` —
    //     the run's reserve does not fit the budget even alone (persistent + per-run reserve),
    //     refused BEFORE anything is evicted or loaded. Distinct from the ceiling refusal: the
    //     ceiling is where measurement stopped, this is where the machine does.
    //   • Rule 3 restated: "every admitted run is reserved for." The 1.41.0 form (the scalar
    //     covers the model at the ceiling) holds when nothing can map a request to the line —
    //     FIT-2 requires it of a configuration without `WorkloadDeclaring` (or a manifest checked
    //     alone) and passes a mapping configuration with the per-run note; the registration-time
    //     `[Footprint]` log follows the same rule. `machineFitAdvisory(_:package:workload:)` now
    //     projects the per-run reserve (`WorkloadFit.perRunReserveBytes`, additive), so the
    //     advisory and admission read the same number — the scalar form is untouched.
    //   Why `max` and not the projection alone: the scalar is measured as a peak, a projection
    //     below it says only that the line is first-order. Why per run and not per registration:
    //     the AB-D-0075 rejection of `max(scalar, model@ceiling)` stands — mage-vl at budget 4096
    //     is still charged 6.5 GB, not the 8192 figure; only the run that asks for more pays more.
    //   Additive: one `EngineError` case (error enum — consumers `catch`), one computed member on
    //     `WorkloadFit`, one defaulted private parameter. No construction site changes; every
    //     scalar-only package and every unmappable request admits exactly as before.
    // 1.43.0 (2026-09-22, additive): EXTERNAL GPU TENANTS — memory in this process the engine did
    //   not allocate, declared so admission can see it (AB-R-0289 / AB-R-0292, Forge Canvas M3,
    //   PRD §6.3(6)). Measured first: a 24 MP canvas document holding ~1.36 GB left
    //   `admissibility(for:configuration:)` byte-identical with and without it resident; only the
    //   R-MEM-1 phys_footprint pass noticed, as UNEXPLAINED memory. The canvas's footprint splits
    //   the way a package's does — ~850 MB persistent (layer-texture cache + pooled working
    //   textures, releasable on demand, rebuilt pixel-identical) and ~300–500 MB transient per
    //   render (upload staging + readback).
    //   • `MLXServeEngine.registerExternalTenant(id:persistentBytes:transientBytes:
    //     onShrinkRequest:) -> ExternalTenant` — a handle with synchronous, lock-guarded
    //     `update(persistentBytes:transientBytes:)` (callable from a render thread, in any order
    //     with runs in flight), `setShrinkHandler`, and `withdraw()`; dropping the handle
    //     withdraws. The handle is the whole seam — numbers in, one closure out — so the tenant's
    //     own module never imports the engine (ForgeCanvasKit stays engine-agnostic; the app
    //     layer bridges). Re-registering a live id withdraws the earlier tenant.
    //   • ACCOUNTING. Persistent counts in residency (Σ persistent). Transient is ADDED to the
    //     packages' one serialized reserve, not folded into its max: the max rule rests on
    //     `@InferenceActor` serializing package runs, and a tenant is not on that actor — a
    //     compositor renders whenever the user scrolls, including during a model's activation
    //     peak, so "competes for the max" would under-reserve by exactly the overlap case. Both
    //     flow into admission, `prepare`, `admissibility`, `machineFitAdvisory`, the
    //     `BudgetAware` stamp, and `MemorySnapshot` (`externalBytes`, `externalTenants`;
    //     `residentBytes` / `transientReserveBytes` stay the packages' own, `availableBytes`
    //     subtracts all three, `underPressure` counts tenant persistent).
    //   • SHRINK REQUESTS, TENANTS FIRST. An admission whose accounting is over budget asks
    //     tenants before evicting any package — a cache rebuilds in milliseconds, weights in
    //     seconds to minutes. Largest declaration first, for the remaining deficit, each tenant
    //     at most ONCE per admission, each bounded by `ExternalTenantPolicy.shrinkTimeout`
    //     (default 2 s; a handler still running is cancelled and never awaited). The engine then
    //     re-reads the DECLARATION — the handler's return value is advisory and logged when it
    //     disagrees. A run on an already-resident package is an admission too when a tenant grew
    //     past the budget after it loaded.
    //   • `EngineError.externalTenantsHoldMemory(required:external:budget:)` — the working set
    //     fits the budget alone but not beside what tenants still declare, even with every
    //     package evicted; refused BEFORE anything is evicted (the 1.42.0 rule). Distinct from
    //     `exceedsMemoryBudget`: the fix is releasing the tenant's memory, not a smaller model.
    //   Not covered, deliberately: tenant bytes are not wired (HV1 tickets carry MLX allocations
    //     only), and the R-MEM-1 real-pressure pass does not ask tenants — their memory is now
    //     explained, and that pass reclaims the engine's own idle residents (SUPERSEDED in 1.44.0:
    //     R-MEM-1 asks tenants first too, AB-A-0093). Growth is never
    //     refused (the engine cannot refuse an allocation it does not make); it is accounted
    //     from the next admission on.
    //   Additive: one new public type family (`ExternalTenant`, `ExternalFootprint`,
    //     `ExternalTenantPolicy`, `ExternalShrinkHandler`), one defaulted engine init argument,
    //     two defaulted `MemorySnapshot` members + init arguments, one `EngineError` case (error
    //     enum — consumers `catch`, the 1.39.0 precedent). With no tenant registered every
    //     admission, snapshot and advisory is byte-identical to 1.42.0.
    // 1.44.0 (2026-09-22, additive): R-MEM-1 ASKS EXTERNAL TENANTS FIRST (AB-A-0093; measured on a
    //   24 GB M5 Pro in AB-R-0299). Mage-Flow-Edit-Turbo int8 (13.5 GB resident) + a 24 MP Forge
    //   Canvas tenant (852 MB persistent + 481 MB transient) read phys_footprint 15.2 GB against
    //   the 14.6 GB R-MEM-1 ceiling for the whole session. The canvas's handler sheds 852 MB in
    //   0.04 ms, but the real-pressure pass never asked it: with one package the pressure was
    //   never relieved; with two it would have evicted the idle model instead.
    //   • The R-MEM-1 pass (`makeHeadroom` step 2) now asks tenants BEFORE evicting any idle
    //     resident — the same policy as the declared-byte pass: the real overage
    //     (`phys_footprint − budget × highWatermark`), largest declaration first, bounded by
    //     `ExternalTenantPolicy.shrinkTimeout`, each tenant at most ONCE per admission ACROSS both
    //     passes (a tenant the declared-byte pass already asked is not asked again).
    //   • DECLARED-DROP CREDIT. `phys_footprint` does not drop the moment a Metal tenant frees
    //     textures: a release landing right after a frame reads 0 MB immediately and the full
    //     852 MB by 250 ms, while that frame's command buffer retires (AB-A-0093 reply). An
    //     immediate re-read would evict the model for memory that is already gone — the bug being
    //     fixed. So the declared bytes tenants dropped during THIS admission (either pass) are
    //     credited against the real reading, and eviction runs only while
    //     `real − credited > ceiling`. The credit lasts one admission; the next reads fresh. The
    //     trade: once the drop is visible, the credit double-counts it for the rest of that
    //     admission — at worst one admission under-evicts by the credited bytes, then R-MEM-1
    //     sees the true reading again.
    //   • Unchanged: no tenant → no request, no credit, no extra phys_footprint read (the pass is
    //     identical to 1.43.0); a handler that releases nothing → the idle-LRU eviction as
    //     before, asked once, bounded; `physFootprint()` nil → the declared-byte pass only.
    //   Additive: no API change — behaviour of an existing pass, observable only with a tenant
    //     registered AND real pressure over the watermark.
    // 1.45.0 (2026-09-22, additive): A RESIDENT RUN UNDER REAL PRESSURE ASKS TENANTS TOO
    //   (AB-A-0093 reply 3). 1.44.0's tenants-first R-MEM-1 lives in `makeHeadroom`, and a run on
    //   an already-resident package reaches that only when its reserve grows or a tenant pushes
    //   the DECLARED sum over budget. The forge probe (M5 Max, `CanvasContention --rmem-drill`)
    //   measured the gap: after `prepare`, phys was 15,537 MB against a 13,661 MB ceiling, and the
    //   edit run got no shrink request and completed with the canvas holding 852 MB. That is the
    //   steady state AB-R-0299 measured on the 24 GB M5 Pro: one model running again and again
    //   beside the canvas, with no admission to trigger anything.
    //   • A resident run whose headroom path does not fire now checks phys_footprint when a tenant
    //     is registered. Over the ceiling, it asks tenants for the overage under the same policy
    //     (largest first, bounded, once each per run, declared drop credited). The run's
    //     activation peak lands on top of that reading, and a tenant's cache is the cheapest
    //     memory there is.
    //   • It evicts NOTHING. Idle residents are still reclaimed only at admissions: extending
    //     eviction to every run would change the no-tenant engine, and a resident's reload costs
    //     seconds to minutes against a handler call.
    //   • Unchanged: no tenant → the run takes no footprint reading at all (identical to 1.44.0);
    //     under the ceiling → no request.
    //   Additive: no API change. The cost under sustained pressure is one bounded handler call
    //     per run.
    // 1.46.0 (2026-09-22, additive): A TENANT IS TOLD WHY IT IS ASKED TO SHRINK (AB-A-0097).
    //   `ExternalShrinkHandler` passed only `requestedBytes`, and the right answer depends on why.
    //   At an admission, dropping a canvas's layer cache is what lets the model load. On a 1.45.0
    //   resident run under real pressure it buys nothing: the canvas is on screen and re-uploads
    //   the cache next frame. Measured on the 24 GB M5 Pro (AB-R-0303 / AB-R-0304): one ~345–358 ms
    //   re-upload frame per pressure episode, declared bytes bouncing 1,332 → 481 → 1,332 MB, and
    //   pressure never clearing because the model alone is over the line. The steady 615 MB
    //   overage there falls between the working set (463 MB) and working set + cache (852 MB), so
    //   a bytes-only "drop the cache when it closes the gap" rule still fires on runs.
    //   • `ExternalShrinkRequest { requestedBytes, reason, package }`, `Reason` =
    //     `.admission` | `.runUnderRealPressure`, and `ExternalShrinkRequestHandler =
    //     (ExternalShrinkRequest) async -> UInt64`.
    //   • `registerExternalTenant(id:persistentBytes:transientBytes:onShrinkRequest:)` and
    //     `ExternalTenant.setShrinkHandler(_:)` gain request-form overloads
    //     (`@_disfavoredOverload`, so an existing `{ requested in … }` / `{ _ in … }` closure
    //     still resolves to the bytes-only form). The bytes-only form is wrapped: same bytes, same
    //     calls, same order.
    //   • `.admission`: both passes of a fresh load (`prepare`, or a run that loads), and a run on
    //     a resident package whose reserve no longer fits the declared budget (1.42.0 / 1.43.0).
    //     `.runUnderRealPressure`: the 1.45.0 path only, which evicts nothing. `package` is the
    //     package being admitted or run.
    //   • The internal race helper formerly named `ExternalShrinkRequest` is `ExternalShrinkCall`.
    //   Additive: new types and overloads only. Which tenants are asked, for how much, and when,
    //     is unchanged; with no tenant nothing is built, identical to 1.45.0.
    // 1.47.0 (2026-09-22, additive): A LIVE SESSION DECLARES A PLANNED DURATION — the 1.41.0 /
    //   1.42.0 workload plane reaches `transcribeLive` (AB-A-0100, mlx-audio). Measured on
    //   mlx-vibevoice-asr-swift v0.2.0 against 0.61.0: a session's length is unknowable at open, so
    //   its workload mapped to nil, the ceiling never fired ("unknowable is not the same as over"),
    //   and the session was admitted with NO run reserve. It rode the idle scalar (4.60 GB), which
    //   VibeVoice's own measured line (3.385 GB + 0.1105 GB/min, ceiling 2400 s) passes at ~11 min;
    //   from there it ran on activation the governor never reserved, and nothing ended it at the
    //   ceiling (`LiveSessionPolicy` has only the idle timeout). ML[X] Audio Studio M13-C budgets
    //   this in the app (AB-D-0096); every other live host would have to re-derive the arithmetic.
    //   • `STTSessionRequest.plannedDuration: TimeInterval?` — seconds of AUDIO, defaulted nil.
    //     Packages map it through the existing `WorkloadDeclaring.workloadUnits(for:)` (no new
    //     protocol), so the shared `preflight` refuses a session planned past the ceiling
    //     (`workloadExceedsDeclaredCeiling`) before admission, exactly as it refuses a file.
    //   • Admission at `runReserve(for:id:)` — `max(scalar, projectedBytes(at: plan))` — HELD FOR
    //     THE SESSION'S LIFETIME: the session record's `reservedTransientBytes` rides
    //     `packageTransientReserve` as an in-flight run's per-run reserve does, so every admission
    //     during the session accounts for it (and `MemorySnapshot.transientReserveBytes` shows it);
    //     it returns to the idle scalar when the session ends. A plan whose reserve cannot fit even
    //     alone → `workloadExceedsMemoryBudget` before anything is evicted or loaded; a resident
    //     package makes headroom under the same eviction ladder as a fresh admission (1.42.0).
    //   • END AT THE PLAN, held at `push` rather than at the pump. The engine counts ACCEPTED
    //     audio (overrun, wrong-rate and post-end pushes do not spend the plan). The push that
    //     reaches the plan is accepted up to it (its samples past the plan are dropped) and reads
    //     `.accepted`; the engine then calls `finish()` off the audio thread (`finish()` is not held
    //     to `push`'s copy-only rule), so the tail flushes and the final chunk arrives exactly as
    //     for a caller's `finish()`; every later push answers `.ended`. The ask suggested the pump
    //     (`processedSeconds >= plan`), but the pump only sees a chunk when the package emits one,
    //     a silent stretch may emit none, and by then audio past the plan would already be buffered
    //     with the model's activation growing past the reserve sized for the plan. Held at `push`,
    //     the model never receives a sample past the plan.
    //   • `STTLiveHandle.endReason: LiveSessionEndReason?` (`.finishedByCaller` /
    //     `.reachedPlannedDuration`) says which CLEAN end it was: nil while open, and for
    //     cancellation or failure, which keep the terminal throw. Set before `updates` finishes.
    //   • The end applies to every package. The refusal and the reserve need the package to map the
    //     plan: one that does not is admitted on its idle reserve and still ends at the plan. A plan
    //     that is not positive and finite → `PackageError.unsupportedRequestFeature` before
    //     admission. The 1.41.0 rejection of "cutting a live session at the ceiling" stands for an
    //     OPEN-ENDED session, which is never cut; a planned one is finished, not cancelled, at a
    //     length its caller chose, and the transcript up to it is kept.
    //   Not covered, deliberately: an open-ended session still rides the idle scalar (nil is
    //     1.46.0 exactly); and a session's reserve joins the serialized MAX, as a run's does, although
    //     a growing KV cache persists between buffers. A batch run of another package interleaved
    //     with an open session can therefore overlap it; R-MEM-1 is the backstop, as it was for the
    //     pre-1.47 live plane at the scalar.
    //   Additive: one defaulted member + init argument on `STTSessionRequest`, one new enum, one
    //     computed member + one defaulted init argument on `STTLiveHandle`. No existing
    //     construction site changes; a nil plan admits, reserves and ends exactly as in 1.46.0.
    // 1.48.0 (2026-09-26, additive): LAYERED DESIGN — a new `Capability.layerDecompose`, and native
    //   alpha on text-to-image. Both are introduced by Ming-Image-0.1-Design / -Design-Layer
    //   (ming-image-swift, AB-T-0181; parity-gated end to end, AB-R-0338 / AB-R-0341). The consumer is
    //   a signage editor, which needs two things the contract could not express: importing a flat
    //   design as editable layers, and generating an asset that drops onto a layout with its own alpha.
    //   • `Capability.layerDecompose` (`CanonicalOutput.image`) with `LayerDecomposeRequest` /
    //     `LayerDecomposeResponse` / `LayerDecomposeContract`. It takes one image, an optional
    //     per-layer `spec`, a `layerCount` and a `resolution` hint. It returns `layers: [Image]`,
    //     FRONT-MOST FIRST, as straight-alpha RGBA PNGs at one size, plus the model's own
    //     `composite` frame when it produces one. It is not `matting` (one foreground alpha), not
    //     `promptSegment` (one indicated object), and not `imageEdit` (one image back): the output is
    //     a stack whose ORDER is the semantics, driven by a count and spec none of those take.
    //     `spec` and `layerCount` are typed rather than `metaData` because they are what a planner
    //     varies. The model's prompt grammar ("Decompose this image into N layers.") stays inside
    //     the package.
    //   • `T2IRequest.background: T2IBackground?` (`.opaque` | `.transparent`), defaulted nil. With
    //     `.transparent`, the model generates on a transparent canvas and returns straight-alpha
    //     RGBA whose alpha is its OWN output, not a post-hoc matte. It is DECLARATION-GATED by the
    //     1.40.0 `initAudio` rule. An ignored `.transparent` returns an OPAQUE image, which a caller
    //     composites as a full-canvas rectangle over its layout, and nothing in the response flags
    //     it short of reading the alpha. The gate has three parts:
    //       – `T2IControls(supportsTransparentBackground:)` on `ToolDescriptor.controls`, as
    //         `SurfaceControls.textToImage`, read via `t2iControls`;
    //       – `T2IContract.descriptor(controls:)` derives the `background` ParameterSchema from the
    //         declaration;
    //       – `MLXServeEngine.run` refuses an undeclared `.transparent` before admission, with
    //         `PackageError.unsupportedRequestFeature` (`checkDeclaredControls`).
    //     `.opaque` and nil are every model's behaviour and are never gated.
    //   • How a package produces alpha is its own business, and not a prompt suffix a caller should
    //     carry. Ming's measured recipe (AB-R-0341) is a trigger phrase, a retry with a second phrase
    //     when the alpha comes back opaque, and an alpha floor: 5/6 usable on the gate set, where the
    //     phrase first chosen from drifted reference renders scores 3/6. So the field is canonical
    //     rather than `metaData["transparent"]`, the key MLXMingImage carried before 1.48.0, which
    //     only its own callers could find.
    //   Additive: one enum case and one contract file; one defaulted member and init argument on
    //     `T2IRequest`; one defaulted argument on `T2IContract.descriptor`; one new enum, one new
    //     struct, and one new `SurfaceControls` case (consumers switch it with `@unknown default`,
    //     the 1.38.0 note). Pre-1.48 descriptor JSON decodes unchanged, and no existing
    //     construction site changes.
    // 1.49.0 (2026-10-06, additive): THE MULTI-SPEAKER CAST + BUNDLED WEIGHT LICENSES — closes
    //   AB-A-0136. Nari Labs Dia2-2B (`mlx-dia2-tts-swift`, E23 / AB-D-0110) is the fleet's first
    //   two-speaker SCENE renderer: a script with `[S1]` / `[S2]` turns comes back as one `.wav`.
    //   It conditions each speaker on its own voice prefix, and the request carried one voice.
    //   • `TTSSpeakerVoice` (voice + referenceTranscript) and `TTSRequest.additionalSpeakers:
    //     [TTSSpeakerVoice]?` — speakers 2…N. Speaker 1 stays `voice` + `referenceTranscript`, so a
    //     pre-1.49 request is a one-speaker request. `speakers` reads the whole cast in order and
    //     `init(text:speakers:…)` builds it from one list: the ask's "index 0 aliases `voice`"
    //     shape, with the alias DERIVED rather than stored twice, so the two can never disagree.
    //     Promoted on the `referenceTranscript` rule: Dia2 carried speaker 2 in `metaData` first
    //     (`speaker2Audio` / `speaker2Transcript`), and Studio Dub's scene path is the second
    //     adopter, which would otherwise hardcode which engine reads which key.
    //   • `TTSControls.speakerTags: [String]?` — the literal turn tags in speaker order (Dia2:
    //     `["[S1]", "[S2]"]`), with `maxSpeakers` derived from them. One list carries the routing
    //     fact (how many voices) and the script syntax (what to write), so they cannot disagree.
    //     `TTSContract.descriptor(controls:)` advertises `additionalSpeakers` only on a surface
    //     that declares more than one speaker, and its summary names the tags.
    //   • DECLARATION-GATED, by the 1.40.0 `initAudio` rule rather than the `additionalViews` one:
    //     an ignored voice is wrong output (the scene in one voice, or speaker 2 unprompted), and
    //     the response does not show it. `checkDeclaredControls` refuses more voices than
    //     `maxSpeakers` with `PackageError.unsupportedRequestFeature` before admission, on `run`
    //     and `stream` alike through the shared preflight. An empty list asks for nothing.
    //   • NOT promoted, by the ask's own rule: reference word timings (Dia2 forces new-word frames
    //     from them during the prefix warm-up). One consumer, so they stay in its `metaData`
    //     (`referenceWords` / `speaker2Words`) until a second adopter appears.
    //   • `LicenseDeclaration.additionalWeightLicenses: [SPDXLicense]?` + `weightLicenses` — a
    //     bundle (Dia2-2B Apache-2.0 + Kyutai Mimi CC-BY-4.0) declares every weight license it
    //     loads, and `LicensePolicy.evaluate` judges each, naming the failing one in
    //     `.rejectedWeight`. The single field had been reduced per package in a source comment — to
    //     the stricter license (Gepard, Audio8-Mini, LaMa) or to the primary's (Dia2) — which is
    //     right only while every component sits on the same list. No new gate case:
    //     `.rejectedWeight(license)` already names a license, and an advisory for a component
    //     reads like one for the checkpoint.
    //   Additive: one new struct; one defaulted member + init argument, one computed member and
    //     one new init on `TTSRequest`; one defaulted member + init argument and one computed member
    //     each on `TTSControls` and `LicenseDeclaration`, both of which still decode pre-1.49 JSON.
    //     No existing construction site changes, and a request or declaration that sets none of
    //     them behaves exactly as in 1.48.0.
    // 1.50.0 (2026-10-07, additive): SPEECH EDITING — a new `Capability.speechEdit`, closing
    //   AB-A-0137. Step-Audio-EditX (`mlx-step-audio-editx-swift`, E19 / AB-T-0202; Apache-2.0,
    //   AB-R-0409) edits an EXISTING take: the same words in the same voice, re-delivered. No
    //   capability fit — `tts` takes text, `audioPolish` is signal-domain mastering, `audioCodec` is a
    //   round trip — and a `tts` mode could not have carried it, because a mode cannot change a
    //   request's fields (the `imageInpaint`-beside-`imageEdit` reason). The consumer is Studio Dub's
    //   inspector ("re-deliver as …").
    //   • `SpeechEditRequest` (audio, transcript, edit, seed, mode, metaData) / `SpeechEditResponse`
    //     (audio `.wav`, transcript) / `SpeechEditContract`; `CanonicalOutput.audio`. The response's
    //     transcript is the text the take should carry (the input's, or the paralinguistic target),
    //     which is what a downstream ASR content check compares against: the output is regenerated,
    //     so nothing guarantees the words survive (AB-L-0119).
    //   • `SpeechEditOperation` — `.emotion(String)` / `.style(String)` / `.paralinguistic(
    //     targetTranscript:)` / `.denoise` / `.trimSilence` — shaped like `TTSEmotion`: its `kind` maps
    //     1:1 onto the declared `SpeechEditControls.Operation`. Labels are open strings, the package's
    //     vocabulary. NOT in the enum: speed (E19 V0: a DSP time-stretch beat the model's categorical
    //     speed) and content replacement (the first provider cannot). A later kind is a new case at a
    //     minor version, so consumers switch with `@unknown default`.
    //   • `SpeechEditControls` as `SurfaceControls.speechEdit`, read via `speechEditControls`:
    //     `operations`; `emotionLabels` / `styleLabels` (non-empty = the only labels admitted);
    //     `paralinguisticTags` (advertised, since the engine does not parse transcripts); and
    //     `maxInputSeconds` (enforced by the package: a longer take is refused, never truncated).
    //     `SpeechEditContract.descriptor` REQUIRES the declaration and derives the `edit` parameter's
    //     summary from it, so a speechEdit surface is born declared.
    //   • ENGINE-ENFORCED like every control since 1.38.0: `checkDeclaredControls` refuses an
    //     undeclared operation, or an emotion / style label outside a declared vocabulary, with
    //     `PackageError.unsupportedRequestFeature` before admission — before a multi-GB load.
    //   • Declined from the ask, by the `SurfaceControls` governing rule: a declared default sampling
    //     temperature (a per-run knob of one model family, so `metaData`), and `generatedTokens` on the
    //     response (observability, which rides `RunProgress`; a take that runs out of tokens is
    //     refused, not returned short).
    //   Additive: one capability case and one contract file; one `SurfaceControls` case and accessor.
    //     Pre-1.50 descriptor JSON decodes unchanged, and no existing construction site changes.
    // 1.51.0 (2026-10-07, additive): PER-RUN PROGRESS FOR HOSTS, closing AB-A-0140. Before this,
    //   `runAttempt` bound the engine's own sink with `RunProgress.$sink.withValue`, which shadowed
    //   any sink the caller had bound around `engine.run`. The only per-run signal left was
    //   `RunMonitor`, keyed by capability and package, which is correct only while a host runs one
    //   job per package at a time. ML[X] Image Server (a queue-backed REST + MCP host) had to pin
    //   itself to one dispatch slot and poll `RunMonitor` from the MainActor.
    //   • `MLXServeEngine.run` and `stream` read the caller's `RunProgress.sink` at entry and
    //     forward every `RunPhaseReport` of that request to it, synchronously and in order, before
    //     the monitor and the run-handle see it. Task-locals scope the binding to the call, so two
    //     jobs on one package each get only their own reports. The sink runs on the package's run
    //     loop: it must be cheap and must not block.
    //   • `RunPhase.requeue` — ENGINE-reported, never by a package. When the governor preempts a
    //     run that will be re-admitted, the caller's sink gets `.requeue` with `step` = the
    //     requeue ordinal and `totalSteps` = `PreemptionPolicy.maxRequeues`, before the request
    //     waits. The next attempt starts over, so the package's reports restart from its first
    //     phase. A preemption past the bound is `preemptionRetryExhausted`, not a requeue, and
    //     reports nothing. `RunMonitor` is unchanged: it still reads nil between attempts.
    //   Additive: one `RunPhase` constant; no signature changes. A caller that binds no sink sees
    //     exactly 1.50.0 behaviour, and packages change nothing.
    // 1.52.0 (2026-10-11, additive): THE 16-BIT IMAGE BOUNDARY, AB-A-0158 (Gigapixel gap G-6). Every
    //   image surface took and returned 8 bits: `.png` decoded into 8-bit buffers in every package, and
    //   `.rawBGRA8` is 8 bits by name. A 16-bit TIFF lost its depth at the first model step, and Pixel
    //   Agency Desktop rebuilt it around each step instead (`PrecisionRestore`, AB-D-0125 / AB-R-0489).
    //   • `Image.Format.rawRGBA16` (+ `Image.rawRGBA16(...)`): raw interleaved RGBA, 16 bits per
    //     component, unsigned normalized 0…65535, little-endian, sRGB, alpha premultiplied — CoreGraphics'
    //     `premultipliedLast | byteOrder16Little`, CoreVideo's `kCVPixelFormatType_64RGBALE`. `width` /
    //     `height` required; `bytesPerRow` defaults to `width * 8`.
    //   • WHY NOT THE `.rawRGBA16Half` RESERVED AT 1.9.0. Half has an 11-bit significand: near white its
    //     step is 1/2048, i.e. 32 sixteen-bit steps. Measured on the G-6 set (5 CC0 RAW developments, the
    //     16-bit ×4 CG interpolation): rounding through Float16 raises the smooth-area flat-neighbour share
    //     — the 8-bit-staircase metric the ask is gated on — from 0.02–0.17 to 0.27–0.47 (8 bits: 0.92–
    //     0.94). A half boundary fails that gate with a perfect model; the UInt16 one carries everything
    //     an fp32 model makes. `.rawRGBA16Half` stays RESERVED for the extended-range / scene-linear step
    //     (RAW ingest's 64RGBAHalf), which UInt16 cannot carry.
    //   • `ToolDescriptor.rawImageFormats: [Image.Format]?` (+ `declaring(rawImageFormats:)`,
    //     `acceptsRawRGBA16`): the raw formats a surface reads AND returns in kind. On the descriptor,
    //     not in `SurfaceControls`, because it is routing-time for every image capability alike (the
    //     `quantFloor` precedent). Listing `.rawRGBA16` promises 16 bits end to end: `.rawRGBA16` in →
    //     `.rawRGBA16` out, and a 16-bit PNG in → a 16-bit PNG out. `nil` = undeclared = every pre-1.52
    //     conformer; `.rawBGRA8` mirroring stays the undeclared 1.9.0 convention.
    //   • ENGINE-ENFORCED like every declaration since 1.38.0: `checkDeclaredControls` refuses a request
    //     carrying a `.rawRGBA16` image (any stored `Image`, `Image?` or `[Image]`) on a surface that
    //     does not list it, with `PackageError.unsupportedRequestFeature`, before admission.
    //   Additive for the contract: one `Image.Format` case, one defaulted descriptor member. Pre-1.52
    //     descriptor JSON decodes unchanged. ⚠️ SOURCE-BREAKING for an exhaustive `switch` over
    //     `Image.Format` with no `@unknown default`: it stops compiling at 0.67.0. Three in the fleet did
    //     (a first sweep missed two of them): mlx-seedvr2-swift (fixed v0.10.1), mlx-trellis2-swift (v0.9.5)
    //     and pixel-agency-image-engine `Media.swift`; ming-image-swift had `@unknown default` and was
    //     fine. Switch over `Image.Format` with `@unknown default`. First adopters: RealESRGANMLX's shared
    //     `MLXTileProcessor` (reads and writes `64RGBALE`, ≥ 0.8.1) and mlx-realplksr-swift 0.2.0.
    // 1.53.0 (2026-10-19, additive): TYPED ADAPTERS (LoRA), AB-A-0189 — L1 of AB-D-0155 (contract
    //   first; no interim `metaData` translation). Adapters rode free-form `metaData` in five package
    //   dialects (`loras` {repo, file, strength}; `loraId`/`loraStrength`; LTX's `ic.*` file paths; a
    //   load-time `loraPath`; adapters merged into model ids), no manifest could declare them, every
    //   package fetched from unpinned `resolve/main` with no digest, no token and no consent outside the
    //   engine's store, and no adapter byte reached admission (LTX IC roughly doubles the sequence).
    //   • REQUEST: `adapters: [AdapterRef]` on `T2IRequest`, `IEditRequest`, `T2VRequest`, `VEditRequest`
    //     (`AdapterCarrying`). `AdapterRef {id, strength?, conditioning}` names a CATALOG entry — never a
    //     repo or a file, so a client can ask only for curated adapters. A reference-conditioned ("IC")
    //     adapter's inputs ride `conditioning: [ConditioningInput {role, media (.image/.video/.audio),
    //     strength?}]` — LTX's unbuilt `ConditioningInput` (IC-LORA-PLAN §3a), bound to its adapter.
    //   • PACKAGE INPUT: `resolvedAdapters: [ResolvedAdapter]`, ENGINE-STAMPED before every run (to [] when
    //     none, overwriting whatever a caller set): the verified local `fileURL`, the pinned `source`, the
    //     effective `strength`, the conditioning in declared slot order, and the charged `footprint`.
    //   • MANIFEST: `ToolDescriptor.adapters: AdapterSupport?` (+ `declaring(adapters:)`, which also
    //     advertises the `adapters` parameter): `baseModel`, `formats` (`AdapterFormat`, open:
    //     diffusers-peft / kohya / bfl-fused), `kinds` (`AdapterKind`, open: plain / ic), `maxCount`,
    //     `strengthRange`, `quants` (base quants adapters apply at; nil = any) and `binding` (.perRequest,
    //     or .loadTime with an `AdapterConfigured` configuration). On the descriptor, not in
    //     `SurfaceControls`, because it is routing-time for four capabilities alike (the `rawImageFormats`
    //     precedent). nil = none = every pre-1.53 conformer.
    //   • CATALOG: `AdapterDescriptor` — id, kind, format, `baseModels`, `capabilities`, `source:
    //     AdapterSource {repo, revision (a 40-hex commit — a branch is refused), file, sha256, bytes?}`,
    //     licence, default strength + range, ordered `AdapterConditioningSlot`s, and `AdapterFootprint
    //     {residentBytes, activationMultiplier}` (required for IC). The engine-facing subset of the L2
    //     registry entry; `Codable`, licence as a plain SPDX string. `MLXServeEngine.registerAdapter(s)`
    //     validates it and classifies its licence like a weight licence (advisory, or refused under
    //     `.blocking`).
    //   • ENGINE-ENFORCED before admission and before any download, with
    //     `PackageError.unsupportedRequestFeature`: adapters on an undeclared surface, more than
    //     `maxCount`, a repeated or unknown id, a base model / capability / kind / dialect the surface does
    //     not take, a base quant outside `quants`, a strength outside the intersection of the surface's and
    //     the adapter's ranges (refused, never clamped), conditioning that does not fill the slots, and a
    //     `.loadTime` surface whose configuration cannot be stamped. `AdapterSupport.plan` is the same check
    //     for a host. With no package named, an adapter implies its base model: `run` routes to the first
    //     backer that admits every adapter when the default does not.
    //   • ENGINE-MANAGED FETCH: through the engine's `WeightMaterializing` executor (hub token from the
    //     shared chain) at the PINNED revision into the models root, content-keyed
    //     `<root>/adapters/<sha256>/<file name>` (`ModelStore.adapterFile(for:)`), SHA-256-checked
    //     (`EngineError.adapterDigestMismatch` deletes the file and runs nothing), recorded by an
    //     `adapter.json` marker; concurrent runs share one fetch. Consent: `adapterMaterializationPreview`,
    //     `prepareAdapters`, `adapterNeedsDownload`, and `AdapterFetchPolicy.preparedOnly`
    //     (`EngineError.adapterNotMaterialized` instead of a run-time download). No models root is
    //     `EngineError.adapterStoreUnset`: adapters are engine-managed only.
    //   • ADMISSION: a run's reserve becomes the activation peak × the largest `activationMultiplier`, plus
    //     every per-request adapter's `residentBytes`; a `.loadTime` set is charged as persistent residency,
    //     and a run naming a different set waits for the package's in-flight runs, evicts it and rebuilds it.
    //   • `MLXServeConformance.AdapterConformance` — the ADP gate: ADP-1 coherent, ADP-2 advertised, ADP-3
    //     bindable, ADP-4 catalog (docs/conformance-c0-c13.md).
    //   Additive: one new file of types, one defaulted descriptor member, one defaulted init argument and
    //     one engine-stamped member on four requests, one defaulted `WeightMaterializing` requirement, four
    //     `EngineError` cases. Pre-1.53 descriptor JSON decodes unchanged; a request that names no adapters
    //     and a package that declares none behave exactly as in 1.52.0. ⚠️ Exhaustive switches over
    //     `EngineError` need the four new cases (or `@unknown default`).
    // 1.54.0 (2026-10-19, additive): IMAGE INPUT ON CHAT TURNS, AB-A-0190 (E4 of AB-D-0155's prompt
    //   enhancement). `ChatMessage.content` was a plain `String`, so an `.llm` request could not carry
    //   an image, and an edit-prompt rewriter (Qwen-Image-Edit 2511's vendor enhancer, SenseNova
    //   U1.5's edit rewriter, Mage-Flow-Edit, Boogu edit) could not see the picture it rewrites for —
    //   prompt-enhance-kit's `EnhanceTask.needsVision` was a flag nothing could act on.
    //   • `ChatMessage.images: [Image]` (+ `init(role:content:images:)`, defaulted): a `.user` turn's
    //     images, in order. The shape of mlx-swift-lm's `Chat.Message.images`, so a VL package maps it
    //     directly; the package places them where its chat template puts a turn's images. Encoded only
    //     when non-empty, decoded as [] when absent, so pre-1.54 message JSON round-trips unchanged.
    //     `LLMRequest(prompt:images:)` and `LLMRequest.images` (every image, across turns).
    //   • `LLMControls {acceptsImages, maxImagesPerRequest?}` as `SurfaceControls.llm`, read via
    //     `llmControls`; `LLMContract.descriptor(controls:)` says so in the `messages` summary. The
    //     governing rule is met: a host must pick a vision-language backbone BEFORE it runs one.
    //   • ENGINE-ENFORCED in `checkDeclaredControls`, before admission, with
    //     `PackageError.unsupportedRequestFeature`: images on a surface not declaring `acceptsImages`,
    //     images on a `.system` / `.assistant` turn, more than `maxImagesPerRequest`. A `.rawRGBA16`
    //     chat image is held to `rawImageFormats` like every other image.
    //   • Not a vision variant of `LLMRequest`: one request type keeps one `llm` surface (C4), and a
    //     text-only conversation is just one with no images.
    //   Additive: one defaulted member on `ChatMessage`, one struct, one `SurfaceControls` case and
    //     accessor, one defaulted descriptor argument. ⚠️ An exhaustive `switch` over `SurfaceControls`
    //     needs `case .llm` (or `@unknown default`).
    // 1.55.0 (2026-10-19, additive): ADAPTER CONDITIONING GROUPS, the gap mlx-ltx found aligning adapter
    //   registry format 3 to 1.53.0 (AB-A-0193). LTX Ingredients takes a finished reference sheet OR
    //   subject images (+ an optional location) the host composes into one: three `required: false` slots,
    //   exactly one alternative required. 1.53.0 validated slots one by one, so a request binding NO sheet
    //   passed pre-flight.
    //   • `AdapterDescriptor.conditioningGroups: [String: AdapterConditioningGroup]` — registry format 3's
    //     own key and shape, so a format-3 entry decodes unchanged: `{rule: "exactlyOne", required,
    //     alternatives: [{requires, allows?}]}`. An alternative is satisfied when every `requires` role is
    //     bound and every bound role of the group is in `requires ∪ allows`; the group's roles are the
    //     roles its alternatives name.
    //   • ENFORCED in `orderedConditioning` (so in the engine pre-flight, with
    //     `PackageError.unsupportedRequestFeature`): a required group with nothing bound, bound roles that
    //     match no alternative, or more than one.
    //   • VALIDATED (`validationProblems`, so `registerAdapter` and ADP-4): `exactlyOne` is the only rule —
    //     another is refused rather than registered unenforced; alternatives must each require a role; a
    //     group's roles must be slots, declared `required: false`, and in one group only.
    //   Additive: one struct, one defaulted descriptor member and init argument, encoded only when
    //     non-empty, so pre-1.55 descriptor JSON round-trips unchanged.
    // 1.56.0 (2026-10-24, additive): MUSIC (LYRICS-TO-SONG) + THE SCREEN-SIDE LICENSE NOTICE, closing
    //   AB-A-0201 (mlx-yue2-swift's V3 waits on a Capability) and AB-A-0202 (shape it for three models at
    //   once, and classify MiniMax's license). Three song models share no protocol: YuE2-3B plans an
    //   editable ABC score and sings it; ACE-Step 1.5 plans bpm / key / duration anchors, takes a timbre
    //   reference and a source clip to cover / repaint / extend, and times the lyrics out; MiniMax Music 3
    //   takes a caption and lyrics and nothing else. `soundEffect` (1.2.0) is the nearest surface and has
    //   no lyrics, no plan and no score, so a new case rather than a mode (a mode cannot add fields).
    //   • `Capability.music` (Music.swift; `CanonicalOutput.audio`, `.wav`). The core every music surface
    //     honors: `MusicRequest {caption, lyrics (section tags inline), durationSeconds?, seed?,
    //     guidanceScale?}` → `MusicResponse {audio (sampleRate + channels SET; the fleet renders 48 kHz
    //     stereo), truncated}`. Everything else is a PACKAGE-DECLARED FEATURE.
    //   • `MusicControls` as `SurfaceControls.music` (`musicControls`), REQUIRED on every music surface
    //     (`MusicContract.descriptor(controls:)` will not build one without it — the speechEdit rule):
    //     `features: Set<MusicFeature>` {planning, score, referenceAudio, sourceAudio, anchors,
    //     vocalLanguage, timestamps, guidanceScale} + `planningModes` (full / melody / off),
    //     `editModes` (cover / repaint / extend), `vocalLanguages` (BCP-47; empty = open),
    //     `maxDurationSeconds`. `declarationProblems` names an incoherent declaration (a feature with no
    //     vocabulary, a vocabulary with no feature). Only a declared feature's parameter is advertised.
    //   • The request's levers, each needing its feature: `planning: MusicPlanningMode?`, `score: String?`
    //     (ABC in), `referenceAudio: Audio?`, `edit: MusicEdit? {source, operation: .cover(strength) /
    //     .repaint(start, end) / .extend(leading, trailing)}` (one value, so a source without an operation
    //     cannot be expressed), `anchors: MusicAnchors? {bpm, key, timeSignature}`, `vocalLanguage:
    //     String?`. The response's: `score` (the plan or the given score, ABC), `anchors` (what the
    //     planner settled on), `timestamps: [MusicLyricTimestamp]?`.
    //   • ENGINE-ENFORCED in `checkDeclaredControls`, before admission, through
    //     `MusicControls.refusal(for:)` (in MLXToolKit, so a directly driven package refuses identically):
    //     an undeclared feature, a planning / edit mode or language outside the declared vocabulary, a
    //     length past `maxDurationSeconds` → `PackageError.unsupportedRequestFeature`. NOT refused:
    //     `guidanceScale` on a no-CFG surface (an ignored scale still yields the song asked for — the
    //     `steps` precedent), an empty `anchors`. Latents deliberately absent from the response: no
    //     consumer re-decodes yet; additive when one does.
    //   • `RunPhase.plan`: the structure-emitting stage before synthesis (YuE2's score tokens, ACE-Step's
    //     planner LM, MiniMax's global LM), so a consumer shows "planning" while nothing is sung yet.
    //     Synthesis then reports `generate` (AR tokens), `denoise` (flow / ODE steps, `stage` = chunk)
    //     and `decode` (codec tiles) with honest counts; CAN-1..3 apply at every one.
    //   • `SPDXLicense.minimaxMusic3Community` ("LicenseRef-MiniMax-Music3-Community"), ALLOWLISTED: an
    //     MIT-shaped grant whose only commercial carve-out is a US$20 M revenue gate (twice the
    //     allowlisted `ltx2Community`'s, no non-compete; the `lfmOpen1` / `bilibiliModelUse` shape), a UI
    //     display duty (the allowlisted `dinov3` attribution shape, on the screen), an AUP (`gemmaTerms`
    //     shape) and a hosted-service safeguards duty that binds an operator, not this engine
    //     (AB-D-0157: the operator accepted all three). Conditional pass: the threshold and the display.
    //   • `LicenseDeclaration.notices: [LicenseNotice]?` — the SCREEN-SIDE slot the audio packages asked
    //     for: `{text, display: .required | .informational, license?, termsURL?}`. `.required` = a
    //     license's UI display duty, shown on the package's line every time; `.informational` = read
    //     before choosing (YuE2's non-commercial sentence and rights caveat, MiniMax's §4 duty).
    //     `SPDXLicense.requiredDisplayText` names the exact string a license obliges ("MiniMax-Music3"),
    //     `LicenseDeclaration.missingRequiredDisplayNotices` names the licenses whose string no
    //     `.required` notice carries; the engine logs a `[License]` line per entry at registration
    //     (declaration, not a gate — the 1.28.0 rule). Optional + defaulted, so pre-1.56 manifest JSON
    //     round-trips unchanged.
    //   Additive: one Capability case (C12 tolerance), one SurfaceControls case (⚠️ an exhaustive switch
    //     over SurfaceControls needs `case .music`, the 1.54.0 note), one defaulted init argument.
    // 1.57.0 (2026-10-27, additive): THE WORKER SEAMS — what a host needs to run each model in a
    //   process of its own and schedule memory across them without linking MLX (AB-A-0206; Gaea's
    //   `.gaeaplugin` workers, AB-D-0163/0164/0170). The engine still owns the model inside the worker;
    //   these make its facts DATA and its jobs WIRE-CODABLE.
    //   • `ResolvedLane` (ResolvedLane.swift, `Codable`): a configuration's lane as the engine resolves it
    //     at register() — selected and footprint quant, `persistentBytes` / `peakTransientBytes` AFTER
    //     `FootprintConfigured` hints (each labelled `.hint` / `.quantMatch` / `.largestThatFits`), the
    //     activation scaling, read volume and crash floor, `weightSources`, `selfMaterializing`, who
    //     materializes (`.engine` / `.package` / `.bundled` / `.undeclared`), and the capabilities the
    //     surface quant floors admit. `ResolvedLane(manifest:configuration:budgetBytes:)` is MLX-free (a
    //     plugin build writes it beside its manifest); `MLXServeEngine.resolvedLane(for:)` is the
    //     registered one. `RequirementsManifest.chosenFootprint(quant:budgetBytes:)` is now the ONE
    //     footprint choice the governor and the export share.
    //   • Download-only materialization: `MLXServeEngine.materialize(package:progress:)` (and the
    //     capability-routed overload) fetches a registered package's missing `WeightSourcing` sources
    //     into the store and stops — no construction, no load(), no charge — returning a `Codable`
    //     `MaterializationReport {downloaded, alreadyPresent, storeRoot}`. Progress on
    //     `PreparationMonitor` (.downloading → .idle) and the optional sink; cancel by cancelling the
    //     task (chunk ledgers resume); a concurrent prepare() of the same package waits for it.
    //     `EngineError.packageNotRegistered` and `.materializationUnavailable(_, reason:)` (a
    //     SelfMaterializing or undeclared configuration, no store, a source still missing after).
    //     `WeightMaterializer.MaterializeError.source(repo:revision:path:url:underlying:)` now wraps every
    //     listing and file failure, so an error names the repo, revision and URL (a never-published repo
    //     says so) — prepare() inherits it (AB-A-0153's class). Cancellation is never wrapped.
    //   • Wire envelopes (Wire.swift): every canonical request and response is `Codable`;
    //     `CapabilityRequestEnvelope {capability, package?, request}` and `CapabilityResponseEnvelope`
    //     decode the concrete type through `CapabilityWire.requestType(for:)` / `responseType(for:)` (stt =
    //     the one-shot `STTRequest`). `ArtifactSpool` in an encoder's userInfo (`CapabilityWire.encoder(
    //     spool:)`) moves every Audio / Image / Matte / Mesh / Video's bytes to a spool file and encodes
    //     `"file": "<path>"` for `"data"`; decoding takes either (relative paths against the decoder's
    //     spool; bytes memory-mapped). No spool = the pre-1.57 encoding byte for byte.
    //   • Monitor streams: `PreparationMonitor.events()` → `AsyncStream<PreparationEvent>` and
    //     `RunMonitor.events()` → `AsyncStream<RunEvent>` (nil report = the run ended), nonisolated,
    //     one independent stream per call. `PreparePhase` gains a flat Codable wire form
    //     (`{"phase":"downloading","fraction":…}`), `PreparationKey` and `RunPhaseReport` are Codable.
    //   • Host-assigned budget: `MLXServeEngine(workerBudget: WorkerBudget {ceilingBytes,
    //     cacheLimitBytes?, wiresWeights})` budgets the governor at the ceiling, caps the MLX pool at
    //     `cacheLimitBytes` (else the automatic rule against the ceiling) and coordinates the wired limit up
    //     to the ceiling, instead of sizing against the machine; `workerMemoryReport()` returns a Codable
    //     `WorkerMemoryReport` {budget, resident, transient reserve, available, phys_footprint, GPU
    //     active/cache, per-package residents, running}. WorkerBudget / WorkerMemoryReport live in
    //     MLXToolKit so an MLX-free host builds and reads them.
    //   Additive, with two notes: an exhaustive switch over `EngineError` or `MaterializeError` needs the
    //     new cases (the 1.53.0 precedent), and a caller that caught a bare `HubMetadataError` out of
    //     materialization now finds it as `MaterializeError.source(...).underlying`. The governor's
    //     admission/eviction policy in an MLX-free target (AB-A-0206 item 6) followed in 1.58.0.
    // 1.58.0 (2026-10-28, additive): THE GOVERNOR'S POLICY, MLX-FREE (AB-A-0206 item 6, AB-T-0357,
    //   AB-D-0170: one rule shared by MLXServeEngine and a multi-process host). A new library product,
    //   **MLXMemoryPolicy**, depending on MLXToolKit only (`swift build --target MLXMemoryPolicy`
    //   compiles no mlx-swift).
    //   • `MemoryPolicy` — the admission and eviction rules as pure functions over value types:
    //     `MemoryState {tenants: [MemoryTenant], runs: [MemoryRun], liveSessions: [MemoryLiveSession],
    //     externalTenants: [ExternalTenantDeclaration]}` with opaque String ids; a `MemoryAdmission
    //     {tenant, persistentBytes, transientBytes}` in. Accounting: `charge`, `residency`,
    //     `tenantReserve`, `transientReserve`, `required` (Σ persistent + ONE max transient + external),
    //     `availableBytes(_:)` and `availableBytes(_:afterEvictingIdleExcept:)` (what eviction of every
    //     idle tenant would free, committing nothing). The ladder: `ownPeakRefusal`,
    //     `externalTenantDeficit` / `externalRefusal`, `idleVictim` / `idleTenants` (LRU), `runVictim`
    //     (lowest progress; cancelled below `preserveNearlyDoneFraction`, else awaited), `liveSessionVictim`
    //     (longest idle, first attempts only), `nextStep(_:in:conduct:)` → `AdmissionDecision {fits,
    //     step(AdmissionStep), exhausted(shortByBytes:)}`, `nextRealPressureStep` (R-MEM-1),
    //     `credited(_:released:)`, `shrinkOrder`. `plan(_:in:conduct:measuredReading:)` → a Codable
    //     `AdmissionPlan {externalTenantRequestBytes, steps, outcome (fits / overcommitted / refused),
    //     realPressureEvictions}` with `verdict` = fits / evict([ids]) / preempt(runs:evicting:) /
    //     refuse(AdmissionRefusal). `AdmissionStep`: evict / preempt / awaitRun / endLiveSession.
    //     `AdmissionConduct` (idleOnly / preempting / waiting) is public.
    //   • Two accounting knobs whose defaults are the engine's rules: `TransientAccounting`
    //     (`.everyResident` — an idle resident keeps its peak in the one-max reserve, since it may run
    //     without a new admission; `.admittedRunsOnly` — only runs, sessions and the admission reserve,
    //     for a host that admits every job) and `IdleCharge` (`.declared`;
    //     `.largerOfDeclaredAndMeasured` — an idle tenant is charged max(declared, measured)).
    //   • Moved from MLXServeCore, unchanged in API: `MemoryGovernor` (minus `forDevice(_:fraction:)`,
    //     which asks Metal and stays in MLXServeCore as an extension), `MemorySnapshot`,
    //     `PreemptionPolicy`, and `ExternalFootprint` (now also `Codable`). MLXServeCore re-exports
    //     MLXMemoryPolicy, so `import MLXServeCore` sees them as before; only a module-qualified name
    //     (`MLXServeCore.MemoryGovernor`) needs the new module.
    //   • MLXServeEngine's admission executes the policy's decisions step by step against fresh state
    //     (`makeHeadroom`, the external claim, R-MEM-1): no behavior change in-process. Two tie-breaks
    //     that were dictionary order are now deterministic (equal last-use: package id order; equal
    //     run progress: the older run token).
    // 1.59.0 (2026-11-01, additive): THE AuK EDIT KINDS ON speechEdit + SPEAKER PICKS ON
    //   audioSeparation, closing AB-A-0188 (mlx-audio, E18 / AB-T-0325 / AB-D-0153). AuK / AuK-Flash
    //   (`mlx-auk-swift`) edits what 1.50.0 left out because Step-Audio-EditX could not: content and
    //   speed (SpeechEditBench content 91.8 vs EditX 16.5, prosody 71.3 vs 20.1).
    //   • `SpeechEditOperation` + `SpeechEditControls.Operation` gain eleven kinds: `.replaceWords(
    //     original:new:)`, `.insertWords(text:anchor:before:)`, `.removeWords(text:anchor:before:)`;
    //     `.speed(factor:)`, `.pitch(semitones:)`, `.volume(dB:)`; `.timbre(description:)`, `.deAccent`,
    //     `.dereverberate`; `.addNonverbal(sound:atEnd:)` and `.removeNonverbal(sound:)` (nil = every
    //     sound) — AuK adds only at the take's start or end, so `.paralinguistic(targetTranscript:)`
    //     does not carry it. Whisper ↔ normal stays `.style("whisper")` / `.style("normal")`.
    //     `SpeechEditOperation.changesLength` names the edits a length is for; `label` now also
    //     carries a nonverbal sound.
    //   • `SpeechEditControls` gains `nonverbalSounds` (closed when non-empty, the emotion rule), the
    //     numeric grids `speedFactors` / `pitchSemitones` / `volumeDecibels` (non-empty = the only
    //     values admitted: AuK's trained 0.5–2.0x, ±1…3 st, ±5/10/15 dB), `transcript: TranscriptUse`
    //     (`required` — the default and every pre-1.59 declaration — / `optional` / `unused`), and
    //     `supportsTargetDuration`. A custom decoder defaults each, so pre-1.59 descriptor JSON decodes
    //     unchanged.
    //   • `SpeechEditRequest.targetDuration: TimeInterval?` (the `TTSRequest` field), and the
    //     transcript MAY be empty: the property stays `String` (no reader breaks), the init defaults
    //     it to "", and the decoder accepts a missing key. An empty one is admitted only where the
    //     surface declares `.optional` / `.unused`. The descriptor marks `transcript` required only
    //     for `.required`, and advertises `targetDuration` only when declared.
    //   • The checks move into MLXToolKit as `SpeechEditControls.refusal(for:)` (the 1.56.0
    //     `MusicControls` pattern); the engine throws its reason, suffixed `[package-id]`, before
    //     admission. New refusals: an off-grid factor / step, a whitespace-only transcript on a
    //     `required` surface (it was documented required; EditX would condition on nothing), a
    //     `targetDuration` on an undeclared surface or ≤ 0.
    //   • audioSeparation: `Stem.singing` / `.voices` / `.speaker`; `AudioSeparationRequest.speaker:
    //     SpeakerSelection?` (`.ordinal(Int)` from 1, `.saying(String)`), the kept voice returned as
    //     `.speaker`; `AudioSeparationControls {stems, speakerSelection}` as
    //     `SurfaceControls.audioSeparation`, read via `audioSeparationControls`, OPTIONAL (a separator
    //     without one runs exactly as before). Engine-enforced: a speaker pick to a surface that does
    //     not declare its kind is refused before admission — an ignored pick returns every voice.
    //   Additive: new enum cases, new defaulted members and init arguments, one `SurfaceControls` case.
    //     ⚠️ Exhaustive switches over `SpeechEditOperation`, `SpeechEditControls.Operation` or
    //     `SurfaceControls` need the new cases (the 1.53.0 / 1.56.0 note).
    // 1.60.0 (2026-11-07, additive): five small fleet asks answered together —
    //   • `Quant.mxfp8` (ranks with `int8`) and `Quant.nvfp4` (ranks with `int4`) — mlx-community
    //     ships MXFP8 / NVFP4 bundles; a package no longer declares them under `.int8` / `.int4`
    //     (AB-A-0204). ⚠️ an exhaustive switch over `Quant` needs the two cases.
    //   • `WorkerMemoryReport.externalTenants: [String: ExternalTenantCharge]?` and `externalBytes`
    //     — the non-package models a worker charges via `registerExternalTenant`, by id, so a host
    //     comparing the declared charge with its manifest no longer infers it from `availableBytes`
    //     (AB-A-0210). Optional: a report from a pre-1.60 worker decodes with both `nil`.
    //   • `SPDXLicense.hi3dOpen1_0` (`LicenseRef-Hi3D-Open-1.0`), ALLOWLISTED with a `.required`
    //     display notice "Powered by Hi3D 1.0" (`requiredDisplayText`); conditional on the §5 scale
    //     threshold (AB-A-0226, AB-D-0189).
    //   • `MLXEngineRelease.version` / `.contract` — the tagged release a package linked, readable at
    //     runtime; `status-block-lint` fails when it differs from the README's tag (AB-A-0248).
    //   • `RequirementsManifest.processEnvironment: [String: String]` — environment a package needs
    //     before its first MLX op (`MLX_ENABLE_TF32=0`). The engine `setenv`s what the process has
    //     not set at `register` and records a `ProcessEnvironmentFinding` (and a `[Env]` line on
    //     stderr) for a variable set to something else; it never overrides and never refuses
    //     (the 1.28.0 stance — the engine cannot know whether a matmul already latched the old
    //     value, so a package still probes at `load()`). Empty for every pre-1.60 manifest
    //     (AB-A-0215).
    //   Also (no contract surface): `HubMetadataError` is `LocalizedError`; `MaterializationPreview.
    //     Source` carries `revision`, `failure` and `failureStatus` instead of a bare nil size
    //     (AB-A-0153; the repo / revision / URL on materialization errors shipped at 1.57.0);
    //     `WeightPrewarmer` logs to stderr, not stdout (AB-A-0216); a configuration conforming to
    //     both `WeightSourcing` and `BundledWeightSourcing` with no network sources resolves
    //     `.bundled` (AB-A-0216); `WeightSourceProbe` no longer misreads a complete snapshot as
    //     missing when the store root's spelling differs in case from the folder on disk, and
    //     follows a symlinked root (AB-A-0220).
    // 1.61.0 (2026-11-07, additive): THE MES VIDEO 0.1 LEVERS, closing AB-A-0236 (mlx-apps / Gaea G3).
    //   Plugins reached into `metaData` for retake spans, keyframe paths, extend lengths; every lever
    //   below replaces one of those routes with a typed, declared, engine-refused field in the
    //   `music` (1.56.0) / `speechEdit` (1.59.0) mould: controls struct on the descriptor, refusal
    //   before admission, `refusal(for:)` in MLXToolKit so a directly driven package refuses
    //   identically, descriptor advertises only what is declared. All new request fields are optional
    //   or defaulted and `VEditRequest` / `T2VRequest` gain custom decoders (also tolerant of the
    //   pre-1.53 absence of `adapters`), so every earlier JSON decodes. A surface that declares
    //   nothing runs every pre-1.61 request exactly as before and REFUSES every new lever (the engine
    //   checks it against an empty controls value), the way an undeclared a2v track is refused.
    //   • `VEditRequest.retake: VideoRetake? {span: VideoSpan, modality: .picture/.sound/.both}` and
    //     `.extend: VideoExtend? {length, unit, direction: .after/.before}`, mutually exclusive
    //     (refused together whatever is declared). `VEditControls` (`SurfaceControls.videoEdit`,
    //     `videoEditControls`, OPTIONAL) declares `retakeModalities` (non-empty ⇔ retake),
    //     `extendDirections` (non-empty ⇔ extend), `spanUnits`, `maxExtendSeconds`.
    //     DECIDED: a span is `start`/`end` with a `unit` of `.seconds` (the canonical unit, always
    //     honored) or `.frames` (only where declared), half-open [start, end) from the source's first
    //     frame; a span past the source's end is refused where the source's `durationSeconds` /
    //     `frameCount` are stated, judged by nothing where they are not. `before` is in the contract
    //     for packages that can; none must. A package that cannot separate tracks (LTX) declares
    //     `[.both]` and a picture-only retake is refused rather than regenerating the sound too.
    //   • `T2VRequest.keyframes: [VideoKeyframe {image, frame, strength?}]` and `.includeAudio: Bool?`.
    //     DECIDED: the final frame is a keyframe, not a separate field — `frame` is a 0-based output
    //     index and a NEGATIVE index counts from the end (`-1` = last: a caller does not know the
    //     resolved frame count, which a package may round to its 8k+1 grid); `VideoKeyframe.last(_:)`
    //     is the spelling. `initImage` stays the opening-frame conditioning and a frame-0 keyframe
    //     alongside it is refused (name the frame once). `T2VControls` gains `keyframes:
    //     VideoKeyframeSupport {maxCount, placement: .endpoints/.anyFrame, supportsStrength}`,
    //     `audioOutput: VideoAudioOutput {silent, always, switchable}?` and `emitsFramePreviews`
    //     (custom decoder; pre-1.61 JSON carries only `supportsInitAudio`). DECIDED: undeclared
    //     `audioOutput` refuses any `includeAudio`; `.always` (LTX muxes) refuses `false`,
    //     `.silent` refuses `true` — the engine never pretends a track was dropped or conjured; the
    //     descriptor offers the `includeAudio` toggle only on `.switchable`. Duplicate or out-of-range
    //     frames, a strength outside 0…1 or on a surface without `supportsStrength`, and a count past
    //     `maxCount` are refused.
    //   • `VideoUpscaleRequest.content: VideoContent? {liveAction, drawn}` — `VideoUpscaleControls
    //     {contents, emitsFramePreviews}` (`SurfaceControls.videoUpscale`). Declaration-gated: an
    //     upscaler told "drawn" that ignored it ran the live-action model (MES Video §3.4: never
    //     guessed). A package serving both with one network lists both.
    //   • `FrameInterpolateRequest.targetFrameRate: Double?` (exclusive with `factor`), response
    //     `appliedFrameRate: Double?`. `FrameInterpolateControls {targetFrameRate:
    //     TargetFrameRateSupport {ratios: .integerMultiples/.any, maxFrameRate}?, emitsFramePreviews}`
    //     (`SurfaceControls.frameInterpolate`). DECIDED: a target FPS, not a timestep. RIFE's
    //     arbitrary timestep is how a package honors a non-integer ratio (it places each output
    //     frame on the target's time grid and interpolates at the fractional position), an
    //     implementation detail the caller should not need; a lone timestep also cannot express "60 fps".
    //     A target below the source's rate is refused (interpolation raises it); with `.integerMultiples`
    //     a non-multiple is refused where the source's rate is stated. `appliedFactor` is the ratio
    //     rounded for a non-integer target.
    //   • `Video` gains `width`, `height`, `frameCount` and `audio: VideoAudioFacts? {hasAudio,
    //     sampleRate, channels}` — optional, in the `Codable` form and the `ArtifactSpool` file form.
    //     nil = unknown; `VideoAudioFacts.noAudio` = no soundtrack (not `.none`: `audio: .none`
    //     resolves to `Optional.none`, the opposite fact — the test that found it is
    //     `testVideoFactsRoundTripAndAreOptional`).
    //   • THE FRAME HOOK: `RunPreviewFrame {image, atSeconds, frameIndex?, stage?, totalStages?}` and
    //     `RunProgress.previewSink` / `reportPreview(_:)` / `wantsPreviews`. DECIDED: a SEPARATE
    //     task-local, not a field on `RunPhaseReport` — a frame is megabytes and `RunMonitor` /
    //     `RunEvent` hold and broadcast the latest report; a preview is delivered to the host's sink
    //     and kept nowhere. The engine does NOT rebind it: a host binds `RunProgress.$previewSink`
    //     around `MLXServeEngine.run` and the package's run, a child `Task`, inherits that exact
    //     closure (verified by `aHostBoundPreviewSinkSeesTheFramesAPackageReports`). `wantsPreviews`
    //     lets a package skip the VAE decode and encode when nobody listens. `atSeconds` is the frame's
    //     position in the OUTPUT clip (MES `at_s`); a stage-one frame is the package's own resolution.
    //     `emitsFramePreviews` on `T2VControls` / `VEditControls` / `VideoUpscaleControls` /
    //     `FrameInterpolateControls` is OUTPUT-side (a host renders a preview strip) — nothing to refuse.
    //   Packages adopt at their pace: the LTX / RIFE / VOSR adapters (AB-A-0197) read the typed fields
    //   instead of `metaData` and declare what they honor; until a package declares, the engine
    //   refuses the lever rather than let the plugin's `metaData` shim and the typed field diverge.
    //   Additive: new defaulted members and init arguments, three `SurfaceControls` cases.
    //     ⚠️ Exhaustive switches over `SurfaceControls` need the three new cases (the 1.59.0 note).
    // 1.62.0 (2026-11-11, additive): A DESCRIBED TARGET AND TIME SPANS ON audioSeparation, and the
    //   SAM License, closing AB-A-0268 (mlx-audio, E29 / AB-T-0470 / AB-D-0221). SAM-Audio
    //   (`mlx-sam-audio-swift`) separates the sound a caller names in words and returns it with
    //   everything else; 1.59.0's request had stems and a speaker pick and nowhere to put either.
    //   • `AudioSeparationRequest.targetDescription: String?` — the sound, in words. DECIDED: not
    //     `description` (the ask's name): that belongs to `CustomStringConvertible`. The response
    //     carries `Stem.target` and `Stem.residual` (new common stems; not `.other`, which a
    //     fixed-stem model uses for "none of my named stems"); `stems` may narrow to one.
    //   • `AudioSeparationRequest.spans: [AudioSeparationSpan]` — `{startSeconds, endSeconds,
    //     present = true}`, seconds from the start, half-open; `present: false` is a negative anchor.
    //     DECIDED: `AudioSeparationSpan`, not `SeparationSpan` — the SAM core already exports that
    //     name and a wrapper imports both; a non-optional array defaulting to empty (one way to say
    //     "none"), with a custom decoder so pre-1.62 JSON decodes.
    //   • `AudioSeparationControls.describedTarget: DescribedTargetControls? {supportsSpans,
    //     phrasing}` — DECIDED: one optional value, not the ask's two flags, so spans without a
    //     described target cannot be declared. `phrasing` is the wording that works ("a short
    //     lowercase noun phrase"), carried into the descriptor's parameter summary; guidance, never
    //     enforced. `fixedStems` = `stems` less target / residual.
    //   • `refusal(for:audioDurationSeconds:)` refuses: a description or spans on a surface that
    //     does not declare them; a whitespace-only description; spans, or a requested target /
    //     residual stem, without a description; no description on a surface with no fixed stems and
    //     no speaker picks; a description together with a speaker pick (two ways of naming the
    //     target); any other stem alongside a description; a span that is not finite, starts before
    //     0 or does not end after it starts; two overlapping spans that disagree on `present`.
    //     DECIDED: "a span outside the audio" is refused only where the length is known. `Audio`
    //     states no duration, so the engine passes nil; the package, which decodes the audio, calls
    //     the same function with the length and refuses with the same words.
    //   • Engine: a surface WITH `audioSeparationControls` now has every separation request checked
    //     (before 1.62 only one carrying a speaker), so a description-only surface refuses a request
    //     naming no target before its load; a surface with none refuses the three levers and runs a
    //     plain stem request exactly as before.
    //   • The descriptor advertises `targetDescription` (required when the surface has no fixed stems
    //     and no speaker picks) and `spans` only where declared — the `speaker` pattern.
    //   • `SPDXLicense.sam` (`LicenseRef-SAM`), ALLOWLISTED (AB-D-0220): commercial use, no scale gate,
    //     same-agreement redistribution, a military / ITAR / nuclear / espionage / weapons AUP, §5b
    //     indemnity and §8 amendment as recorded risks. No UI display duty.
    //   • PORT CODE UNDER CUSTOM TERMS (C8). SAM-Audio is the first package whose own code is not
    //     under a standard open-source licence. DECIDED: it is declared where C8 always was
    //     (`portCodeLicense: .sam`) and judged by the same gate — no second policy — and it owes a
    //     notice: `SPDXLicense.standardCodeLicenses` / `isStandardCodeLicense` name the licences a
    //     host links on attribution alone, and `LicenseDeclaration.portCodeLicenseLackingNotice` is
    //     non-nil when the port-code licence is outside that set and no `LicenseNotice` names it.
    //     A manifest test asserts nil; the engine logs a `[License]` line and registers (the 1.28.0
    //     stance). Every existing package's port code is in the set: nothing changes for them.
    //   • NOT ADDED: a typed "outputs are watermarked" field. It is an `.informational`
    //     `LicenseNotice` with a nil license (the YuE2 "about the use" slot); one package states it
    //     and no host acts on it. Promote it when a second does.
    //   Additive: new defaulted members and init arguments, two `Stem` constants, one licence.
    //     ⚠️ `AudioSeparationControls.refusal(for:)` gained a defaulted second parameter — source
    //     compatible for callers, not for code taking it as a function reference.
    // 1.63.0 (2026-11-13, additive): THE characterPart CAPABILITY, closing AB-A-0277 (mlx-3d,
    //   HairDeck / AB-P-0012 / AB-T-0481). HairDeck turns one character picture plus the head box —
    //   or a 10,000-point cloud of a hairstyle — into a hair ITEM: card geometry with per-card
    //   colours, chain bones and a `VRMC_springBone` block, placed on a given VRM's head.
    //   • WHY NOT `imageTo3D` with a hair specialty. Three things do not fit and one would mislead:
    //     the head box and the body have no field there and both are needed for a usable result
    //     (C5 keeps them out of `metaData`); its `image` is REQUIRED, and the point-cloud source has
    //     none; and a planner asking "make this picture 3D" would be eligible to receive hair alone —
    //     the `imageRelight` rule (a request must not be silently answered by a different operation).
    //     WHY NOT `meshRig`: that rigs geometry the caller already has.
    //   • `Capability.characterPart` → `CanonicalOutput.mesh`. `CharacterPartRequest {image?,
    //     subjectBox?, pointCloud?, body?, part?, seed?, springBones?, colors?, mode?, metaData}` →
    //     `CharacterPartResponse {mesh, part, fittedToBody}`. Exactly ONE source (`input`,
    //     `shapeProblem`). `subjectBox` is `[x0, y0, x1, y1]` in source pixels — the
    //     `PromptSegmentRequest.box` convention. `body` is the VRM / rigged GLB itself (read only);
    //     nil → the part in the model's own frame.
    //   • DECIDED: the point cloud is a FIELD of the same request, not a `Mode` and not a second
    //     capability. A mode selects output semantics for the same input artifacts (C4); here the
    //     input differs and the output is the same item.
    //   • DECIDED: the body is the FILE, with no typed "few numbers" alternative. Which numbers a
    //     model needs from a body (HairDeck: face width, an anchor, the head bone's rest transform)
    //     is that model's business; a second provider would need others. Promote a typed anchor if
    //     a consumer measures the file round trip as a real cost.
    //   • `CharacterPartControls` as `SurfaceControls.characterPart` (`characterPartControls`),
    //     REQUIRED (`CharacterPartContract.descriptor(controls:)`): `parts` (open
    //     `CharacterPartKind`: hair / garment / accessory; first = default), `inputs`
    //     (image / pointCloud), `features` (subjectBox, bodyFit, springBones, colors),
    //     `requiresSubjectBox`; `declarationProblems`; `refusal(for:)`. The engine refuses before
    //     admission: an undeclared source, box, body or part, a missing required box, a malformed
    //     box, `springBones` / `colors` asked of a surface that emits none, and any request on a
    //     surface with no declaration. Only declared parameters are advertised.
    //   • `PointCloud` artifact (`.ply`, `pointCount?`, `hasNormals`) and
    //     `ParameterSchema.Kind.pointCloud` — the first point-cloud input.
    //   • `Specialty.characterHair`.
    //   • NOT ADDED: `characterPart` in `CancellationConformance.longRunCapabilities`. The first
    //     provider runs in about a second warm; a package with a long run declares a cadence anyway.
    //   Additive: one capability, one artifact, one controls case, one parameter kind, one specialty.
    //     ⚠️ exhaustive switches over `Capability`, `SurfaceControls` and `ParameterSchema.Kind`
    //     need the new case or `@unknown default` (C12).
    // 1.64.0 (2026-11-14, additive): CAMERAS ON imageTo3D, closing AB-A-0284 (mlx-3d, Pixal3D mode
    //   in mlx-trellis2-swift v0.13.0 / AB-T-0485). Pixal3D is TRELLIS.2 with projection-conditioned
    //   flows: it back-projects image features through the camera each view was taken with. v0.13.0
    //   carried the cameras in package metaData (`pixal3dFovDegrees`, `pixal3dCameras`, `pixal3dFrame`).
    //   • DECIDED: typed, not metaData. A camera is not one package's lever — any pose-conditioned
    //     reconstructor takes one, and a host building a turnaround knows its cameras — so under C5 it
    //     is a should-be-canonical parameter. `ImageTo3DRequest.cameras: [ImageTo3DCamera]?` (one per
    //     view, aligned with `[image] + additionalViews`, exactly `viewCount` entries; pose every view
    //     or none) and `.frame: ImageTo3DFrame?` (open tag: `.front` = the object frame, every
    //     package's output and never gated; `.world` = the cameras' frame, needs every view posed).
    //     `ImageTo3DCamera {fovXDegrees?, cameraToWorld?}`: horizontal FOV in (0, 180); a 4×4
    //     camera-to-world, 16 numbers ROW-MAJOR, Z-up world, camera looking down its own −Z with +Y up
    //     (Blender / NeRF / OpenGL camera), bottom row 0 0 0 1, orthonormal rotation with det +1 — a
    //     transposed or reflected matrix is refused by `shapeProblem` rather than reconstructed wrong.
    //   • DECLARATION-GATED, unlike `additionalViews` (which a package may ignore): an ignored camera is
    //     wrong output — the subject at the wrong scale or depth, views back-projected into the wrong
    //     places, a mesh in the object frame where the caller asked for the world frame — and nothing in
    //     the GLB says so. `ImageTo3DControls` as `SurfaceControls.imageTo3D` (`imageTo3DControls`),
    //     OPTIONAL: `features` (fov, pose, worldFrame, cameraReport), `fovXDegreesRange`;
    //     `declarationProblems`; `refusal(for:declared:)`. The engine refuses before admission a
    //     malformed camera list, a field of view, a pose or `.world` the surface does not declare, and
    //     a field of view outside the declared range. A surface with no declaration refuses `cameras`
    //     and `.world` and runs every other request exactly as before.
    //     `ImageTo3DContract.descriptor(…, controls:)` advertises `cameras` / `frame` only when declared.
    //   • `ImageTo3DResponse.camera: ImageTo3DCamera?` — view 0's camera in the RETURNED mesh's frame
    //     (render through it and the mesh lines up with the input) — and `.frame: ImageTo3DFrame?`.
    //     Nil = not reported, every pre-1.64 package; `.cameraReport` declares that a surface fills it.
    //   • DECIDED (no contract change): selecting Pixal3D vs stock TRELLIS.2 is a separate PackageID
    //     lane — its own configuration, manifest provenance and `FootprintConfigured` numbers,
    //     registered with an explicit `id:` — not a `Mode` (modes are resolution tiers, C4) and not a
    //     capability. Same shape as Lucida-on-BiRefNet, FireRed-on-QwenImageEdit, Klein base/distilled.
    //   Additive: pre-1.64 request and response JSON decode (all new fields optional).
    //     ⚠️ exhaustive switches over `SurfaceControls` need the new case or `@unknown default` (C12).
    // 1.65.0 (2026-11-15, additive): SPEECH TIMINGS ON tts, closing AB-A-0289 (mlx-3d, avatar
    //   lip-sync / AB-T-0490; producers in AB-A-0288, mlx-audio). A VRM head lip-syncs to a cloning TTS
    //   and needs to know when each word is spoken. Until now `TTSResponse` carried only `audio` and
    //   `TTSStreamChunk` had no timing field, so no package could return timings through the engine.
    //   • `TTSTimings {words: [TTSWordTiming], phonemes: [TTSPhonemeTiming]?, phonemeAlphabet?}` on
    //     `TTSResponse.timings` and `TTSStreamChunk.timings`. `TTSWordTiming(text, start, duration)`
    //     has the same fields as `STTSegment`. `TTSPhonemeTiming(symbol, start, duration, wordIndex?)`,
    //     where `wordIndex` indexes the response-wide words. `TTSPhonemeAlphabet` is an open tag
    //     (.ipa / .misaki / .espeak / .arpabet). Origin: seconds from the first sample of the response
    //     audio, which on a stream is the first sample of chunk 0, never chunk-relative.
    //     `shapeProblem` checks for finite, non-negative values in spoken order, and refuses phonemes
    //     without an alphabet. `concatenating(_:)` joins chunk timings.
    //   • STREAMING: each timing rides exactly one chunk, the one where it became FINAL. It may
    //     describe audio from earlier chunks (LACI knows a word's end once the next word starts) or
    //     from later ones (an aligner run on a sentence before it plays). The chunks concatenate to
    //     the response's timings exactly. That is the new live validator STR-8,
    //     `StreamingConformance.checkTimingParity`. The 1.25.0 "no timing field" note referred to
    //     run-timing OBSERVABILITY, which still rides `RunProgress`; speech timing is data.
    //   • OPT-IN and DECLARATION-GATED: `TTSRequest.timingDetail: TTSTimingDetail?` (.words /
    //     .phonemes) asks for timings, because a forced-aligner pass costs latency. The surface
    //     declares `TTSControls.timings: TTSTimingDeclaration? {source: .native | .aligned,
    //     phonemeAlphabet?, wordResolution?, streamed}`, and callers route on the derived
    //     `providesWordTimings` / `providesPhonemeTimings`. The engine refuses, before admission,
    //     `timingDetail` on a surface that declares no timings, and `.phonemes` on one without an
    //     alphabet (the `targetDuration` rule). When asked, a declaring package MUST fill
    //     `TTSResponse.timings`. When not asked, it MAY return free timings, but a caller cannot rely
    //     on that. `TTSContract.descriptor` advertises `timingDetail` only when declared.
    //   Additive and source-compatible: every new member is optional or defaulted, and pre-1.65
    //     request, response, chunk and descriptor JSON decodes. No new enum case on an existing type.
    // 1.66.0 (2026-11-15, additive): THE imageLocate CAPABILITY, closing AB-A-0295 (gaea, for MES
    //   `image.locate`, media-engine-spec RFC 0010). A picture + a phrase → where the things it names
    //   are. The first provider, `mlx-locate-swift` v0.1.0 (Qwen3-VL-4B, mlx-image), served
    //   `imageAnalysis` with the boxes as JSON in `text` and the cap in `metaData["count"]`: untyped
    //   output, a C5 lever.
    //   • `Capability.imageLocate` → `CanonicalOutput.structuredText` (ImageLocate.swift).
    //     `ImageLocateRequest {image, prompt, count?, seed?, mode?, metaData}` (count nil → 1;
    //     `shapeProblem`: empty prompt, count < 1) → `ImageLocateResponse {boxes: [ImageLocateBox]}`,
    //     best first, at most count; an EMPTY LIST IS A SUCCESS. `ImageLocateBox {x, y, width,
    //     height, label?, score?}` in SHARES of the upright image from its top-left corner (MES Image
    //     §1.11, MESKit `LocatedBox`), not the pixel corners of `PromptSegmentRequest.box` /
    //     `CharacterPartRequest.subjectBox` — `pixelCorners(width:height:)` converts, so a located
    //     head feeds HairDeck. `shapeProblem`, `clipped`, `overlap` (IoU), `served(_:count:)` (MES's
    //     clip / descending score / cut rule, for packages).
    //   • `ImageLocateControls {maxCount, scores, seeded}` as `SurfaceControls.imageLocate`
    //     (`imageLocateControls`), REQUIRED — MES's `limits.max_count`, `supports.scores`,
    //     `supports.seed`. `declarationProblems`; `refusal(for:)`; `responseProblems(_:for:)` is the
    //     C2 check of a result (shapes, at most count, scores on all boxes or none as declared,
    //     descending score). `ImageLocateContract.descriptor(controls:)` advertises count only when
    //     maxCount > 1 and seed only when seeded.
    //   • Engine-enforced in `checkDeclaredControls` before admission: a surface with no declaration,
    //     an empty prompt, a count below 1 or above maxCount (never silently cut).
    //   • Not added: `imageLocate` in `CancellationConformance.longRunCapabilities` (one image, one
    //     short generation — the `imageAnalysis` reasoning); a Specialty term; a new CanonicalOutput.
    //   Additive. ⚠️ exhaustive switches over `Capability` and `SurfaceControls` need the new case
    //     (C12). Named `ImageLocateBox`, not `LocatedBox`, so `mlx-locate-swift`'s own core type
    //     does not collide in a file importing both.
    // 1.67.0 (2026-11-25, additive): TWO APPLE LICENCES NAMED, closing AB-A-0309 (mlx-video, for
    //   mlx-fastframes-swift, the first package loading Apple research weights). Both were string
    //   literals in that package; the raw values are unchanged, so its manifest JSON is too.
    //   • `SPDXLicense.appleAMLR` (`LicenseRef-Apple-AMLR`), EVAL-ACKNOWLEDGED (AB-D-0259): the
    //     Apple Machine Learning Research Model licence. Research purposes only, non-commercial,
    //     revocable, binds Model Derivatives, no patent grant, deletion on termination. On
    //     `evalAcknowledgedAllowlist` beside `circleStoneNonCommercial`: admitted under
    //     `.permissiveOrAcknowledged`, refused by a `.blocking` `.permissiveOnly` host.
    //   • `SPDXLicense.appleSampleCode` (`LicenseRef-Apple-Sample-Code`), ALLOWLISTED and a
    //     STANDARD CODE LICENCE: Apple's sample-code notice, word for word SPDX's `AML`. Use,
    //     modify and redistribute in source or binary; the notice is owed only on unmodified
    //     redistribution; no endorsement by Apple's name; no patent grant. DECIDED: it joins
    //     `standardCodeLicenses`, so a package whose port code is under it owes no port-code notice
    //     (`portCodeLicenseLackingNotice` is nil), unlike `sam`, whose same-agreement and AUP
    //     clauses a host must be told about.
    //   • BEHAVIOUR CHANGE for one declaration shape: weights `[.apache2, .appleAMLR]` with port
    //     code `.appleSampleCode` was rejected on BOTH layers under `.permissiveOnly` and on both
    //     under `.permissiveOrAcknowledged` (unknown identifiers). It is now rejected on the weight
    //     layer only under `.permissiveOnly` and admitted under `.permissiveOrAcknowledged`.
    //   Additive: two constants, one entry on each of three sets.
    // 1.68.0 (2026-11-25, additive): `Quant.int2`, closing AB-A-0334 (mlx-think, for
    //   mlx-bonsai-llm-swift: Ternary Bonsai 2.5 27B, ternary weights in MLX affine 2-bit slots).
    //   No existing case described it; `int4` misreports its size and class.
    //   • Ranks BELOW `int4` (`precisionRank` -1; every earlier rank keeps its value). So an `int2`
    //     configuration fails a surface whose `quantFloor` is `.int4` or higher, and passes a
    //     surface with no floor or an `.int2` floor. The rank is the storage class: it says
    //     nothing about one checkpoint's quality.
    //   • No engine behaviour beyond the rank. Footprints stay measured (`residentBytes`); the
    //     engine derives nothing from a quant's bit width.
    //   Additive: one enum case. ⚠️ an exhaustive switch over `Quant` needs it (the 1.60.0 note).
    // 1.69.0 (2026-11-29, additive, engine-side): the engine announces its GPU work to the
    //   development fleet's GPU lock (AB-T-0643; the lock and its claim format are AB-D-0307).
    //   • While a run, a stream or a cold package load is in flight, `MLXServeEngine` keeps one
    //     announce claim per process in `/Users/Shared/fleet-gpu/announce/`, reference-counted,
    //     removed when the last one ends. It never creates the folder (absent: nothing written,
    //     one `stat`), never reads or waits on the exclusive claim, and a failed write never
    //     fails or delays a run.
    //   • `MLXServeEngine.init(fleetGPUAnnounce:)` on both initialisers, default `.automatic`;
    //     `FleetGPUAnnounce` (`.automatic` / `.disabled` / `.directory(url)`, `who`);
    //     `engine.fleetGPUAnnounce`; `engine.flushFleetGPUAnnounce()`. Environment:
    //     `MLX_ENGINE_GPU_ANNOUNCE=0` turns `.automatic` off, `FLEET_GPU_DIR` moves the folder.
    //     `.automatic` is off inside a test runner.
    //   • Not announced: idle residents, a `prepare` of a resident package, downloads, external
    //     tenants, live transcription sessions.
    //   No contract TYPE changes in MLXToolKit and nothing a package adopts: a package built
    //   against 1.68.0 is unchanged. docs/architecture.md, "Fleet GPU lock".
    // 1.70.0 (2026-12-01, additive): THE imageVectorize CAPABILITY, closing AB-A-0367 (mlx-think,
    //   for `unlimited-svg-swift`, baidu/Unlimited-SVG, a DeepSeek-OCR fine-tune). A raster picture →
    //   an SVG document. The interim carrier was `imageAnalysis` mode `vectorize` with the SVG in
    //   `text`: a prompt the model ignores (its prompt is fixed by training), no truncation flag, the
    //   cap / temperature / seed in `metaData` (C5), and — because the engine routes a capability to
    //   its default backer without reading `supportedModes` — SVG for "describe this image" on a host
    //   that registered it first.
    //   • `Capability.imageVectorize` → `CanonicalOutput.structuredText` (ImageVectorize.swift; the
    //     SVG's media type is `ImageVectorizeResponse.mediaType`, `image/svg+xml`; no new
    //     CanonicalOutput case). `ImageVectorizeRequest {image, maxTokens?, temperature?, seed?,
    //     mode?, metaData}` — NO prompt (`shapeProblem`: maxTokens < 1, a negative or non-finite
    //     temperature) → `ImageVectorizeResponse {svg, wellFormed, truncated, tokenCount}`. An
    //     ILL-FORMED OR TRUNCATED DOCUMENT IS RETURNED FLAGGED, never thrown. `truncated` = the model
    //     did not finish (the cap, or a package's own loop guard). `wellFormed` = parses as XML with an
    //     `<svg>` root, computed by the contract's own `isWellFormedSVG` (`checked(svg:truncated:
    //     tokenCount:)` builds a response with it).
    //   • `ImageVectorizeControls {maxTokens, defaultMaxTokens, sampling, seeded}` as
    //     `SurfaceControls.imageVectorize` (`imageVectorizeControls`), REQUIRED. `defaultMaxTokens` is
    //     declared apart from the limit so a model that loops does not give every caller its largest
    //     cap. `declarationProblems` (limit ≥ 1, default in 1…limit, seeded ⇒ sampling);
    //     `effectiveMaxTokens(for:)`; `refusal(for:)`; `responseProblems(_:for:)` is the C2 check of a
    //     result (tokenCount within the cap that applied, `wellFormed` agreeing with the check).
    //     `ImageVectorizeContract.descriptor(controls:)` advertises temperature only when sampling and
    //     seed only when seeded.
    //   • Engine-enforced in `checkDeclaredControls` before admission: a surface with no declaration,
    //     a malformed request, maxTokens above the limit (never silently cut), a temperature above 0
    //     on a greedy-only surface (refused, not ignored). A seed on an unseeded surface is ignored.
    //   • `imageVectorize` IS in `CancellationConformance.longRunCapabilities`: the document is the
    //     long part (Unlimited-SVG looped a network diagram to 30k tokens, ~140 s), so a provider
    //     declares a checkpoint cadence.
    //   • Not changed: `imageAnalysis` routing still ignores `supportedModes` (a behaviour change, kept
    //     out of an additive release; a vectorizer leaving imageAnalysis removes the case that hurt).
    //   Additive. ⚠️ exhaustive switches over `Capability` and `SurfaceControls` need the new case
    //     (C12).
    // 1.71.0 (2026-12-12, additive): A GUIDE MESH ON imageTo3D AND A SHARED OBJECT FRAME, closing
    //   AB-A-0403 (mlx-3d, Direct3D-V3 / AB-T-0756; operator decision AB-D-0323: a field on imageTo3D,
    //   not a new capability, and TRELLIS.2 not bundled — the app chains two imageTo3D calls).
    //   Direct3D-V3 (DreamTech, MIT) is a sparse-SDF REFINER: an image AND a rough mesh → a detailed
    //   mesh. Rotation is the one thing it cannot recover: in mlx-3d's oracle (D1) a dress fed in at the
    //   wrong yaw came back with the front lacing on both sides, and no error.
    //   • `ImageTo3DRequest.guideMesh: ImageTo3DGuideMesh?` — `{mesh: Mesh, frame: ImageTo3DFrame}`,
    //     the frame NON-OPTIONAL with no default (never guessed). `shapeProblem` adds: an empty mesh, a
    //     guide in `.front` (each package's own frame — a refiner cannot know its axes), a guide in
    //     `.world` without posed views.
    //   • `ImageTo3DFrame.yUpFront` ("yUpFront") — a SHARED object frame defined by its axes alone:
    //     glTF Y-up, right-handed, the subject's front toward +Z; scale and centre unspecified (the
    //     consumer normalises). `ImageTo3DFrame.shared` / `isShared`. `.front` is unchanged
    //     (package-own); `.world` is unchanged (the Z-up camera world).
    //   • `ImageTo3DControls` grows `guideMesh: ImageTo3DGuideMeshSupport? {frames, required}` (nil ⇒
    //     the surface refuses a guide mesh) and `outputFrames: Set<ImageTo3DFrame>` (the shared frames
    //     the surface returns when `ImageTo3DRequest.frame` asks; TRELLIS.2: `[.yUpFront]`), declared so
    //     a planner can chain producer → refiner before running either. `features` defaults to empty: a
    //     guide-only refiner declares no camera features, and `declarationProblems` flags "nothing is
    //     declared" only when there are no features, no guide mesh and no output frames (it also flags a
    //     guide declaration with no frames, `.front` in either set, `.world` as a guide frame without
    //     `.pose`, `.front`/`.world` in `outputFrames`, and frames the contract does not define).
    //     `returns(_:)`. Codable by hand: pre-1.71 declarations decode, and a camera-only declaration
    //     encodes without the new keys.
    //   • ENGINE-ENFORCED before admission (`checkDeclaredControls`, through the one
    //     `ImageTo3DControls.refusal(for:declared:)`): a guide mesh on a surface that declares none; a
    //     guide mesh in a frame the refiner does not take (never re-oriented by guess); NO guide mesh on
    //     a refiner that declares it `required` (refused here rather than failing inside `run()`); a
    //     shared `frame` the surface does not declare in `outputFrames`. Any other frame is still "not
    //     a frame this contract defines", now naming yUpFront among them.
    //   • `ImageTo3DResponse.frame`: a surface that returned a shared frame reports it, so its mesh is
    //     handed on as a guide in the frame it is actually in; a refiner reports its refined mesh's frame.
    //   • `ImageTo3DContract.descriptor(…, controls:)` advertises `guideMesh` (kind `.mesh`, `required`
    //     following the declaration, the accepted frames named) and the declared shared frames on `frame`.
    //   • Not changed: default routing still ignores declarations (AB-T-0750) — a host chaining a
    //     producer into a refiner routes each call with `package:`; a misrouted request is refused, not run.
    //   Additive: every new field optional; pre-1.71 request, response and declaration JSON decode.
    //     No new enum case anywhere (the guide support is not an `ImageTo3DCameraFeature`).
    // 1.72.0 (2026-12-25, additive): THE motionCapture CAPABILITY, closing AB-A-0439 (mlx-todo, the GEM-X
    //   port; MES RFC 0016, the Motion profile, operator decision AB-D-0354). A video of a person → how
    //   their body moves. The interim carrier was `videoAnalysis` with the prompt `motion.capture`: the
    //   clip as base64 in `text`, the camera's angle in `metaData` (C5), and a refusal for every honest
    //   question about a video on a host that registered it first.
    //   • `Capability.motionCapture` → the new `CanonicalOutput.motion` (MotionCapture.swift).
    //     `Motion {format: .vrma, data, fps, frames, bones}` is a new artifact (Artifacts.swift): a VRM
    //     Animation, spooled like the others; `shapeProblem` reads the file's JSON (a VRM Animation, one
    //     animation, exactly `bones`), never its keys.
    //   • `MotionCaptureRequest {video, start?, end?, subject?, camera?, fieldOfViewDegrees?, mode?,
    //     metaData}`. `MotionCaptureSubject {time?, x, y}` in shares of the upright picture (the
    //     `ImageLocateBox` convention). `MotionCaptureCamera` is an open tag: `still`, `free`.
    //     `shapeProblem`: a stretch that isn't one, a point outside the picture or the stretch, an angle
    //     no lens has, anything past the end of a video that says how long it is.
    //   • `MotionCaptureResponse {motion?, contacts?, span, camera, fieldOfViewDegrees?,
    //     fieldOfViewAssumed, lost, severalPeople, cutFound}`. NOBODY FOUND IS AN ANSWER (`motion` nil),
    //     never a thrown error or a made-up still person. `lost` are the gaps, in seconds of the video.
    //     `MotionContacts {fps, frames, bones, still}`.
    //   • `MotionCaptureControls {maxSeconds, cameras, subject, fieldOfView, fingers, contacts, worldPath,
    //     cuts, deterministic}` as `SurfaceControls.motionCapture` (`motionCaptureControls`), REQUIRED.
    //     `declarationProblems`, `effectiveCamera(for:)`, `refusal(for:)`; `responseProblems(_:for:)` is
    //     the C2 check of a result. `MotionCaptureContract.descriptor(controls:)` advertises only what is
    //     declared.
    //   • Engine-enforced in `checkDeclaredControls` before admission: no declaration, a malformed
    //     request, a stretch over `maxSeconds` (never cut), an undeclared camera, subject or field of
    //     view. A length only the file knows is refused by the package.
    //   • `motionCapture` IS in `CancellationConformance.longRunCapabilities` (~78 s for 60 s of video).
    //   Additive. ⚠️ exhaustive switches over `Capability`, `CanonicalOutput` and `SurfaceControls` need
    //     the new case (C12).
    public static let current = SemanticVersion(major: 1, minor: 72, patch: 0)
}
