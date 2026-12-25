# Conformance — C0–C14

The contributor gate. Each item is a reviewable pass/fail; a reviewer points at the C-level,
not an opinion. Most declarative items are made once on the `PackageManifest`.

*(Filename kept at `conformance-c0-c13.md` when C14 landed — it is linked from three other repos'
docs. Rename it only in a pass that fixes those links too.)*

| # | Item |
|---|---|
| C0 | Contract version declared (`manifest.contractVersion`) |
| C1 | Capability registration (≥1 canonical case; each surface independent) |
| C2 | Canonical schema conformance (I/O matches the capability schema + output artifact) |
| C3 | Canonical artifact I/O (`Image`/`Audio`/`Video`, serialized round-trip) |
| C4 | Mode-as-parameter (modes ride the envelope, never separate surfaces) |
| C5 | metaData hygiene (package-specific only; no should-be-canonical params smuggled) |
| C6 | Specialty declaration (governed vocabulary, multi-valued + strength; never a surface) |
| C7 | Weight license **declared** (`manifest.license.weightLicense`) — accurate for the checkpoint |
| C8 | Port-code license **declared** (`manifest.license.portCodeLicense`) — distinct from C7 |
| C9 | PackageConfiguration (init-time, Codable; distinct from request params) |
| C10 | Requirements manifest (footprint per quant, backends, OS, chip floor) |
| C11 | Surface introspectability (each surface publishes a complete, honest `ToolDescriptor`) |
| C12 | Forward-compat discipline (`@unknown default` on capability switches) |
| C13 | Runtime governance cooperation (engine-owned lifecycle; `@InferenceActor`-isolated; cancellation-honoring; cooperatively evictable; no private queue) |
| C14 | Inference mode (the loaded model graph reports `training == false`; a package with no module graph declares the exemption) |

**C11 is scoped to introspectability, not MCP wire compatibility** (decided 2026-07-22; renamed from
"MCPBridge introspection" 2026-07-26 — same number, same criterion, no longer naming a component the
engine does not ship). A surface satisfies C11 by publishing a complete, honest `ToolDescriptor` — a
client can enumerate the tool, its parameters and kinds, and its I/O types from the manifest alone.
`ParameterSchema` is an MCP-*like* subset: no value constraints
(`minimum`/`maximum`/`enum`/`default`), opaque `object`/`array`, and **no declared JSON encoding for
the binary artifact kinds** (`image`/`audio`/`video`/`mesh`). Closing that gap is purely additive and
is done **at integration time, when a real non-LLM tool consumer exists** — so nothing is reserved
for it in the contract. The `llm` surface is unaffected: its structured output and tool-use ride
FoundationModels' `GenerationSchema`, which is full JSON Schema.

**C7/C8 are declaration requirements, not load-time blockers** (changed 2026-07-26, contract 1.28.0).
Both layers must still be declared and accurate — that is what a reviewer checks, and it is the whole
of C7/C8. What changed is the *engine's* response to a license outside its policy: it now **classifies
and reports** instead of refusing. A finding lands on `MLXServeEngine.licenseAdvisories` (repo, layer,
license, policy, plus a one-line `summary`) and is logged, exactly as an unregistered `Specialty` is
under C6.

**C7 and the screen-side notice** (added 2026-10-24, contract 1.56.0, AB-A-0202). Some licenses oblige
the UI of a product using the weights to show a string — MiniMax-Music3 §3.1 ("MiniMax-Music3"). That
duty is the package's to DECLARE and the host's to HONOR: the package carries the string as a
`.required` `LicenseNotice` in `manifest.license.notices`, `SPDXLicense.requiredDisplayText` names the
exact string such a license obliges, and `LicenseDeclaration.missingRequiredDisplayNotices` is empty for
a conformant declaration (assert it in the manifest test). The engine logs a `[License]` line per
missing one at registration and still registers the package — a declaration gap, judged at review like
the rest of C7. `.informational` notices (a non-commercial clause, a rights caveat, a hosted-service
duty) are what a user should read before choosing the package; a host may fold them behind a
disclosure, never the `.required` ones.

**C8 when the port code is not under a standard open-source licence** (added 2026-11-11, contract
1.62.0, AB-A-0268). A Swift translation of upstream code released under custom terms is a derivative
of it and ships under those terms — SAM-Audio's package is under Meta's SAM License, like its weights.
Declare that licence in `portCodeLicense`; the same policy judges it as judges the weights. Because a
port-code licence binds whoever LINKS the package (the terms are compiled into the host's binary), the
manifest also carries a `LicenseNotice` whose `license` is the port-code licence, saying what a host
owes — for the SAM License: redistribution only under the same agreement with a copy of it, and the
prohibited end uses. `SPDXLicense.standardCodeLicenses` (MIT, Apache-2.0, BSD-2/3, ISC, Unlicense and, since contract
1.67.0, Apple's sample-code licence `LicenseRef-Apple-Sample-Code`) is
the set that needs no such notice, and `LicenseDeclaration.portCodeLicenseLackingNotice` is nil for a
conformant declaration (assert it in the manifest test). The engine logs a `[License]` line when it is
not and still registers the package. A fact about the OUTPUT rather than a licence — "every output
carries an AudioSeal watermark" — is an `.informational` notice with no `license`.

Why: the gate existed to stop early, careless mistakes while the fleet was small and it was still
being learned which model licenses are shippable. That job is done — every entry on
`permissiveAllowlist` now carries a written, reviewed rationale — and a blocker converts a
*documentation* problem into a *runtime* failure inside the package everything else depends on.
Diligence isn't relaxed; its enforcement point moves to review, where the judgment actually happens.

Advisories are deliberately **user-facing**, not merely diagnostic: "these weights are
non-commercial" belongs in a model list, not in a thrown error. A host that genuinely must not load
non-permissive weights — a commercial distribution, or a CI job asserting the fleet stays clean —
passes `licenseEnforcement: .blocking` to `MLXServeEngine.init` and gets the pre-1.28.0 behavior
exactly, including naming which layer failed. `LicensePolicy` is unchanged (`.permissiveOnly` is
still the default *classifier*), so nothing that switched over it breaks.

**Tool-protocol exposure is out of scope for the engine** (decided 2026-07-26). An MCP bridge is an
**external utility app** that consumes MLXEngine, not an engine component: it enumerates surfaces
through `MLXServeEngine.registeredCapabilities` → `packages(for:)` → `manifest(for:)` → `surfaces`
and invokes them through `run(_:package:)`. Everything that seam needs is already public and
`Codable`, so the bridge owns its own wire format and version cadence, and the engine stays
protocol-agnostic with no MCP dependency. C11 is what makes such a client *possible* — it does not
promise the engine will be one.

C13's "runs only in the serialization domain / no private queue" is **compiler-enforced** by
`ModelPackage`'s `@InferenceActor` isolation; its eviction/cancellation behavior needs runtime
testing. "Cooperatively evictable" is refined by **R-MEM-1** (architecture.md): a package is
evictable iff `unload()` releases its full working set *and* the engine's admission-time,
pressure-aware eviction can reclaim it before the next heavy load — so heavy models swap (queue-shaped)
rather than stack. R-MEM-1's eviction *trigger* (declared bytes vs. real pressure) is now wired — the
admission path reads actual `phys_footprint` — and **mid-run preemption + requeue landed too**
(run-lifecycle program V3, engine 0.26.0: user cancel = cancel the `Task` wrapping `engine.run()`,
surfaces `CancellationError` → classify `.cancelled`; governor preemption requeues — see
`docs/run-lifecycle.md`). The cancellation-honoring half of C13 has an **executable adjunct**: the
**CAN gate** (`MLXServeConformance.CancellationConformance`, CAN-1..3, offline) — the same
relationship the MAT gate has to `WeightSourcing`. CAN-1: a pre-cancelled `run()` surfaces
`CancellationError` (entry checkpoint first, before validation). CAN-2: the outcome is
cancelled-not-failed in the capability's canonical shape (the error rethrown unwrapped, or
`FinishReason.cancelled` on a partial response). CAN-3: a manifest that implies long runs
(video/audio generation, or ≥ 2 GB declared peak activation) declares its checkpoint cadence
(per step / chunk / token / frame / layer, per `RunPhase`; per-step `RunProgress` reporting is
accepted evidence). The live counterpart is `MLXEngineTestKit.CancellationBench` (the `[CAN]`
timed cancel-latency probe; Xcode-app harness only).

**C14 — inference mode** (added 2026-07-25, contract 1.27.0). `MLXNN.Module.training` defaults to
**`true`**. In that state `BatchNorm.callAsFunction` normalizes by the *current batch's* statistics
and **overwrites** the checkpoint's `running_mean`/`running_var` on every forward
(mlx-swift `Source/MLXNN/Normalization.swift`) — so inference runs on per-input statistics, the
trained statistics are never read, and repeated calls on one loaded instance drift. `Dropout` is the
same hazard class and is **not** identity-safe: it short-circuits only at `p == 0` or `!training`,
so a port carrying its upstream `p` randomly zeroes activations at inference. Norms without running
statistics (`LayerNorm`, `RMSNorm`, `GroupNorm`) never read `training` and are unaffected.

Neither failure is visible to eyeball validation, and none of C0–C13 asked. The motivating defect
(mlx-birefnet-swift, 2026-07-25): the matte still *looked* like a matte while the PROD fast tier
over-segmented by 68 % (foreground fraction 0.42 vs the PyTorch oracle's 0.25) and end-to-end logits
cosine against the oracle was **0.264**; one `model.train(false)` at the pipeline construction choke
point took it to **0.99999**.

C14 has an **executable adjunct**, the **INF gate**
(`MLXServeConformance.InferenceModeConformance`):
- **INF-1 inference mode** — every `Module` reachable from the package's **loaded** graph reports
  `training == false`. Any module in training mode fails, inert ones included: `train(_:)` is
  recursive, so a stray `Linear` proves the call never covered that subtree. An *empty* graph fails
  too, so "I ran the gate before `load()`" cannot read as a pass.
- **INF-2 posture declaration** — a package with no module graph (a functional port whose norms read
  `running_mean`/`running_var` straight out of the weight dict — DDColor, LaMa, EdgeTAM, the FLUX.2
  VAE — or a non-MLX package) declares `.notApplicable(reason:)`. The exemption is falsifiable: it
  fails if the walk observed modules anyway.

Because INF-1 needs the loaded graph, this gate is **not weight-free** — unlike MAT and CAN-1 it runs
in the package's live gate lane (post-`load()`), where STR-4..7 run. The package conforms to
`InferenceModeInspectable` in one line (only it knows where its models live), using the shared
`Module` walk from the **`MLXServeConformanceNN`** product — split out so `MLXServeConformance`
stays MLX-free for `mlx-audio-polish-swift` (the non-MLX capability seam) and for functional ports.

**Presence of inference mode on the real graph is the criterion.** Not output plausibility — a port
can look fine purely because its weights make batch statistics ≈ running statistics, which is luck.
And not the presence of `.train(false)` in source — the call may sit on a path this configuration
never takes.

The live counterpart is **INF-3 idempotence** (`MLXEngineTestKit.InferenceModeBench`, the `[INF]`
line): two `run()` calls on ONE loaded instance must produce identical output. INF-3 catches the
failure *class* rather than the known mechanism — statistic drift, live `Dropout`, and anything
training-mode-sensitive not yet met — and is what would have caught BiRefNet without anyone knowing
`BatchNorm` was the mechanism.

**C2 / C5 on `motionCapture`** (added 2026-12-25, contract 1.72.0, AB-A-0439). A package that turns a
video of a person into the motion of their body registers under `motionCapture`, not `videoAnalysis` with
the clip in the answer text, nor `characterAnimation` (that returns pixels). The clip is
`MotionCaptureResponse.motion`, a `Motion` (VRM Animation, `CanonicalOutput.motion`); the stretch, the
person, the camera's behaviour and its angle are `start` / `end` / `subject` / `camera` /
`fieldOfViewDegrees` — any of them in `metaData` fails C5. The surface is built with
`MotionCaptureContract.descriptor(controls:)`; the declaration is required, and a manifest test asserts
`declarationProblems` is empty. The engine refuses, before admission, a surface with no declaration, a
malformed request, a stretch over `maxSeconds` (never cut), and a camera, subject or field of view the
surface doesn't declare; a length that only the file knows is the package's to refuse. **Nobody found is
a success with `motion` nil** — the package must not throw, nor make up a still person — and a person lost
for part of the span is a success with `lost` set. C2 for a result is
`MotionCaptureControls.responseProblems(_:for:)` empty. A bone the model doesn't read is left out of the
file; `fingers` false means no finger bone at all. `motionCapture` is a long-run capability
(`CancellationConformance.longRunCapabilities`), so the package declares a checkpoint cadence.

**C2 / C5 on `imageVectorize`** (added 2026-12-01, contract 1.70.0, AB-A-0367). A package that draws
a raster picture as an SVG document registers under `imageVectorize`, not `imageAnalysis` with the SVG
in the answer text: the document is `ImageVectorizeResponse.svg` (`image/svg+xml`), and the cap, the
sampling temperature and the seed are `ImageVectorizeRequest.maxTokens` / `.temperature` / `.seed` —
putting any of them in `metaData` fails C5. There is no prompt. The surface is built with
`ImageVectorizeContract.descriptor(controls:)`; the declaration (`maxTokens`, `defaultMaxTokens`,
`sampling`, `seeded`) is required, and a manifest test asserts `declarationProblems` is empty. The
engine refuses, before admission, a surface with no declaration, a cap below 1 or above `maxTokens`
(never silently cut), a negative or non-finite temperature, and a temperature above 0 on a surface
that does not sample; a seed on an unseeded surface is ignored. **An ill-formed or truncated document
is a success, flagged** — the package must not throw on a missing `</svg>`: `truncated` says the model
did not finish (the cap or the package's own loop guard), and `wellFormed` is the contract's own check
(build the response with `ImageVectorizeResponse.checked(svg:truncated:tokenCount:)`). C2 for a result
is `ImageVectorizeControls.responseProblems(_:for:)` empty: `tokenCount` within the cap that applied,
`wellFormed` agreeing with `isWellFormedSVG`. `imageVectorize` is a long-run capability
(`CancellationConformance.longRunCapabilities`), so the package declares a checkpoint cadence.

**C2 / C5 on `imageLocate`** (added 2026-11-15, contract 1.66.0, AB-A-0295). A package that finds
where the things a phrase names are in a picture registers under `imageLocate`, not `imageAnalysis`
with boxes as JSON in the answer text: the boxes are `ImageLocateResponse.boxes` (`ImageLocateBox`,
shares of the upright image from its top-left corner, optional `label` and `score`), and the cap is
`ImageLocateRequest.count` — putting it in `metaData` fails C5. The surface is built with
`ImageLocateContract.descriptor(controls:)`; the declaration (`maxCount`, `scores`, `seeded`) is
required, and a manifest test asserts `declarationProblems` is empty. The engine refuses, before
admission, a surface with no declaration, an empty prompt, and a count below 1 or above `maxCount`
(never silently cut). C2 for a result is `ImageLocateControls.responseProblems(_:for:)` empty: every
box inside the image with some area, at most `count`, scores on every box or on none as declared,
descending score. **An empty list is a success** — a package must not return a box it does not
believe in to avoid one. `ImageLocateBox.served(_:count:)` applies MES's clip / order / cut rule.

**C2 / C5 on `tts` speech timings** (added 2026-11-15, contract 1.65.0, AB-A-0289). A TTS package that
can say when each word is spoken declares `TTSControls(timings: TTSTimingDeclaration(source:
phonemeAlphabet:wordResolution:streamed:))` through `TTSContract.descriptor(…, controls:)`. `source` is
`.native` (duration predictor, native word starts, an attention reading-position probe) or `.aligned` (a
forced aligner after synthesis). `wordResolution` is the grid, not a measured accuracy; accuracy against
real onsets belongs in the package's receipts. When the request sets `timingDetail`, the package returns
`TTSResponse.timings`: `TTSWordTiming(text, start, duration)` in seconds from the first sample of the
response audio, in spoken order, plus phonemes in the declared alphabet when `.phonemes` was asked. Word
or phoneme timings in `metaData` fail C5. A package that declares `streamed: true` puts each timing on the
chunk where it became final, using the same origin, never chunk-relative. Its live CLI lane runs **STR-8**
(`StreamingConformance.checkTimingParity(chunks:aggregated:asked:)`): the chunk timings concatenate to the
response's timings exactly, every timing passes `TTSTimings.shapeProblem`, and asked timings are present.
The engine refuses `timingDetail` on an undeclared surface before admission, so a package with no
declaration never sees it. Timings a package gets for free may come back unasked.

**C2 / C5 on `imageTo3D` cameras** (added 2026-11-14, contract 1.64.0, AB-A-0284). A package that
reconstructs through the camera each view was taken with (Pixal3D first) reads
`ImageTo3DRequest.cameras` — one `ImageTo3DCamera {fovXDegrees?, cameraToWorld?}` per view, aligned with
`[image] + additionalViews`; 4×4 camera-to-world ROW-MAJOR, Z-up world, camera looking down its own −Z
with +Y up — and `.frame` (`front` = its own object frame, `world` = the cameras' frame). A field of
view, a pose or an output frame in `metaData` fails C5; package-private `metaData` keys from before
1.64 may stay as a fallback for older hosts, but the typed fields win when both are present. The surface
declares `ImageTo3DControls` through `ImageTo3DContract.descriptor(…, controls:)` and a manifest test
asserts `declarationProblems` is empty; the engine refuses, before admission, a malformed camera list,
a field of view, a pose or `world` the surface does not declare, and a field of view outside the declared
range. A surface with no declaration runs every other request as before. C2: when the surface declares
`cameraReport`, `ImageTo3DResponse.camera` is view 0's camera in the RETURNED mesh's frame and `.frame`
names that frame. Selecting a projection-conditioned variant of an existing model is a separate
PackageID lane with its own manifest and footprint — not a `Mode` (C4: modes on imageTo3D are
resolution tiers).

**C2 / C5 on the `imageTo3D` guide mesh** (added 2026-12-12, contract 1.71.0, AB-A-0403). A package that
REFINES a rough mesh guided by the image (Direct3D-V3 first) reads `ImageTo3DRequest.guideMesh` —
`ImageTo3DGuideMesh {mesh, frame}`, the frame always given — and declares
`ImageTo3DControls.guideMesh = ImageTo3DGuideMeshSupport(frames:required:)`: the frames it takes the
mesh in (normally `[.yUpFront]`: glTF Y-up, right-handed, subject front toward +Z, scale and centre
unspecified) and whether it needs one. A guide mesh or its frame in `metaData` fails C5. A refiner never
re-orients a guide mesh by guess: rotation is the one thing it cannot recover. A guide-only refiner
declares no camera features and `declarationProblems` is still empty. A package that can return a shared
frame on request (TRELLIS.2 with `.yUpFront`) declares it in `outputFrames` and reads `request.frame` —
not a configuration flag or a `metaData` key. The engine refuses, before admission, a guide mesh on a
surface that declares none, a guide mesh in a frame the surface does not take, a request with no guide
mesh on a surface that declares it required, and a shared `frame` not in `outputFrames`. C2: a surface
that returns a shared frame reports it in `ImageTo3DResponse.frame`, and a refiner reports the frame its
refined mesh is in.

**C2 / C5 on `characterPart`** (added 2026-11-13, contract 1.63.0, AB-A-0277). A package that makes a
body-fitted part of a character (hair, a garment, an accessory) registers under `characterPart`, not
`imageTo3D` with a specialty: the box the part is read from and the body it goes on are typed fields
(`CharacterPartRequest.subjectBox`, `.body`), and putting either in `metaData` fails C5. The surface is
built with `CharacterPartContract.descriptor(controls:)` — the declaration is required, and a manifest
test asserts `CharacterPartControls.declarationProblems` is empty. The engine refuses, before
admission, a source the surface does not read, a box or body it does not declare, a missing required
box, and any request on a surface with no declaration; a package driven directly calls
`CharacterPartControls.refusal(for:)` for the same words. C2: the response's `mesh` is the part alone
as a GLB (an item, not an avatar), `fittedToBody` is true exactly when a body was given and used, and
`part` names what was made.

**C5 and typed adapters — the ADP gate** (added 2026-10-19, contract 1.53.0, AB-A-0189). Adapters
(LoRA) left `metaData`: under C5 they are now a should-be-canonical parameter, so a package that takes
adapters declares `ToolDescriptor.adapters` (`AdapterSupport`: base model, key dialects, kinds, how many,
the strength range, base quants, per-request or load-time binding) and reads
`request.resolvedAdapters` — verified local files the engine fetched at a pinned revision and checked
against the catalog's SHA-256 — instead of a `metaData` dialect and its own download. The engine refuses
an undeclared or non-fitting adapter before admission, as it does every declared control.

The **ADP gate** (`MLXServeConformance.AdapterConformance`, offline, declarations only):
- **ADP-1 coherent** — every `AdapterSupport` is well-formed and sits on a capability that carries
  adapters (`textToImage`, `imageEdit`, `textToVideo`, `videoEdit`).
- **ADP-2 advertised** — a surface offers the `adapters` parameter exactly when it declares support
  (`declaring(adapters:)` does both).
- **ADP-3 bindable** — a `.loadTime` surface's configuration adopts `AdapterConfigured`, so the engine
  can rebuild the package with the requested set.
- **ADP-4 catalog** — every adapter the package ships or recommends validates (a 40-character commit
  revision, a 64-hex digest, slots and a footprint for a reference-conditioned adapter) and fits at
  least one declared surface.

A package with no adapter declarations and no catalog passes with a single ADP-0 line.

*The authoritative checklist (pass/fail criteria, failure modes) lives in the `mlx-swift-integration` skill.*

---

## Handoff — the MAT and CAN gates are only summarized in this docs set

> **TODO (noted 2026-07-09, post engine v0.24.0 / contract 1.17.0).** Since v0.19.0 the C0–C13
> checklist has an **executable adjunct**: the **MAT gate** (MAT-1..5, offline) — every package's
> own test suite proves its first-run weight-materialization declarations via
> `MLXServeConformance.MaterializationConformance.check(…)`. v0.24.0 extended its vocabulary so
> **bundled-weights** packages (checkpoints vendored in the SPM bundle, nothing to download) are
> first-class: network sources must be *missing* on a fresh machine, bundled sources must be
> *present*. Contract 1.24 then flipped the EXECUTION side: the engine now downloads the missing
> sources itself before `load()` (`SelfMaterializing` opts a package out) — the declarations the
> gate checks are unchanged. None of that is written up in this shipped `docs/` set yet.
>
> Until someone gives these placeholder docs a pass, the ground truth is:
> - `Sources/MLXToolKit/WeightSources.swift` + `Sources/MLXToolKit/BundledWeightSources.swift`
>   (the `WeightSourcing` / `BundledWeightSourcing` declarations)
> - `Sources/MLXServeConformance/MaterializationConformance.swift` (the gate itself, MAT-1..5)
> - `EngineeringDocs/MLXEngineDocs/conformance.md` → MAT-gate section (internal write-up)
> - the `mlx-swift-integration` skill, `references/porting-conformance.md` §4 (package-author
>   requirements; reference implementations: MLXLTX2 = network, mlx-realesrgan-swift = bundled)
>
> The **CAN gate** (engine ≥ 0.27.0, summarized above) has the same shape: ground truth is
> `Sources/MLXServeConformance/CancellationConformance.swift` (CAN-1..3),
> `Sources/MLXEngineTestKit/CancellationRun.swift` (the live `[CAN]` bench),
> `EngineeringDocs/MLXEngineDocs/conformance.md` → CAN-gate section, and the
> `mlx-swift-integration` skill's cancellation-conformance section.
>
> When writing the public section: cover the four package-author requirements (declare / execute
> with `WeightDownloadProgress` / prove offline / prewarm the store view), the explicit-directory
> escape hatch (never touches the network), and the bundled-vs-network fresh-machine semantics.
