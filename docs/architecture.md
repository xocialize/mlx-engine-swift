# Architecture

MLXEngine is a runtime **coordinator**, not an inference engine. Packages do inference; the
engine does the coordination around them.

## What the engine owns

- **Admission & queuing** — requests are admitted against current residency and memory headroom.
- **Execution serialization** — the `InferenceActor` global actor serializes inference onto the
  compute resources; `ModelPackage` lifecycle methods are isolated to it.
- **Memory governance** — a `MemoryGovernor` watermark ladder drives load/evict (see **R-MEM-1**).
  The rules are `MemoryPolicy`'s, in the MLX-free MLXMemoryPolicy product (1.58.0): the engine
  builds a `MemoryState` from its bookkeeping and executes each `AdmissionStep` the policy decides.
  A package declares which `Backend`s it needs (`.metalGPU` / `.coreMLANE` / `.coreMLCPU` /
  `.coreMLGPU`) and the engine gates admission on device eligibility (C10). It does **not** model
  *placement* — where weights physically land is the substrate's call, not the coordinator's.
- **Model residency** — lazy load, cooperative eviction. One model backs N surfaces.
- **Asset sourcing** — since contract 1.24 the **engine executes** first-run materialization:
  `resident()` downloads a `WeightSourcing` configuration's missing sources into the `ModelStore`
  root before `load()` (`WeightMaterializer` — plain URLSession, no hub-client dependency; files
  land flat under `<root>/models--<org>--<name>/`). `SelfMaterializing` opts a package out
  (non-HF hosts, wrappers that fetch internally); those packages keep downloading through their
  own client, pointed at the same root. The engine's executor verifies per-file **size**; deeper
  integrity (xet chunk hashes / ETags) remains a hub client's domain.
  Since contract **1.37.0** the executor is also **interruption-tolerant**: files at or above
  64 MB download as ranged chunks whose completions are recorded in a `<file>.partial.ranges`
  sidecar, so an interrupted transfer resumes at chunk granularity instead of restarting the file,
  and transient faults (dropped connection, timeout, 429/5xx) retry inside the executor on a
  configurable `WeightMaterializer.RetryPolicy` before anything reaches the consumer. On that path
  the **ledger**, not the file's size, is the completeness guard — a preallocated partial is
  byte-identical to a complete file full of zero-holes.
- **Adapters (LoRA)** — since contract **1.53.0** adapters are engine-managed weight sources too.
  A host registers a curated catalog (`registerAdapter(AdapterDescriptor)`, each entry pinned to
  `{repo, revision, file, sha256}`); a request names entries by id; the engine validates them against
  the surface's `AdapterSupport` before admission, fetches each at its **pinned commit** through the
  same executor and token chain into `<root>/adapters/<sha256>/`, checks the **SHA-256** (the one
  place the engine verifies content, because an adapter id is a promise about specific bytes), and
  hands the package `resolvedAdapters`. Adapter bytes and a reference-conditioned adapter's activation
  multiplier are charged to the run's admission reserve. `AdapterFetchPolicy.preparedOnly` plus
  `adapterMaterializationPreview` / `prepareAdapters` is the consent path for a host that must not
  download mid-request.
- **Hub credentials** — one chain, resolved **per request** by `HFTokenStore` (`MLXHubMetadata`):
  the `HF_TOKEN` / `HUGGING_FACE_HUB_TOKEN` environment variables, then the **Keychain**, then the
  `huggingface-cli` token file. Both hub call sites (the metadata listing and the download) share
  it, so a gated repo cannot enumerate under one identity and 401 under another. Inside an App
  Sandbox the Keychain is the *only* working source — no shell environment is inherited and the
  container's home is not where the CLI wrote its token — which is why `MLXEngineUI` ships a
  Hugging Face settings panel. A token buys gated/private access and a per-account rate limit in
  place of the anonymous per-source-IP one; hosts inject their own with
  `MLXServeEngine(hfTokenProvider:)`. A Keychain that cannot be read falls through to the next
  source rather than failing a download that would have worked anonymously, and one that would
  prompt cannot hang it (AB-T-0203). An unsigned CLI's legacy-keychain read raises macOS's access
  prompt for an item another binary created, so that read gets 2 s and then counts as empty; set
  `MLXENGINE_HF_KEYCHAIN=0` to skip the Keychain altogether in CI and scripted runs.
- **Disk governance** — the store's counterpart to memory governance: `WeightSourcing.
  missingWeightSources(storeRoot:)` ships a default probe over that layout,
  `MLXServeEngine.deleteWeights(repo:)` deletes a repo's weights but **refuses while a resident
  package draws on it** (`EngineError.weightsInUse`), and `ModelStore.usage(at:)` sizes a store root
  with link dedup (a snapshot is a tree of links into `blobs/`).
- **License classification** — two layers (weight + port-code), evaluated at registration. Since
  contract 1.28.0 a license outside the policy is **recorded** (`licenseAdvisories`) rather than
  rejected; `licenseEnforcement: .blocking` restores the hard gate. C7/C8 are declaration
  requirements — see `docs/conformance-c0-c13.md`.

## Memory requirements

### R-MEM-1 — Queue-shaped eviction on heavy swap

Residency is **queue-shaped**: paging in a model (`prepare`/`run` → `resident`) MUST first evict
prior **idle** residents (least-recently-used first) until the incoming working set fits the budget,
*before* constructing/loading the new instance. Swapping in a heavy model under pressure MUST
reclaim, not stack — the engine, not the caller, owns this.

- **Account for activation separately from weights (serialized-inference reserve).** A footprint is
  split into **persistent** weights (`QuantFootprint.residentBytes`) and a **transient** activation
  peak (`QuantFootprint.peakActivationBytes`) that is live only during an inference. Because inference
  is serialized on `@InferenceActor`, at most one transient is live at any instant, so admission
  accounts for `Σ persistent(residents) + max(peakActivation)` — reserving a **single** transient, not
  one per model. This admits more safe co-residency than charging weights+activation per model, and is
  the proactive complement to the reactive real-pressure trigger below (ComfyUI's
  `minimum_inference_memory`, made exact for serialized execution). Undeclared transient defaults to 0
  (the real-pressure pass still catches overflow). `MemorySnapshot.transientReserveBytes` exposes the
  reserve; admission rejects a model whose own `persistent + transient` exceeds the whole budget.
- **Declare activation as a function of workload where it is one (contract 1.41.0, AB-A-0069).**
  A scalar `peakActivationBytes` cannot straddle a 4× input range: a full-attention ASR decoder
  grows with session length, a VLM with its visual-token budget, a video generator with
  pixel-frames — and the launch gate (`machineFitAdvisory`) inherits the declaration's error
  exactly. `QuantFootprint.activationScaling` (per quant; `FootprintConfigured
  .activationScalingHint` per lane wins) declares `baseBytes + bytesPerUnit × units` on an open
  `WorkloadAxis` plus the `measuredCeiling` it was measured up to. **The reserve is unchanged** —
  admission still charges the scalar or lane hint, which MUST cover the model at the ceiling
  (FIT-2, `MLXServeConformance.FootprintConformance`; the engine logs a resolved pair that
  violates it and never refuses registration). What changes: `run`/`stream`/`transcribeLive`
  share one `preflight` that refuses a request whose workload (the configuration's
  `WorkloadDeclaring.workloadUnits(for:)`) exceeds the ceiling — `EngineError
  .workloadExceedsDeclaredCeiling`, before weights are touched — and `machineFitAdvisory(_:package:
  workload:)` evaluates the model at a specific job (beyond the ceiling: `fits == false`,
  extrapolation shown; a scalar-only package throws `activationScalingUndeclared` rather than
  answering with a number nobody measured against a workload). A `nil` workload is never refused;
  for an open-ended live session the ceiling is advisory (the engine does not cut an open-ended
  session). A *planned* session is held to it (1.47.0, below).
- **Size the reserve per run (contract 1.42.0, AB-A-0075).** Admission reserves
  `max(scalar, projectedBytes(at: workload))` when the package declares scaling and its
  configuration maps the request — the scalar is the author's REPRESENTATIVE case (what
  registration checks and the idle reserve charges, so a package keeps fitting the machines that
  case fits) and the line is what a longer job reserves, for exactly that job (the in-flight
  transient rides `transientReserve`; a resident package makes headroom under the same eviction
  ladder). A run whose reserve cannot fit even alone is refused before anything is evicted or
  loaded (`workloadExceedsMemoryBudget`). This is why VibeVoice no longer needs a session-envelope
  lane enum to serve 16 GB and 128 GB machines from one declaration.
- **Plan a live session (contract 1.47.0, AB-A-0100).** A session's audio does not exist when it
  opens, so until 1.47.0 its workload was unknowable: no ceiling, no per-run reserve (it rode the
  idle scalar, which VibeVoice's line passes at ~11 min), and no end but the caller's.
  `STTSessionRequest.plannedDuration` (seconds of audio) gives the plane something to act on. A
  package whose configuration maps the plan (`WorkloadDeclaring`) has a plan past its ceiling
  refused before admission, and the session is admitted against the per-run reserve at the plan
  and HOLDS it for its lifetime: the session record rides the serialized reserve the way an
  in-flight run does, so every admission during the session accounts for it. Every planned
  session, mapped or not, is `finish()`ed by the engine when its *accepted* audio reaches the plan.
  That is enforced at `push`, not by watching chunks, so the model never receives a sample past the
  plan: the push that crosses it is accepted up to it, later pushes answer `.ended`, and the final
  chunk is a normal one. `STTLiveHandle.endReason` names the clean end (`.finishedByCaller` /
  `.reachedPlannedDuration`). An open-ended session (nil) is unchanged.
- **Account for GPU memory the engine did not allocate (contract 1.43.0, AB-R-0289 / AB-R-0292).**
  A Metal compositor in the same process (Forge Canvas: ~850 MB persistent layer cache + ~300–500 MB
  per-render staging at 24 MP) was invisible to admission — only R-MEM-1 saw it, as unexplained
  footprint. `registerExternalTenant(id:…)` returns a lock-guarded handle the tenant's host updates
  synchronously; its **persistent** bytes count in residency, its **transient** bytes are **added**
  to the serialized reserve (a tenant is not on `@InferenceActor`, so its render can overlap a
  model's peak — folding it into the max would under-reserve exactly that overlap). An over-budget
  admission asks tenants to shrink **first** (a cache rebuilds in ms, weights in s–min), once each,
  largest first, bounded by `ExternalTenantPolicy.shrinkTimeout`, then re-reads their declarations;
  if the working set still cannot fit beside them with every package evicted it is refused
  (`externalTenantsHoldMemory`) before anything is evicted, else the usual ladder runs.
  `MemorySnapshot.externalBytes` / `.externalTenants` surface it. Tenant bytes are not wired.
- **R-MEM-1 asks tenants first too (contract 1.44.0, AB-A-0093 / AB-R-0299).** Over the
  high-watermark on the real `phys_footprint`, tenants not yet asked in this admission are asked
  for the overage before any idle resident is evicted, and the declared bytes tenants dropped
  during the admission are **credited** against the real reading — Metal returns a freed texture
  to `phys_footprint` only once the command buffer holding it retires (≤ 250 ms), so an immediate
  re-read would evict a model for memory already gone. Eviction runs while
  `real − credited > ceiling`; the credit lasts one admission. No tenant → the pass is unchanged.
  **From 1.45.0 a run on an already-resident package asks too.** With a tenant registered, a run
  under real pressure asks it for the overage even when no admission fires: this is the steady
  state of one model running again and again beside a canvas (AB-A-0093 reply 3). That path
  evicts nothing; idle residents are still reclaimed only at admissions.
  **From 1.46.0 the tenant is told why (AB-A-0097).** A request-form handler receives an
  `ExternalShrinkRequest` (`requestedBytes`, `reason`, `package`): `.admission` for both passes of
  an admission (a cache drop is what lets the model in), `.runUnderRealPressure` for the 1.45.0
  run path (nothing is loading; a cache re-uploaded next frame buys nothing). The bytes-only
  handler is wrapped and unchanged.
- **Wire the accounted working set during runs — and only during runs (HV1, v0.42.0).** The
  engine maps its accounting onto mlx-swift's process-global `WiredMemoryManager`: each resident's
  persistent weights hold a **`.reservation`** ticket (participates in limit computation, never
  elevates the limit alone) and the one in-flight transient around `run()`/`stream()` holds an
  **`.active`** ticket — so while a run is live, MLX's wired limit rises to `Σ persistent + that
  run's transient` (the same split the serialized-inference reserve accounts) and Metal keeps
  weights + activations resident exactly when a page-out would stall a live command buffer; an
  idle engine restores the wired=0 default and residents stay fully pageable. Every computed limit
  clamps to `min(recommendedMaxWorkingSetSize, total − clamp(total/8, 6 GiB…16 GiB))` — the
  allocator **rejects** an apply above the queried working set (`set_wired_limit` throws; the
  engine scopes a log-and-continue MLX error handler around every ticket call so a rejection
  degrades instead of killing the process), and wiring most of RAM is a genuine kernel panic, not
  an OOM kill (NEUROSTREAM-TEARDOWN §3.2: IOGPUMemory.cpp:550 at 83.5% wired,
  `memoryPressure=false`). Admission stays the governor's alone — the engine's
  `WiredMemoryPolicy` never gates `canAdmit`, because a second admission authority could park
  `prepare()` behind capacity the governor already cleared. `WiredLimitConfiguration`
  (`.automatic` default / explicit `.ceiling(bytes:)` / `.disabled`) selects the policy;
  `wiredLimitCeilingBytes` exposes the resolved ceiling. Interaction receipts (pool-cap
  independence, shrink-hysteresis timing, over-ceiling rejection survival, legacy policy-group
  coexistence): `mlxengine-todo/probes/hv1_wired_tickets.out`.
- **Trigger on real cost, not just declared bytes.** Admission headroom MUST reflect *actual*
  resident memory, not solely each package's declared `QuantFootprint.residentBytes`. Declared bytes
  are a **floor**, not a measured cap: a model whose true working set (activations + scratch) exceeds
  its declaration must not silently defeat the headroom check. **Wired (v1):** `makeHeadroom` runs a
  second pass that reads the process's `phys_footprint` (`HostMemory.physFootprint`, injectable for
  tests) and, when it exceeds the governor's high-watermark, evicts idle LRU residents until real
  pressure clears or none remain — so a model whose true working set exceeds its declaration can't
  defeat the check. Bounded: it reclaims only the engine's own idle residents (never the incoming
  model), so external memory pressure can't loop; degrades to declared-byte arithmetic when no host
  reading is available. The `phys_footprint` reading + `underRealPressure` flag are surfaced on
  `MemorySnapshot`.
- **Co-residency is opt-in and pressure-bounded.** Multiple backers of a capability (or of different
  capabilities) MAY be co-resident **only while they genuinely fit**. A caller may hold backers
  co-resident on purpose (the multi-package / `PackageID` path), but that is an explicit override of
  the default swap, and the governor MUST still evict under true pressure. There is no hard
  "one heavy model" rule — fit, measured against real memory, is the arbiter.
- **Mid-run preemption is the last resort, behind idle eviction (V3, wired).** When idle-LRU
  eviction can't make room for a queued contender, the governor may cancel a *running* inference
  and reclaim its residency — see **Run lifecycle** below. A package with a run in flight is
  never an "idle" victim (V3 closed the v1 hazard where a long run's stale LRU tick could get
  its weights unloaded mid-inference).

**Status:** both the eviction *mechanism* (`makeHeadroom` → LRU `evictResident`,
`evictsLRUWhenFull` / `lruKeepsRecentlyUsed`) **and** the real-memory *trigger* are now implemented.
The trigger (the previously-open gap) reads actual `phys_footprint` and evicts idle LRU residents on
real pressure, so two heavy generation models (e.g. Lens-bf16 + Bernini-R) whose declared footprints
sum under budget but stack past the physical ceiling are reclaimed rather than allowed to overrun.
Tests: `realPressureEvictsIdleEvenWhenDeclaredBytesFit` (the trigger fires when declared bytes fit but
real memory is over watermark) and `realPressureKeepsRecentlyUsed` (the pressure-aware companion to
`lruKeepsRecentlyUsed` — eviction is LRU-ordered, recent residents survive). Config-aware footprint
declaration (`QuantConfigured` quant match + `FootprintConfigured` per-mode hint) keeps the *declared*
floor honest so the trigger only fires on genuine activation/scratch overflow.

**The "next layer" landed (V3, run-lifecycle program, 2026-07-09):** mid-run preemption + requeue
of an already-executing model is implemented, on top of the cooperative-cancellation contract the
packages honor (yield between tokens/steps — LTX 2.3 proved the package side: 1.08 s steady-state
preempt latency, one-MLX-eval granularity).

## Run lifecycle — two cancellation lanes (V3)

Full doc: [run-lifecycle.md](run-lifecycle.md). The short form:

- **User cancel** — the sanctioned app seam is *cancelling the `Task` wrapping `engine.run()`*;
  the engine forwards it into the run and the `CancellationError` surfaces to the caller
  unchanged (classify `.cancelled`).
- **Governor preemption** — each run executes in an engine-scoped run-handle task the governor
  can cancel; the handle is marked *preempted* before cancelling, which is how the engine tells
  its own doing from the user lane (both reach the package as the same `CancellationError`).
  The preempted request is **requeued** through normal admission — the caller keeps awaiting and
  gets a genuine response — bounded by `PreemptionPolicy.maxRequeues`
  (`EngineError.preemptionRetryExhausted` past it). Policy (`PreemptionPolicy`): idle eviction
  first; a victim whose V2 `RunPhaseReport` progress reads ≥ `preserveNearlyDoneFraction` is
  waited for, not cancelled; requeued attempts only ever wait (no preemption ping-pong);
  `prepare()` never preempts. Admission bookkeeping is serialized by an engine-internal gate so
  a requeued victim can't race its preemptor's mid-`load()` accounting.
- **Every exit clean** — V1 pool hygiene and the V2 run-monitor clear run on every outcome of
  every attempt. Tests: `RunPreemptionTests`.

### R-MEM-2 — GPU buffer-pool policy (engine ≥ 0.21.0, ENGINE-NEEDS N5)

The governor budgets **weights admission**; it does not constrain MLX's process-global Metal
buffer-recycling pool, which is effectively unbounded by default and never returns memory to the
OS. Interactive consumers (chat: llm + embed + tts per turn, each run with new tensor shapes)
ratchet the pool by GBs per interaction — the MLXCompanion 43 GB "leak" staircase (2026-07-05).
The engine owns the GPU and the budget, so the pool policy lives beside the governor:

- **Default-managed:** `MLXServeEngine.init` applies `GPUCacheConfiguration` — `.automatic`
  (default) resolves to `min(2 GB, 5% of the governor budget)` and writes `MLX.Memory.cacheLimit`
  once, at construction. `.bytes(_)` fixes the cap (`0` disables recycling); `.unmanaged` opts out
  entirely. **Precedence is last-write-wins on the process-global setting**: the engine writes at
  init and never re-asserts, so a host writing later overrides it, and a host that bounded the
  pool *before* constructing the engine gets superseded (pass `.unmanaged` to keep a pre-set value).
- **Best-effort by design:** the first allocator call initializes MLX's Metal device, which can
  fail in processes that can't load the bundled metallib — every package's offline admissibility
  tests construct engines. The concrete cause is the **build system**: MLX's kernels are compiled
  from Cmlx's `.metal` sources into a `default.metallib` in a resource bundle colocated with the
  binary, and only SwiftPM's `swiftbuild` build system (and Xcode) does that compile. Under the
  deprecated `native` one there is no metallib at all, and mlx-swift's *default* error handler
  **aborts the process** rather than throwing. So all engine MLX touches are scoped through
  `MLX.withError`, and a failed cap write stays **pending** instead of aborting. That is not a
  process without a GPU: under `swiftbuild` test runners only the process's FIRST MLX call fails
  (the metallib lookup), every later call works, GPU work runs, and an unapplied cap let the pool
  grow to 23 GB in ForgeCore's live tests (AB-A-0130). So the engine touches MLX once, harmlessly,
  before writing; retries a failed write before the next package load or run (`resident()`);
  reports a cap in `appliedGPUCacheLimitBytes` only once a write lands; has `gpuPoolSnapshot()`
  report MLX's default limit, not the intended cap, while it has not; and logs one `[GPUCache]`
  line if GPU work proceeds without it. A host write that lands after a failed engine write wins
  (last write wins), and the engine stops retrying.
  - Two consequences for test code. **One:** any test that calls MLX directly must scope it the
    same way — an unscoped call takes down the whole xctest process, every later suite included.
    **Two:** `Memory.cacheLimit`'s getter cannot be used to probe availability. mlx-swift's setter
    stores a Swift-side shadow (`Memory._cacheLimit`) *before* calling `mlx_set_cache_limit`, and
    the getter returns that shadow, so a read hands back a value the allocator never applied.
    Probe with a write (`GPUCachePolicyTests.requireMLXAllocator`).
- **Trim hooks:** `trimCaches()` drops the pool on demand (the "after a burst" hook — what
  `MLXEngineTestKit.ValidationRun` does between measurement phases); optional knobs
  `trimAfterEvict` / `trimEveryRuns` (both default off) automate it around the lifecycle.
- **Telemetry:** `gpuPoolSnapshot()` → `GPUPoolSnapshot` (active / cache / peak / effective
  limit) so consumers observe the pool without importing MLX. Reading: `phys_footprint ≈ baseline
  + active + cache`; `cache` saturating at the limit is healthy; `active` climbing across turns is
  a real retention leak no cache limit will fix.

This is the repo's one runtime dependency (`mlx-swift`, scoped to `MLXServeCore` — allocator API
only, still no inference math in the engine). `MLXToolKit` stays dependency-free, so packages'
offline contract builds are unaffected.

#### Where mlx-swift comes from: the leak-fix floor (v0.74.1, AB-A-0249)

> **The 0.32.4 fork is retired; a 0.33.1 fork replaced it (v0.82.1, 2026-11-19, AB-D-0264).**
> mlx-swift-lm 3.33.0 requires mlx-swift 0.33, which carries the leak fix, and v0.82.0 took upstream
> 0.33.0. But upstream 0.33.0's MLX aborts on M5 for head-256 masked prefills ≥ 1024 tokens, and its
> pending fix gives wrong attention for LTX's Gemma 3 (AB-R-1009). So from **v0.82.1** the engine
> takes `https://github.com/xocialize/mlx-swift` `from: "0.33.1"`: upstream 0.33.0 with the
> head-dim-split SDPA routes disabled in the vendored MLX, nothing else. The identity rules below
> still apply: a host whose root names `ml-explore/mlx-swift` gets unpatched 0.33.0, so a host that
> runs Gemma or Qwen 3.5 class models declares the fork URL at its root instead. A graph that still
> caps mlx-swift < 0.33 resolves v0.81.0 or older. The history below explains the first fork.
>
> **v0.82.2 (2026-11-25, AB-A-0332) raises the floor to `from: "0.33.2"`:** 0.33.1 plus upstream's
> GPU pad fix (ml-explore/mlx#4744, in no upstream release yet). Without it, a pad whose output
> passes 2^31 elements loses every value past that offset; a padded conv over more than 262,144
> Qwen-VL patches read its later rows as noise.

Decision: AB-D-0208.

- **The leak.** mlx-swift ≤ 0.32.3's `MLXArray._updateInternal` assigns over the old array
  (`mlx_array_set`, a C++ copy assignment), which skips `~array()` and the sibling-cycle break only
  the destructor does. `Module.update(parameters:)` goes through it, and a freshly built
  `QuantizedLinear`'s weight/scales/biases are unevaluated siblings of one `quantized(...)`, so
  every quantized load leaks 4 scalar Metal buffers per quantized layer. Load-once packages never
  notice; LTX 2.5 reloads its Gemma 4 encoder per run and hit MLX's 499,000-buffer limit after ~379
  runs (AB-T-0429, AB-L-0330). Watch `GPUPoolSnapshot.active` between runs to see it.
- **The fix** is upstream ml-explore/mlx-swift#501, shipped in **0.33.0**. The fleet can't take
  0.33 yet: mlx-swift-lm 3.32.3 (its newest release) and ltx-2-mlx-swift cap mlx-swift < 0.33.0.
- **So from v0.74.1 the engine depends on `https://github.com/xocialize/mlx-swift` `from: "0.32.4"`.**
  That fork's `0.32.4` tag is upstream 0.32.3 plus #501's commit and nothing else. Every version
  the range admits carries the fix: the fork's 0.32.4, or upstream ≥ 0.33.0.
- **Same identity, two URLs.** Both URLs are package identity `mlx-swift`, so a graph holds one.
  A **root** package's declaration always wins. Between transitive declarations SwiftPM keeps
  whichever it meets last, silently, so don't count on the engine's URL winning.
- **What a consumer does:**
  - **Need the fix guaranteed** (anything that reloads a quantized model in one process): require
    `mlx-engine-swift` `from: "0.74.1"`. If the graph caps mlx-swift < 0.33 (mlx-swift-lm 3.32.x,
    ltx-2-mlx-swift), also declare
    `.package(url: "https://github.com/xocialize/mlx-swift", from: "0.32.4")` at the root, in place
    of any root `ml-explore/mlx-swift` line. A root `ml-explore/mlx-swift` line plus a < 0.33 cap
    is unsatisfiable with ≥ 0.74.1, and the resolver says so.
  - **On upstream 0.33+ already:** keep a root `ml-explore/mlx-swift` `from: "0.33.0"`. It wins,
    and it satisfies the floor.
  - **No action:** a graph that can satisfy neither just resolves v0.74.0 or older, as before.
- **Retiring it.** When mlx-swift-lm releases on 0.33, the engine returns to ml-explore's URL with
  `from: "0.33.0"`, and consumers drop their root fork line.

### R-NUM-1 — fp32 numerics: MLX's TF32 default is left on (AB-A-0118, decided 2026-10-07)

- **What MLX does.** `MLX_ENABLE_TF32` defaults to 1 and is read once, at first use (a static in
  `mlx/utils.h`). Where the NAX path exists (M5), fp32 GEMMs run TF32-class: matmul, quantized matmul
  with an fp32 input, SDPA, and the batched GEMM inside `conv2d`'s Winograd path. That path covers 3×3,
  stride 1, groups 1, `C % 32 == O % 32 == 0`, `C + O ≥ 256`, `N·H·W ≥ 4096`, and its F(6,3) output
  transform amplifies the GEMM's error.
- **Measured** (M5 Max, MLX 0.32.0, alternating processes):

  | fp32 | TF32 on (default) | `MLX_ENABLE_TF32=0` |
  |---|---|---|
  | matmul throughput (4096², 3072² shapes) | 36–42 TFLOP/s | 14 TFLOP/s (~2.8× slower) |
  | matmul error vs fp64 (2048³) | 7.7e-4 | 8.1e-7 |
  | Winograd-window conv (1×128×128, 128→128): time | 0.53 ms | 0.56–0.59 ms |
  | Winograd-window conv: error vs the CPU lane | 6.4e-3 | 4.4e-6 |

- **Decision: the engine does not override it.** Production keeps MLX's default; bf16 / fp16 lanes are
  unaffected. The fp32 loss that shows up in production output is the Winograd window, and packages
  fix it locally at a cost they measure, with `MLXExactConv` (`mlx-exact-conv-swift` ≥ 0.1.0): its
  `ExactConv.conv2d` sends a 3×3 conv in the window down mlx's implicit-GEMM path, exact on mlx-swift
  0.31.x and 0.32.x for about +10 %. A process-wide switch would slow every package's fp32 GEMMs
  about 2.8× to fix what that route already fixes. The engine does no inference math, and
  process-global numerics are not its call.
  - *Corrected 2026-10-07.* This first pointed at the 14 image releases of AB-A-0119 (2026-09-25).
    Thirteen of them route through conv3d with kT = 1, which mlx-swift 0.32 splits back into the
    Winograd conv2d (ml-explore/mlx#3785), so on 0.32 they are lossy again (gfpgan's route measured
    1.01e-3 on 0.32.3). A package on mlx-swift 0.32 needs its MLXExactConv release, from the
    2026-10-01 migration (`mlxengine-todo/wave-0.32-approval-batch.md` §B).
- **Opting in is the host's.** Set `MLX_ENABLE_TF32=0` in the launch environment (the scheme, or the
  process's env), never with `setenv` at runtime: MLX reads it once, and the engine's init already
  touches MLX (R-MEM-2), so a later change is ignored silently.
- **Parity lanes.** A GPU lane run with `MLX_ENABLE_TF32=0` is an exact-class fp32 reference (matmul
  8e-7 vs fp64, Winograd conv 4e-6 vs CPU), and can replace CPU-lane gates that need 30–90 GB at
  scale. The CPU lane is not a clean reference there anyway: MLX's CPU fp32 GroupNorm drifts with
  group size (vs float64: 1.2e-6 at 256², 1.1e-5 at 512², 8.2e-5 at 1024² for 128 channels in 32
  groups), while the GPU's stays near 1e-7. Record the lane — GPU with TF32 on or off, or CPU —
  beside every parity number.

## Fleet GPU lock: announcing work in flight (contract 1.69.0, AB-T-0643)

Development sessions on one Mac share one GPU, and a timing or an exact-frame check taken while
another process draws measures both. The fleet's lock (AB-D-0307) is a folder of claim files,
`/Users/Shared/fleet-gpu/`, read by `bridge gpu status` and `bridge gpu run`. The engine takes part
as an **announcer**: it makes its GPU work visible and blocks nobody.

- **What is announced.** A run, a stream, and a cold package load (prewarm and `load()`, whether
  `prepare` or a run's admission started it). One claim per process,
  `announce/<pid>.mlx-engine.json`, reference-counted across every engine and every concurrent run
  in the process: written when the first starts, removed when the last ends, on every exit
  (return, throw, cancel, preemption). The claim follows the version 1 format: `v`, `kind`
  `"announce"`, `pid`, `who` `"mlx-engine"`, `since` (Unix seconds, kept while the claim lives),
  `host`, and a `detail` with the package ids in flight, the process name and the bundle id.
- **What is not.** Idle residents (weights loaded, nothing running). A `prepare` of a package that
  is already resident. The download phase of a load, and `materialize`. External tenants
  (`registerExternalTenant`): the engine knows their bytes, not when they draw, so the host
  announces those. Live transcription sessions: a session can stay open for an hour of silence,
  and its per-buffer compute is not visible to the engine (the host announces a session if it
  matters).
- **Best-effort.** The engine never creates the folder: without `announce/` it writes nothing, at
  the cost of one `stat` each time it goes from idle to busy. A failed write (a sandboxed host, a
  read-only folder) is logged once and never fails or delays a run; the file work happens off the
  engine actor. The engine never reads, takes or waits on the exclusive claim. A crash needs no
  clean-up: the claim dies with its pid.
- **The switch.** `MLXServeEngine(fleetGPUAnnounce:)` takes a `FleetGPUAnnounce`: `.automatic`
  (the default), `.disabled`, or `.directory(url)` for another lock folder. `.automatic` is also
  off when the environment has `MLX_ENGINE_GPU_ANNOUNCE=0`, so a host can turn it off for worker
  processes it starts without rebuilding them, and it follows `FLEET_GPU_DIR` when that is set.
  A host that announces for its workers (Gaea's scheduler) does not need the switch for
  correctness: `bridge gpu status` keys a tenant by the process that draws, so the host's claim
  and the engine's claim from inside the worker show as one tenant.
- **Test runners stay silent.** Under `.automatic` an engine inside an XCTest or swift-testing
  process does not announce: mock runs do no GPU work, and every package's offline tests would
  otherwise show as tenants and turn `gpu_quiet` to `no` for a measurement elsewhere on the Mac. A
  test that does real GPU work wraps itself in `bridge gpu announce` or `bridge gpu run`.
- **Sandboxed hosts** cannot write the folder and stay silent, unless a debug build adds the
  file exception AB-D-0307 names. So `gpu_quiet: yes` means "no announced tenant", not proof.
- **Reading it from a harness.** The claim is written just after the run starts. A harness that
  reads `bridge gpu status` right after starting or ending a run calls
  `engine.flushFleetGPUAnnounce()` first. Between a cold load and the run that follows it the
  claim can be removed and written again, with a new `since`.

## The package abstraction

- `PackageManifest` — the registrable blueprint (license, provenance, requirements, specialty,
  surfaces). Runs the gate; pages no weights.
- `ModelPackage` — the engine-owned model unit: `nonisolated` `manifest` / `init`,
  `@InferenceActor` `load` / `run` / `unload`. Erased dispatch over `any CapabilityRequest`.
- `PackageRegistration` — manifest + a license-gated factory the engine calls to construct.

## Running the engine in a worker process (contracts 1.57.0, 1.58.0)

A host can run each model in a process of its own (Gaea's `.gaeaplugin` workers, AB-A-0206). The
engine still owns the model inside the worker; the host links no MLX and schedules memory across
workers. These seams make that possible without a per-capability codec or a live configuration
object on the host side:

| Need | API | Target |
|---|---|---|
| Memory and weight facts as data, before anything loads | `ResolvedLane(manifest:configuration:budgetBytes:)`, `MLXServeEngine.resolvedLane(for:)` | MLXToolKit / MLXServeCore |
| Download on command, load only when a job needs it | `MLXServeEngine.materialize(package:progress:)` → `MaterializationReport` | MLXServeCore |
| Jobs across the process boundary as JSON plus spool files | `CapabilityRequestEnvelope`, `CapabilityResponseEnvelope`, `ArtifactSpool`, `CapabilityWire` | MLXToolKit |
| Progress relayed to the host | `PreparationMonitor.events()`, `RunMonitor.events()` (Codable events) | MLXToolKit |
| Live inside the host's slice, report back | `MLXServeEngine(workerBudget:)`, `workerMemoryReport()` → `WorkerMemoryReport` | MLXServeCore / MLXToolKit |
| Admit and evict across workers by the engine's rules | `MemoryPolicy` (`nextStep`, `plan` → `AdmissionPlan`, `availableBytes(_:afterEvictingIdleExcept:)`) | MLXMemoryPolicy |

`ResolvedLane`'s numbers are the governor's own: both read the base footprint through
`RequirementsManifest.chosenFootprint(quant:budgetBytes:)`, then apply the `FootprintConfigured`
hints. A `SelfMaterializing` configuration cannot be materialized without `load()`, and
`materialize` says so rather than loading.

**The policy across processes (1.58.0).** `MemoryPolicy` is the governor's ladder with no MLX, no
actor and no clock. A host maps each worker to a `MemoryTenant` (opaque id, declared persistent
bytes, the largest peak transient of what it holds, its measured `phys_footprint`, last use), each
job in flight to a `MemoryRun` on that tenant, and anything it cannot evict to an
`ExternalTenantDeclaration`. Then:

- `plan(_:in:conduct:measuredReading:)` projects a whole admission: the refusal, or the steps in
  order (evict, preempt, await, end a session) and whether they make it fit. `verdict` reduces it
  to fits / evict / preempt / refuse.
- `nextStep(_:in:conduct:)` is one rung at a time; the engine calls it against fresh state between
  steps, since a run can end and a tenant can shrink while it waits.
- `availableBytes(_:afterEvictingIdleExcept:)` is what evicting every idle tenant would free,
  committing nothing, for choosing among a model's lanes before planning.

Two knobs separate the in-process rules from a host's. In-process, an idle resident keeps its peak
transient in the one-max reserve (`.everyResident`), because a resident package may run again
without a new admission. A host that admits every job, one GPU job at a time, uses
`.admittedRunsOnly`: an idle worker is charged its bytes, never its peak, and only the job being
admitted (and any run still in flight) reserves a transient. With `.largerOfDeclaredAndMeasured`, an
idle worker is charged the larger of its declared persistent bytes and its measured footprint; a
busy worker is charged its declared bytes, since its reading includes the activations its run's
reserve already covers.

## Boundary with `mlx-porting`

| Concern | Owner |
|---|---|
| PyTorch→MLX parity, quantization, mlx-community publishing | `mlx-porting` |
| Capability registration, schema, license gate, Model Manager | **mlx-engine** |

Conformance assumes a parity-locked artifact — it does not re-verify numerics.

*The authoritative, detailed spec lives in the `mlx-swift-integration` skill.*
