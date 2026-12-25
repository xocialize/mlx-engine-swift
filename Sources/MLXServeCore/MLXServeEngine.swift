import Foundation
import MLX
import MLXHubMetadata
import MLXMemoryPolicy
import MLXToolKit

/// Errors the coordinator raises around admission and routing.
public enum EngineError: Error, Sendable, Equatable {
    /// No registered package backs the requested capability.
    case noPackage(Capability)
    /// The capability is registered, but not by the requested package id.
    case unknownPackage(Capability, PackageID)
    /// The two-layer license gate rejected the package (names the failing layer).
    case licenseRejected(LicenseGateResult)
    /// The device can't run the package (C10): names the failing dimension.
    case ineligible(DeviceEligibility)
    /// The package's resident footprint exceeds the whole memory budget — it can't fit even alone.
    case exceedsMemoryBudget(required: UInt64, budget: UInt64)
    /// The request was governor-preempted more times than `PreemptionPolicy.maxRequeues`
    /// tolerates. `requeues` counts the preemptions suffered. The clear-error degradation of
    /// the requeue loop (V3) — the caller sees this, never a `CancellationError` it didn't cause.
    case preemptionRetryExhausted(requeues: Int)
    /// `deleteWeights(repo:)` refused: a **resident** package is loaded from that repo (MS-4).
    /// Evict it first. Registered-but-not-resident is deletable by design — the weights
    /// re-materialize on the next prepare.
    case weightsInUse(repo: String, packageID: PackageID)
    /// The store's volume can't hold what this package still has to download (MS-3): refused
    /// **before** materialization rather than failing mid-write, gigabytes in. Only raised when a
    /// size preview was actually obtainable — an unreachable hub never blocks a load.
    case insufficientDisk(required: UInt64, free: UInt64)
    /// `stream()` resolved to a package that doesn't conform to `StreamEmitting` (1.25.0).
    /// Use `run()` for batch-only packages; check `ToolDescriptor.streaming` before offering
    /// a streaming UI.
    case streamingUnsupported(PackageID)
    /// The governor preempted an in-flight STREAM (1.25.0). Streams are non-requeueable — once
    /// chunks are delivered a from-scratch requeue would replay audio — so preemption surfaces
    /// as this caller-distinguishable failure, never a `CancellationError` the caller didn't
    /// cause (the V3 invariant, preserved). Retryable: re-issue the stream.
    case streamPreempted(PackageID)
    /// `transcribeLive()` resolved to a package that does not offer live transcription (1.39.0):
    /// either no `stt` surface declares `STTControls.liveDiscipline`, or the type does not
    /// conform to `LiveTranscribing`. Use `run(STTRequest)` for one-shot transcription, and check
    /// `sttControls?.liveDiscipline` before offering a dictation UI.
    case liveTranscriptionUnsupported(PackageID)
    /// The governor ended an in-flight live SESSION to reclaim its residency (1.39.0). Sessions
    /// are non-requeueable for the same reason streams are — the audio is gone and cannot be
    /// replayed — so preemption surfaces as this caller-distinguishable failure rather than a
    /// `CancellationError` the caller did not cause. Retryable only in the sense that a new
    /// session can be opened; the audio already spoken is lost.
    ///
    /// Live sessions are the governor's LAST resort, after idle residents and after in-flight
    /// batch runs (which requeue and lose nothing).
    case livePreempted(PackageID)
    /// A live session went `LiveSessionPolicy.idleTimeout` without a `push` and the engine ended
    /// it (1.39.0). The handle was almost certainly dropped without `finish()`/`cancel()`; a
    /// session holds residency for its whole lifetime, so it cannot be left open on the chance
    /// that audio resumes.
    case liveSessionIdle(PackageID)
    /// `machineFitAdvisory(_:package:workload:)` was asked on a package whose resolved footprint
    /// declares no `ActivationScaling` (1.41.0). A throw, deliberately, rather than the scalar
    /// answer: a workload the engine could not evaluate reading back as "fits" is the false
    /// green the harness lesson exists to prevent. Catch it and fall back to the scalar form
    /// `machineFitAdvisory(_:package:)` when a package may or may not declare scaling.
    case activationScalingUndeclared(PackageID)
    /// The request's workload exceeds the ceiling its package's activation declaration was
    /// measured at (1.41.0, AB-A-0069) — refused BEFORE admission, before weights are touched.
    /// Past `ceiling` the declared model is an extrapolation and the reserve admission holds was
    /// never sized for it; a caller cannot raise an input past what the declaration was measured
    /// at and be admitted against a number that no longer applies. Shorten the workload
    /// (segment the audio, lower the budget, reduce the geometry, plan a shorter live session —
    /// `STTSessionRequest.plannedDuration`, 1.47.0) or choose a package whose declaration covers
    /// it. `requested` and `ceiling` are in units of `axis`.
    case workloadExceedsDeclaredCeiling(package: PackageID, axis: WorkloadAxis,
                                        requested: Double, ceiling: Double)
    /// THIS run's reserve does not fit the budget even alone (1.42.0, AB-A-0075). Admission sizes
    /// the transient per run — `max(scalar, projectedBytes(at: workload))` — so a package whose
    /// representative case fits can still be handed a workload that does not: `required` is the
    /// package's persistent weights plus that per-run reserve, against `budget`. Nothing was
    /// evicted and nothing loaded. Shorten the workload, or run it on a machine with the room —
    /// the ceiling is not the problem (a beyond-ceiling workload is
    /// `workloadExceedsDeclaredCeiling`). `requested` is in units of `axis`. A planned live
    /// session (1.47.0) is refused with this too, when its reserve at the plan cannot fit.
    case workloadExceedsMemoryBudget(package: PackageID, axis: WorkloadAxis, requested: Double,
                                     required: UInt64, budget: UInt64)
    /// The working set fits the budget on its own, but not beside what EXTERNAL tenants declare
    /// (contract 1.43.0) — even after they were asked to shrink, and even with every package
    /// evicted. `required` is the package's persistent weights plus the transient this admission
    /// reserves; `external` is the tenants' declared total at refusal (persistent + transient).
    /// Refused BEFORE anything was evicted or loaded. Distinct from `exceedsMemoryBudget`: the
    /// machine can run this package — releasing the tenant's memory (closing a document,
    /// dropping a cache) is the fix, not a smaller model.
    case externalTenantsHoldMemory(required: UInt64, external: UInt64, budget: UInt64)
    /// `registerAdapter` refused a catalog entry (contract 1.53.0): `problems` lists everything
    /// `AdapterDescriptor.validationProblems` found — an unpinned revision, a malformed digest, a
    /// reference-conditioned adapter with no slots or no footprint.
    case invalidAdapter(id: String, problems: [String])
    /// A run named an adapter that is not on disk, and the engine's `AdapterFetchPolicy` is
    /// `.preparedOnly` (contract 1.53.0). Preview it, ask, then `prepareAdapters([id])`.
    case adapterNotMaterialized(id: String)
    /// The downloaded adapter file's SHA-256 is not the catalog's (contract 1.53.0). The file was
    /// deleted; nothing ran. The catalog entry or the repo is wrong — retrying fetches the same
    /// bytes.
    case adapterDigestMismatch(id: String, expected: String, actual: String)
    /// An adapter was needed but the engine has no models root to keep it in (contract 1.53.0) —
    /// adapters are engine-managed only. Call `useModelStore(_:)` first.
    case adapterStoreUnset(id: String)
    /// No package is registered under this id (contract 1.57.0) — the id-addressed entry points
    /// (`materialize(package:)`, `resolvedLane(for:)`) name it rather than a capability.
    case packageNotRegistered(PackageID)
    /// `materialize(package:)` cannot fetch this package's weights without loading it (contract
    /// 1.57.0): its configuration is `SelfMaterializing` (the package downloads inside `load()`),
    /// declares no `WeightSourcing`, or the engine has no model store, or the configuration still
    /// reports a source missing after the download. `reason` says which. `prepare` still works.
    case materializationUnavailable(PackageID, reason: String)
}

/// Engine-side identity for a registered package — lets several packages back the SAME
/// capability ("modularity on top of MLXEngine": the app decides which modules it wants
/// per capability). Defaults to the manifest's first surface (tool) name — unique and
/// human-meaningful ("lens-t2i", "qwen-image-edit") — falling back to
/// `provenance.sourceRepo`; pass an explicit id to register the same package twice
/// (e.g. bf16 vs 4-bit variants). Without one, the second registration replaces the first, and
/// since engine 0.65.3 that is logged and recorded (`RegistrationReplacement`, AB-A-0109).
public struct PackageID: Hashable, Sendable, Codable, CustomStringConvertible,
    ExpressibleByStringLiteral
{
    public let rawValue: String
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }
    public var description: String { rawValue }
}

/// A `register()` without an `id:` whose derived `PackageID` was already registered with a DIFFERENT
/// configuration or package (AB-A-0109).
///
/// The replacement itself is how a host updates a package, but with a derived id it is almost always
/// one package registered for two variants: the last registration silently wins every route. ForgeCore
/// ran its motion and defocus Restormer routes on the denoiser for two months this way. Logged as
/// `[Register]` and recorded on `MLXServeEngine.registrationReplacements`, never thrown: the engine
/// reports declaration problems and does not refuse to run (the `Specialty` and 1.28.0 licence stance).
/// A host or test that wants strictness asserts that the list is empty. An explicit `id:` marks a
/// replacement as intended, and is not recorded.
public struct RegistrationReplacement: Sendable, Equatable {
    public let packageID: PackageID
    /// `false` when a different package (another manifest) derived the same id.
    public let samePackage: Bool
    /// The replaced and the new configuration: type name plus sorted-key JSON.
    public let previousConfiguration: String
    public let newConfiguration: String

    public init(packageID: PackageID, samePackage: Bool,
                previousConfiguration: String, newConfiguration: String) {
        self.packageID = packageID
        self.samePackage = samePackage
        self.previousConfiguration = previousConfiguration
        self.newConfiguration = newConfiguration
    }
}

/// A non-mutating verdict on whether a package's requirements can run on this engine's device +
/// memory budget, without loading anything — the Model-Manager seam for ranking/filtering variants.
public struct Admissibility: Sendable, Equatable {
    public let eligibility: DeviceEligibility
    public let footprint: UInt64
    /// Fits the whole budget (could load, possibly after evicting idle residents).
    public let fitsBudget: Bool
    /// Fits the current free headroom (could load right now without eviction).
    public let fitsAvailable: Bool

    public var admissible: Bool { eligibility.isEligible && fitsBudget }
    public var admissibleNow: Bool { eligibility.isEligible && fitsAvailable }
}

/// The minimal MLXEngine runtime coordinator.
///
/// The first real slice of `MLXServeCore`: a registry + admission path that realizes the
/// architecture's **inversion of control** — the engine, not the package, constructs / loads /
/// drives / evicts each `ModelPackage`. Consumers talk to the engine (`register` + `run`).
///
/// **Multi-package per capability:** a capability can be backed by several registered packages
/// (e.g. Lens AND ERNIE-Turbo both serving `textToImage`); each capability routes to its
/// *default* package unless a request names one explicitly. Registering a package for an
/// already-backed capability ADDS it and makes it the new default (preserving the historical
/// "last registration wins routing" swap flow); `setDefault` re-points routing without
/// re-registering. Residents are keyed by package — one registration serving N capabilities
/// is constructed once and shared.
///
/// Admission enforces **C10 device eligibility** (`DeviceProfile`) at registration and
/// **memory headroom** (`MemoryGovernor`) at load: when a new working set won't fit, idle residents
/// are evicted **LRU** until it does; as a *last resort* the governor may preempt a running
/// inference and requeue it (V3, `PreemptionPolicy` — see `run(_:package:)`). Weight **integrity**
/// is the hub client's responsibility (xet chunk hashes / ETag verification in swift-huggingface);
/// the engine verifies presence, not content. Still TODO and tracked elsewhere: `MemoryPool`
/// backend placement. Tool-protocol exposure (MCP) is **out of scope by design** — that is an
/// external app consuming `registeredCapabilities` / `packages(for:)` / `manifest(for:)` /
/// `run(_:package:)`, not an engine component.
public actor MLXServeEngine {

    /// A registered package, its init-time configuration, and the resolved memory footprint split:
    /// `persistent` weights (charged for the whole residency) and the `transient` activation peak
    /// (reserved once across residents, since inference is serialized — see R-MEM-1).
    private struct Entry {
        let registration: PackageRegistration
        /// `var` since 1.53.0: a `.loadTime` adapter surface's configuration is re-stamped with the
        /// set it is built with (`AdapterConfigured`).
        var configuration: any PackageConfiguration
        let persistent: UInt64
        let transient: UInt64
        /// The resolved activation-scaling declaration (1.41.0): lane hint over quant-keyed.
        /// `nil` = the scalar is the whole declaration.
        let scaling: ActivationScaling?
    }

    /// Package id → the registration backing it.
    private var packages: [PackageID: Entry] = [:]
    /// Capability → the package ids backing it, in registration order.
    private var backing: [Capability: [PackageID]] = [:]
    /// Capability → the package routing defaults to (set at registration; `setDefault` re-points).
    private var defaults: [Capability: PackageID] = [:]
    /// Package id → the constructed + resident instance (lazily built on first admission;
    /// shared across every capability the registration serves).
    private var residents: [PackageID: any ModelPackage] = [:]
    /// Package id → persistent bytes charged to the governor for its resident weights.
    private var residentFootprint: [PackageID: UInt64] = [:]
    /// Package id → its transient activation peak (the reserve is the max of these across residents).
    private var residentTransient: [PackageID: UInt64] = [:]
    /// Package id → last-use tick (for LRU eviction).
    private var lastUsed: [PackageID: UInt64] = [:]
    private var useClock: UInt64 = 0

    /// Engine-internal handle to one in-flight `run()` attempt — the seam the governor cancels
    /// for mid-run preemption (V3). All mutable state is engine-actor-confined; `task.cancel()`
    /// itself is thread-safe (also called from the caller-cancellation handler).
    private struct ActiveRun {
        let id: PackageID
        let task: Task<any CapabilityResponse, Error>
        /// The transient activation peak charged for the package at admission, carried on the
        /// handle so cancel-trim hygiene can't race the victim's eviction (which removes the
        /// `residentTransient` entry before the preempted attempt's catch path may run).
        let transientBytes: UInt64
        /// Set (on the engine actor) BEFORE the governor cancels `task` — the engine-internal
        /// marker that distinguishes its own preemption from the caller's cancellation. Both
        /// reach the package as the same `CancellationError`; this is how the engine tells
        /// "requeue" from "surface `.cancelled`".
        var preempted = false
        /// Latest report from the run's `RunProgress` sink — the V2 signal the preemption
        /// policy weighs before picking a mid-run victim. Advisory (hops the actor to land).
        var latestReport: RunPhaseReport?
    }

    /// Run token → in-flight run. Bookkeeping supports N entries (actor reentrancy means runs
    /// overlap at await points even though `InferenceActor` serializes the compute), but the
    /// preemption story is the serialized one: a QUEUED contender needing residency a runner
    /// holds — not concurrent runs racing.
    private var activeRuns: [UInt64: ActiveRun] = [:]
    /// Download-only materializations in flight (1.57.0), by package: a `prepare` of the same
    /// package waits for one rather than racing it into the same partial files.
    private var materializations: [PackageID: Task<Void, Error>] = [:]
    private var runTokenClock: UInt64 = 0

    /// One open live transcription session (contract 1.39.0).
    ///
    /// Deliberately **not** an `ActiveRun`. An `ActiveRun` is a task the engine can await — that
    /// is what `drainActiveRuns` and `.waiting` reclaim both do — and a live session's task ends
    /// when someone stops talking, which may be an hour. Awaiting one would hang admission.
    /// A session is residency plus a pump; the compute it triggers hops onto `@InferenceActor`
    /// per buffer and is invisible here, which is exactly the property that keeps an hour-long
    /// session from holding the fleet's serialized inference.
    private struct LiveSessionRecord {
        let id: PackageID
        /// The package's session — the thing that actually holds the model.
        let session: any STTSession
        /// Forwards the package session's chunks into the caller's stream and tears the
        /// bookkeeping down when it ends. Cancelling it does NOT cancel the session; ending the
        /// session is what ends the pump.
        let pump: Task<Void, Never>
        /// The idle watchdog, or nil when `LiveSessionPolicy.idleTimeout <= 0`.
        let watchdog: Task<Void, Never>?
        /// When the caller last fed this session — the watchdog's input, and the governor's
        /// tie-breaker when it has to choose a session to sacrifice.
        let activity: LiveActivityClock
        /// The transient this session was admitted against, held for its whole lifetime
        /// (1.47.0): `runReserve(for:id:)` of a PLANNED session — `max(scalar, projection at the
        /// plan)` when the package maps the plan. It rides `packageTransientReserve` exactly as
        /// an in-flight run's per-run reserve does, so every admission during the session
        /// accounts for it. `0` for an open-ended session, which rides its package's idle reserve
        /// (`residentTransient`) exactly as before.
        let reservedTransientBytes: UInt64
        /// Set on the engine actor BEFORE the session is ended by the engine, so the pump's
        /// terminal classification can tell governor preemption from a caller cancel — the
        /// `ActiveRun.preempted` trick, transposed.
        var endedBy: EngineError?
    }

    private var liveSessions: [UInt64: LiveSessionRecord] = [:]
    /// Policy for those sessions (idle watchdog).
    private let liveSessionPolicy: LiveSessionPolicy

    /// Non-package GPU tenants sharing this process (contract 1.43.0), by registration token.
    /// The engine holds each tenant's STATE, not its handle — the app dropping the handle is what
    /// ends the tenancy; a withdrawn state reads `.zero` and is pruned lazily.
    private var externalTenantStates: [UInt64: ExternalTenantState] = [:]
    private var externalTenantClock: UInt64 = 0
    /// Shrink-request bounds for those tenants.
    private let externalTenantPolicy: ExternalTenantPolicy

    /// Admission serialization (V3): `lockAdmission`/`unlockAdmission` make each admission
    /// (headroom → construct → load → charge → run-handle registration) one critical section.
    /// Actor reentrancy would otherwise interleave two admissions at their awaits — e.g. a
    /// requeued victim re-loading into the very headroom its preemptor is mid-`load()` into
    /// (the charge lands only after `load()` returns). Runs themselves are NOT serialized by
    /// this gate — only their admission bookkeeping is.
    private var admissionLocked = false
    private var admissionWaiters: [CheckedContinuation<Void, Never>] = []

    private let policy: LicensePolicy
    /// Whether a non-admitted license blocks registration or is only recorded (contract 1.28.0).
    private let licenseEnforcement: LicenseEnforcement
    /// The host profile used for the C10 eligibility check.
    public nonisolated let deviceProfile: DeviceProfile
    /// Memory budgeting + watermark policy.
    private var governor: MemoryGovernor
    /// Mid-run preemption policy (V3) — last-resort cancellation of a running inference when a
    /// queued contender can't fit after idle-LRU eviction. See `PreemptionPolicy`.
    private let preemption: PreemptionPolicy
    /// Where packages materialize weights + the marker the storage UI counts. Empty by default
    /// (packages use their own cache); a consuming app sets it once via `useModelStore`.
    private var modelStore: ModelStore = ModelStore()
    /// The adapter catalog (contract 1.53.0): catalog id → descriptor.
    private var adapterCatalog: [String: AdapterDescriptor] = [:]
    /// Whether a run may fetch a missing adapter itself (contract 1.53.0). `.onDemand` by default.
    public private(set) var adapterFetchPolicy: AdapterFetchPolicy = .onDemand
    /// In-flight adapter fetches by digest, so two runs naming one missing adapter share a download.
    private var adapterFetches: [String: Task<Void, Error>] = [:]
    /// The set each `.loadTime` adapter package was last built with (contract 1.53.0).
    private var loadTimeAdapters: [PackageID: [ResolvedAdapter]] = [:]
    /// Real-memory reading for the R-MEM-1 pressure trigger (`phys_footprint`). Injectable so tests
    /// can drive admission with a controlled footprint; defaults to the live host reading.
    private let physFootprint: @Sendable () -> UInt64?
    /// Metadata-only hub client used to size a pending materialization (MS-3). Injectable so tests
    /// (and offline consumers) never touch the network.
    private let hubMetadata: any HubMetadataProviding
    /// The engine-executed materializer (contract 1.24): downloads a `WeightSourcing`
    /// configuration's missing sources into the store before `load()`. Injectable so tests
    /// exercise the pre-load hook without a network; defaults to the live `WeightMaterializer`
    /// sharing `hubMetadata` for enumeration.
    private let materializer: any WeightMaterializing
    /// Whether `resident()` refuses a load whose pending download can't fit the store volume.
    /// On by default; the escape hatch exists for hosts that manage disk themselves.
    public var diskPrecheckEnabled: Bool

    /// Observable preparation progress per capability/package (registering → prewarming → downloading
    /// → loading → ready/failed). A consuming app binds `MLXEngineUI.ModelStateView` to this to show a
    /// consistent download/first-load affordance. Updated as `prepare()`/`resident()` runs.
    public nonisolated let preparation = PreparationMonitor()

    /// Observable run-time phase progress per capability/package (contract 1.18.0, ENGINE-NEEDS V2):
    /// the latest `RunPhaseReport` a package reported from inside `run()` (encode → denoise →
    /// upsample → decode, with step counts), or `nil` when no run is in flight. The run-time sibling
    /// of `preparation` — a consuming app binds its generation UI to this for a real phase seam
    /// instead of one indeterminate "Generating…".
    public nonisolated let runProgress = RunMonitor()

    /// GPU buffer-pool policy (N5). Applied once here; see `GPUCacheConfiguration` for the
    /// precedence rules against hosts that write `MLX.Memory.cacheLimit` themselves.
    private let gpuCache: GPUCacheConfiguration
    /// Wired-limit coordination policy (HV1). See `WiredLimitConfiguration`.
    private let wiredLimit: WiredLimitConfiguration
    /// The policy group the engine's tickets coordinate under, or nil when coordination is off
    /// (`.disabled`, or a process that can't initialize MLX's Metal device — same best-effort
    /// degradation as the cache-limit write).
    private let wiredPolicy: EngineWiredLimitPolicy?
    /// The manager the tickets register with. `.shared` in production (the wired limit is
    /// process-global; multiple managers are undefined per mlx-swift); injectable so tests
    /// observe an isolated manager's DEBUG event stream instead of racing the process global.
    private var wiredManager: WiredMemoryManager = .shared
    /// Package id → its live `.reservation` ticket (started when the resident loads, ended at
    /// eviction). Mirrors `residents` exactly while coordination is on.
    private var wiredReservations: [PackageID: WiredMemoryTicket] = [:]
    /// The wired ceiling the engine resolved at init, or nil when coordination is off —
    /// observability (the wired sibling of `appliedGPUCacheLimitBytes`). While a run is in
    /// flight the process-global wired limit rises to at most this value; idle it is 0.
    public nonisolated let wiredLimitCeilingBytes: UInt64?
    /// The engine's pool-cap write and its outcome: applied at init, or retried before the next
    /// package load or run when that write failed (AB-A-0130). See `GPUCacheLimitState`.
    private let gpuCacheLimit: GPUCacheLimitState
    /// The cap the engine's write actually applied, or nil: the policy is `.unmanaged`, a host
    /// wrote its own cap after a failed engine write, or no write has landed yet. The last is a
    /// `swift test` runner whose first MLX call failed at init; the next package load or run
    /// retries it (AB-A-0130), so this can turn non-nil after construction. `nonisolated`, so the
    /// snapshot path reads it without hopping the actor — the snapshot reports THIS value instead
    /// of re-reading MLX's cacheLimit getter (NEUROSTREAM-ACTIONS QW2; see
    /// `GPUPoolSnapshot.current(cacheLimitBytes:)`).
    public nonisolated var appliedGPUCacheLimitBytes: UInt64? { gpuCacheLimit.applied }
    /// Every unregistered `Specialty` seen at `register()` (C6 governance, warn-only). Diagnostic:
    /// a host can surface it, and the fleet sweep reads it to know what to add to
    /// `Specialty.registeredVocabulary`.
    public private(set) var unregisteredSpecialties: Set<Specialty> = []
    /// Every license finding recorded at `register()` under `.advisory` enforcement (C7/C8, contract
    /// 1.28.0 — declaration is the requirement, the allowlist is now a classifier). Diagnostic and
    /// **user-facing**: an app can badge a model whose weights are non-commercial. Empty under
    /// `.blocking`, where such a package never registers at all.
    public private(set) var licenseAdvisories: [LicenseAdvisory] = []
    /// Every `register()` without an `id:` that replaced its derived id's registration with a
    /// different configuration or package (AB-A-0109) — see `RegistrationReplacement`. Empty in a
    /// host whose variants each carry their own id.
    public private(set) var registrationReplacements: [RegistrationReplacement] = []
    /// `run`s (returned or thrown) since the last `trimEveryRuns` trim.
    private var runsSinceTrim = 0
    /// Whether this engine announces its GPU work to the development fleet's GPU lock
    /// (contract 1.69.0). See `FleetGPUAnnounce`.
    public nonisolated let fleetGPUAnnounce: FleetGPUAnnounce
    /// The process-wide announce claim this engine counts into, or nil when it does not announce.
    private nonisolated let gpuAnnouncer: FleetGPUAnnouncer?
    /// Engine-policy pool trims performed so far (`trimEveryRuns` / `trimAfterEvict` / cancel
    /// hygiene). Internal observability: offline tests prove the trim accounting fires through
    /// this counter, because the `clearCache()` itself is best-effort in a process without
    /// MLX's Metal device.
    private(set) var policyTrimCount = 0

    public init(policy: LicensePolicy = .permissiveOnly,
                licenseEnforcement: LicenseEnforcement = .advisory,
                device: DeviceProfile = .current(),
                governor: MemoryGovernor? = nil,
                gpuCache: GPUCacheConfiguration = GPUCacheConfiguration(),
                wiredLimit: WiredLimitConfiguration = WiredLimitConfiguration(),
                preemption: PreemptionPolicy = PreemptionPolicy(),
                liveSessions: LiveSessionPolicy = LiveSessionPolicy(),
                externalTenants: ExternalTenantPolicy = ExternalTenantPolicy(),
                physFootprint: @Sendable @escaping () -> UInt64? = HostMemory.physFootprint,
                hubMetadata: (any HubMetadataProviding)? = nil,
                materializer: (any WeightMaterializing)? = nil,
                hfTokenProvider: (@Sendable () -> String?)? = nil,
                materializationRetryPolicy: WeightMaterializer.RetryPolicy = .default,
                diskPrecheckEnabled: Bool = true,
                fleetGPUAnnounce: FleetGPUAnnounce = .automatic) {
        self.policy = policy
        self.licenseEnforcement = licenseEnforcement
        self.deviceProfile = device
        self.governor = governor ?? .forDevice(device)
        self.gpuCache = gpuCache
        self.wiredLimit = wiredLimit
        self.preemption = preemption
        self.liveSessionPolicy = liveSessions
        self.externalTenantPolicy = externalTenants
        self.physFootprint = physFootprint
        // One token resolution for BOTH hub call sites (AB-A-0016 ask 3). A listing that
        // authenticates while the download that follows it does not is how a gated repo enumerates
        // fine and then 401s a file the user never sees named. `nil` resolves the shared chain —
        // env, then Keychain, then the CLI token file — per request, so a token entered in Settings
        // takes effect on the next download rather than the next launch.
        //
        // An INJECTED `hubMetadata` is left exactly as given: it is the caller's object, and
        // silently re-tokenizing someone else's provider would be a surprise.
        let tokens = hfTokenProvider ?? HFTokenStore.shared.provider()
        let hub = hubMetadata ?? HubMetadataClient(tokenProvider: tokens)
        self.hubMetadata = hub
        self.materializer = materializer ?? WeightMaterializer(
            listing: hub, tokenProvider: tokens, retryPolicy: materializationRetryPolicy)
        self.diskPrecheckEnabled = diskPrecheckEnabled
        self.fleetGPUAnnounce = fleetGPUAnnounce
        self.gpuAnnouncer = FleetGPUAnnouncer.shared(for: fleetGPUAnnounce)
        // Bound MLX's process-global buffer-recycling pool NOW (before any package loads or
        // runs) so interactive consumers stop ratcheting phys_footprint by GBs per turn
        // (ENGINE-NEEDS N5). `.unmanaged` resolves to nil and leaves the global untouched.
        //
        // BEST-EFFORT, and retried (AB-A-0130). The first allocator call initializes MLX's Metal
        // device, which can fail in processes that can't load the bundled metallib — engines are
        // constructed in every package's offline admissibility tests. `withError` scopes that to
        // a caught throw instead of the default aborting handler. But a failed write is NOT a
        // process that cannot run GPU work: in a `swift test` runner only the FIRST MLX call
        // fails, GPU work runs, and the pool, uncapped, grew to 23 GB in ForgeCore's live tests.
        // So MLX is touched once harmlessly first (`MLXFirstTouch`), and a write that still fails
        // stays pending: `resident()` retries it before the next package load or run, and
        // `appliedGPUCacheLimitBytes` reports a cap only once a write lands.
        let intendedCap = gpuCache.resolvedLimitBytes(budgetBytes: self.governor.budgetBytes)
        let coordinationOff: Bool
        if case .disabled = wiredLimit.coordination { coordinationOff = true } else { coordinationOff = false }
        if intendedCap != nil || !coordinationOff { MLXFirstTouch.warmUp() }
        self.gpuCacheLimit = GPUCacheLimitState(intendedBytes: intendedCap)
        // Resolve wired-limit coordination (HV1). BEST-EFFORT like the cache write above: a
        // process that can't initialize MLX's Metal device must never mint tickets, because a
        // ticket's limit apply is an allocator touch (`mlx_set_wired_limit`) outside any
        // `withError` scope the engine could install here — coordination degrades to off. The
        // warm-up above means this probe is never the process's first MLX touch, so a failure
        // here is a device that is really unusable, not the one-off first-touch miss (AB-A-0130). The recommended-working-set
        // arm is consulted only for a profile describing THIS host, so fabricated-profile tests
        // resolve pure-arithmetic ceilings (the forDevice determinism rule, QW3).
        if case .disabled = wiredLimit.coordination {
            self.wiredPolicy = nil
            self.wiredLimitCeilingBytes = nil
        } else {
            let metalHealthy = (try? MLX.withError { _ = Memory.activeMemory }) != nil
            let isHostProfile = device.totalMemoryBytes == ProcessInfo.processInfo.physicalMemory
            let recommended = (metalHealthy && isHostProfile)
                ? HostMemory.recommendedGPUWorkingSetBytes() : nil
            if metalHealthy,
               let ceiling = wiredLimit.resolvedCeilingBytes(
                   totalMemoryBytes: device.totalMemoryBytes, recommendedBytes: recommended),
               ceiling > 0 {
                self.wiredPolicy = EngineWiredLimitPolicy(
                    ceilingBytes: ceiling > UInt64(Int.max) ? Int.max : Int(ceiling),
                    clampToLiveRecommended: isHostProfile)
                self.wiredLimitCeilingBytes = ceiling
            } else {
                self.wiredPolicy = nil
                self.wiredLimitCeilingBytes = nil
            }
        }
    }

    /// An engine that lives inside a memory slice a host assigned from outside the process
    /// (contract 1.57.0, AB-A-0206 item 5) — a model worker in a multi-process host like Gaea.
    ///
    /// Every machine-sized default is replaced by one derived from `workerBudget`:
    /// - the governor budgets `ceilingBytes` (not Metal's recommended working set);
    /// - the MLX buffer pool caps at `cacheLimitBytes`, else `min(2 GB, 5% of ceilingBytes)`;
    /// - the wired limit is coordinated up to `ceilingBytes` (still min'd with the live working
    ///   set), or left alone when `wiresWeights` is false.
    /// R-MEM-1's real-pressure trigger then reads this process's `phys_footprint` against the
    /// ceiling. Report back with `workerMemoryReport()`. The budget is fixed for the engine's
    /// life: a host resizes a worker by restarting it with a new one.
    public init(workerBudget: WorkerBudget,
                policy: LicensePolicy = .permissiveOnly,
                licenseEnforcement: LicenseEnforcement = .advisory,
                device: DeviceProfile = .current(),
                preemption: PreemptionPolicy = PreemptionPolicy(),
                liveSessions: LiveSessionPolicy = LiveSessionPolicy(),
                externalTenants: ExternalTenantPolicy = ExternalTenantPolicy(),
                physFootprint: @Sendable @escaping () -> UInt64? = HostMemory.physFootprint,
                hubMetadata: (any HubMetadataProviding)? = nil,
                materializer: (any WeightMaterializing)? = nil,
                hfTokenProvider: (@Sendable () -> String?)? = nil,
                materializationRetryPolicy: WeightMaterializer.RetryPolicy = .default,
                diskPrecheckEnabled: Bool = true,
                fleetGPUAnnounce: FleetGPUAnnounce = .automatic) {
        self.init(policy: policy,
                  licenseEnforcement: licenseEnforcement,
                  device: device,
                  governor: MemoryGovernor(budgetBytes: workerBudget.ceilingBytes),
                  gpuCache: GPUCacheConfiguration(
                      limit: workerBudget.cacheLimitBytes.map { .bytes($0) } ?? .automatic),
                  wiredLimit: workerBudget.wiresWeights
                      ? WiredLimitConfiguration(coordination: .ceiling(bytes: workerBudget.ceilingBytes))
                      : .disabled,
                  preemption: preemption,
                  liveSessions: liveSessions,
                  externalTenants: externalTenants,
                  physFootprint: physFootprint,
                  hubMetadata: hubMetadata,
                  materializer: materializer,
                  hfTokenProvider: hfTokenProvider,
                  materializationRetryPolicy: materializationRetryPolicy,
                  diskPrecheckEnabled: diskPrecheckEnabled,
                  fleetGPUAnnounce: fleetGPUAnnounce)
    }

    /// Wait until this engine's fleet GPU announce claim on disk matches its runs in flight. The
    /// claim is written off the engine actor, so a harness that reads `bridge gpu status` right
    /// after starting or ending a run calls this first. Returns at once when not announcing.
    public nonisolated func flushFleetGPUAnnounce() {
        gpuAnnouncer?.flush()
    }

    /// Test hook: point the engine's tickets at an isolated `WiredMemoryManager` (must be set
    /// before any `prepare`/`run`). Production always uses `.shared` — the wired limit is
    /// process-global and multiple managers are undefined behavior per mlx-swift.
    func _useWiredManager(_ manager: WiredMemoryManager) {
        wiredManager = manager
    }

    /// Test observability: the persistent bytes each live `.reservation` ticket was minted with.
    func wiredReservationSizes() -> [PackageID: Int] {
        wiredReservations.mapValues(\.size)
    }

    /// Point the engine's model store at a download root (the app's chosen, security-scoped models
    /// folder). Applies to packages registered *after* this call — set it before `register`. Every
    /// `ModelStorable` configuration is then stamped to download here, and the engine writes the
    /// storage marker after each successful `load()`.
    /// Response when a measured weights volume sits below a variant's declared
    /// `minSustainedReadBytesPerSecond` (1.34.0, AB-T-0070). Default `.enforce`: the floor marks
    /// variants where a slow volume is a mid-generation crash, and failing closed — loud, early,
    /// explainable — is the point. `.warnOnly` is the operator override for deliberate choices.
    private var storageFloorPolicy: StorageFloorPolicy = .enforce
    /// Per-package policy overrides (1.35.0, AB-A-0013 gap 2): a host running a crash-floor
    /// package beside others can warn on one and enforce on another. Keyed by
    /// `PackageID.description`; absent → the engine-global default above.
    private var storageFloorPolicyOverrides: [String: StorageFloorPolicy] = [:]
    /// Prepare-time volume characterizations, by package id — the storage-advisory data an app
    /// renders ("weights are on a removable USB volume measuring 0.4 GB/s").
    private var volumeCharacterizations: [String: VolumeCharacterization] = [:]
    /// Storage findings recorded at the most recent `prepare()` per package (1.35.0,
    /// AB-A-0013 gap 1 — the LicenseAdvisory precedent: more useful shown than printed).
    private var storageAdvisories: [String: [StorageAdvisory]] = [:]
    /// Kernel memory-pressure plumbing (1.36.0): one source, many subscribers.
    private var pressureSource: (any DispatchSourceMemoryPressure)? = nil
    private var pressureContinuations: [UUID: AsyncStream<MemoryPressureEvent>.Continuation] = [:]

    /// Set the storage-floor policy: engine-global when `package` is nil, else an override for
    /// that package only (`PackageID.description`).
    public func setStorageFloorPolicy(_ policy: StorageFloorPolicy, package: String? = nil) {
        if let package { storageFloorPolicyOverrides[package] = policy }
        else { storageFloorPolicy = policy }
    }
    private func floorPolicy(for package: String) -> StorageFloorPolicy {
        storageFloorPolicyOverrides[package] ?? storageFloorPolicy
    }
    public func volumeCharacterization(package: String) -> VolumeCharacterization? {
        volumeCharacterizations[package]
    }
    /// The storage findings from the package's most recent `prepare()` — empty when none.
    /// Under `.warnOnly` this is the ONLY surface for a below-floor volume; under `.enforce`
    /// the crash-floor advisory is recorded before the throw.
    public func storageAdvisories(package: String) -> [StorageAdvisory] {
        storageAdvisories[package] ?? []
    }

    // MARK: Machine fit + pressure (1.36.0, AB-A-0014)

    /// The launch gate's number: the engine's PROJECTED peak for this capability/package against
    /// the machine's availability, computed FRESH on every call. Advisory by definition
    /// (AB-D-0038): the host decides whether `fits == false` renders as a warning or a closed
    /// door — for a job whose peak arrives tens of minutes in, a doomed launch is closer to a
    /// crash class than a slowdown.
    ///
    /// The honest arithmetic (the ask's refinement): at launch the process footprint is near
    /// zero, so "is there room right now" passes trivially. What is compared is the ADDITIONAL
    /// bytes the engine projects needing — current residency + this package's resolved
    /// (persistent + transient) split, minus what the process already holds — against
    /// `MachineMemory.availableBytes`. The projection uses the same resolution as admission:
    /// `FootprintConfigured` hints over the quant-keyed `QuantFootprint`. It is therefore only
    /// as honest as the declared split — a measured peak above the declaration is a declaration
    /// bug, not a gate bug.
    public func machineFitAdvisory(_ capability: Capability,
                                   package: PackageID? = nil) throws -> MachineFitAdvisory {
        let (id, entry) = try resolveEntry(capability, package)
        let (split, scaling) = resolveFootprint(entry.registration.manifest.requirements,
                                                entry.configuration)
        return composeFit(id: id, split: split, scaling: scaling, workload: nil)
    }

    /// The workload-aware launch gate (1.41.0, AB-A-0069): "will THIS job fit?" rather than
    /// "does the author's representative case fit?". Evaluates the package's declared
    /// `ActivationScaling` at `workload` (units of its axis — seconds of audio, visual tokens,
    /// pixel-frames) in place of the resolved transient, through the same ADDITIONAL-bytes
    /// arithmetic as the scalar form, and reports the workload half on `.workload`.
    ///
    /// Two things the scalar form cannot say: a workload beyond the declared `measuredCeiling`
    /// answers `fits == false` whatever the machine has, because the engine WILL refuse it at
    /// admission — the extrapolated numbers ride along so a host can say how far out of envelope
    /// the job is; and a package that declares no scaling THROWS
    /// `EngineError.activationScalingUndeclared` rather than answering with the scalar, because
    /// an unevaluated workload that reads as "fits" is the false green this exists to prevent.
    /// Compose the question from what you hold with `workloadUnits(for:package:)`.
    public func machineFitAdvisory(_ capability: Capability,
                                   package: PackageID? = nil,
                                   workload units: Double) throws -> MachineFitAdvisory {
        let (id, entry) = try resolveEntry(capability, package)
        let (split, scaling) = resolveFootprint(entry.registration.manifest.requirements,
                                                entry.configuration)
        guard let scaling else { throw EngineError.activationScalingUndeclared(id) }
        let fit = WorkloadFit(axis: scaling.axis, units: units,
                              measuredCeiling: scaling.measuredCeiling,
                              withinCeiling: scaling.covers(units),
                              projectedActivationBytes: scaling.projectedBytes(at: units),
                              reservedActivationBytes: split.transient)
        return composeFit(id: id, split: split, scaling: scaling, workload: fit)
    }

    /// The activation-scaling declaration the engine resolved for a package (lane hint over
    /// quant-keyed; 1.41.0), or `nil` when the scalar is its whole declaration. Read it to render
    /// the axis and ceiling, or to decide whether the workload-aware advisory can be asked.
    public func declaredActivationScaling(_ capability: Capability,
                                          package: PackageID? = nil) throws -> ActivationScaling? {
        try resolveEntry(capability, package).entry.scaling
    }

    /// This request's workload in the package's declared axis, as the package's configuration
    /// maps it (`WorkloadDeclaring`; 1.41.0) — the same mapping the pre-admission ceiling check
    /// uses, exposed so a host can ask the advisory the question admission will ask. `nil` when
    /// the configuration does not adopt `WorkloadDeclaring` or cannot map this request.
    public func workloadUnits(for request: any CapabilityRequest,
                              package: PackageID? = nil) throws -> Double? {
        let (_, entry) = try resolveEntry(request.capability, package)
        return (entry.configuration as? WorkloadDeclaring)?.workloadUnits(for: request)
    }

    private func resolveEntry(_ capability: Capability,
                              _ package: PackageID?) throws -> (id: PackageID, entry: Entry) {
        let id = try resolve(capability, package)
        guard let entry = packages[id] else {
            throw PackageError.unsupportedCapability(capability)
        }
        return (id, entry)
    }

    /// The footprint resolution admission and the advisory share: `FootprintConfigured` hints
    /// over the quant-keyed `QuantFootprint`, for the split AND the scaling declaration.
    private func resolveFootprint(_ requirements: RequirementsManifest,
                                  _ configuration: any PackageConfiguration)
        -> (split: (persistent: UInt64, transient: UInt64), scaling: ActivationScaling?)
    {
        let fc = configuration as? FootprintConfigured
        let quant = (configuration as? QuantConfigured)?.quant
        let split = governor.footprintSplit(for: requirements, quant: quant,
                                            persistentHint: fc?.residentBytesHint,
                                            transientHint: fc?.peakActivationBytesHint)
        let scaling = governor.activationScaling(for: requirements, quant: quant,
                                                 hint: fc?.activationScalingHint)
        return (split, scaling)
    }

    /// The 1.36.0 arithmetic, with the transient swapped for what a run at this workload would
    /// RESERVE when one was asked — `max(scalar, projection)`, the 1.42.0 per-run rule, so the
    /// advisory and admission read the same number: ADDITIONAL bytes (residency + persistent +
    /// one transient reserve − current footprint) against machine availability, fresh per call.
    private func composeFit(id: PackageID,
                            split: (persistent: UInt64, transient: UInt64),
                            scaling: ActivationScaling?,
                            workload: WorkloadFit?) -> MachineFitAdvisory {
        let transient = workload?.perRunReserveBytes ?? split.transient
        let projected = residency() &+ split.persistent &+ transientReserve(extra: transient)
        let current = HostMemory.physFootprint() ?? 0
        let additional = projected > current ? projected - current : 0
        let machine = HostMemory.machineMemory()
            ?? MachineMemory(totalBytes: 0, freeBytes: 0, inactiveBytes: 0,
                             wiredBytes: 0, compressedBytes: 0)
        let roomFits = additional <= machine.availableBytes
        let withinCeiling = workload?.withinCeiling ?? true
        let fits = roomFits && withinCeiling
        let gb = { (b: UInt64) in String(format: "%.1f GB", Double(b) / 1e9) }
        let units = { (u: Double) in
            u == u.rounded() ? String(Int64(u)) : String(format: "%.1f", u)
        }
        var message: String
        if let workload, !withinCeiling {
            message = "workload \(units(workload.units)) \(workload.axis) exceeds the declared "
                + "measured ceiling of \(units(workload.measuredCeiling)) \(workload.axis) — the "
                + "engine refuses it at admission. Extrapolated peak \(gb(projected)) (activation "
                + "\(gb(workload.projectedActivationBytes)) vs \(gb(workload.reservedActivationBytes)) "
                + "reserved) would need \(gb(additional)) more than the process holds now, against "
                + "\(gb(machine.availableBytes)) available."
        } else {
            message = roomFits
                ? "projected peak \(gb(projected)) (\(gb(additional)) beyond the current "
                    + "\(gb(current))) fits the machine's \(gb(machine.availableBytes)) available."
                : "projected peak \(gb(projected)) needs \(gb(additional)) more than the process "
                    + "holds now, but the machine has only \(gb(machine.availableBytes)) available "
                    + "(free \(gb(machine.freeBytes)) + reclaimable \(gb(machine.inactiveBytes))) — "
                    + "a run started now is likely to hit memory pressure before its peak."
            if let workload {
                message = "at \(units(workload.units)) \(workload.axis) (activation "
                    + "\(gb(workload.projectedActivationBytes)) projected, "
                    + "\(gb(workload.reservedActivationBytes)) reserved): " + message
            } else if let scaling {
                message += " Declared activation holds up to \(units(scaling.measuredCeiling)) "
                    + "\(scaling.axis); ask with workload: for a specific job."
            }
        }
        return MachineFitAdvisory(
            package: id.description, projectedPeakBytes: projected,
            currentProcessBytes: current, additionalBytes: additional,
            machine: machine, fits: fits, message: message,
            activationScaling: scaling, workload: workload)
    }

    /// OS memory-pressure events with a machine reading attached — the mid-run signal a host's
    /// render overlay subscribes to (AB-A-0014 ask 3). This is the one piece a host cannot build
    /// for itself: its own `phys_footprint` says nothing about the machine, and the drift that
    /// kills a long job (another app's spike, Spotlight, a sync) is precisely not its own memory.
    /// Backed by ONE kernel `DispatchSource` memory-pressure source, started lazily; every
    /// subscriber gets every event; streams end when the engine deinits or the task is cancelled.
    public func memoryPressureEvents() -> AsyncStream<MemoryPressureEvent> {
        startPressureSourceIfNeeded()
        let id = UUID()
        return AsyncStream { continuation in
            pressureContinuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removePressureContinuation(id) }
            }
        }
    }

    private func removePressureContinuation(_ id: UUID) {
        pressureContinuations[id] = nil
    }

    private func startPressureSourceIfNeeded() {
        guard pressureSource == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.normal, .warning, .critical], queue: .global(qos: .utility))
        source.setEventHandler { [weak self] in
            let raw = source.data
            let level: MemoryPressureLevel =
                raw.contains(.critical) ? .critical : raw.contains(.warning) ? .warning : .nominal
            let event = MemoryPressureEvent(level: level, machine: HostMemory.machineMemory())
            Task { await self?.broadcastPressure(event) }
        }
        source.activate()
        pressureSource = source
    }

    private func broadcastPressure(_ event: MemoryPressureEvent) {
        for continuation in pressureContinuations.values { continuation.yield(event) }
    }

    #if DEBUG
    /// Test seam (the `makeForTesting` precedent): inject a pressure event as if the kernel
    /// delivered it — real OS pressure cannot be synthesized in CI.
    func _injectMemoryPressure(_ event: MemoryPressureEvent) {
        broadcastPressure(event)
    }
    #endif

    public func useModelStore(_ store: ModelStore) {
        modelStore = store
    }

    /// Register a package + its configuration. Runs the two-layer **license gate** and the **C10
    /// device-eligibility** check now (before any instance exists); construction is deferred to first
    /// admission and is always the engine's move (C13).
    ///
    /// The package's capabilities each gain this package as a backer AND as their new default
    /// (last registration wins routing — `setDefault` re-points later without re-registering).
    /// Re-registering an existing `id` replaces that entry (and evicts any stale resident). When the
    /// id was DERIVED (no `id:`) and the configuration or package differs, the replacement is logged
    /// as `[Register]` and recorded on `registrationReplacements` (AB-A-0109): two variants of one
    /// package each need their own `id:`.
    ///
    /// - Parameter id: engine-side identity; defaults to the manifest's first surface name
    ///   (falling back to `provenance.sourceRepo`). Passing it also marks a replacement as intended.
    /// - Throws: `.ineligible` (failing device dimension), or `.licenseRejected` (failing layer)
    ///   **only** under `.blocking` license enforcement — the default `.advisory` records the finding
    ///   on `licenseAdvisories` and registers the package (contract 1.28.0).
    /// Classify a manifest's two license layers against `policy`, then act per `licenseEnforcement`.
    ///
    /// C7/C8 assert the declaration exists and is honest — a reviewer's job, and the reason this is
    /// no longer a runtime blocker by default. The engine's remaining role is to *classify and
    /// report*: under `.advisory` a non-admitted layer becomes a `LicenseAdvisory` (deduped, so
    /// re-registering the same package doesn't pile up duplicates) and a log line; under `.blocking`
    /// it throws `EngineError.licenseRejected`, naming the failing layer exactly as before.
    ///
    /// - Parameter recordAdvisory: `false` at the defensive construction-time re-check, so one
    ///   package cannot accumulate an advisory per load.
    private func noteLicense(_ manifest: PackageManifest, recordAdvisory: Bool = true) throws {
        // A license with a UI display duty and no `.required` notice carrying its text (contract
        // 1.56.0): a declaration gap, logged like an advisory — the host has nothing to show.
        if recordAdvisory {
            for license in manifest.license.missingRequiredDisplayNotices {
                print("[License] \(manifest.provenance.sourceRepo): \(license) obliges the UI to show "
                      + "\"\(license.requiredDisplayText ?? "")\" and the manifest declares no .required "
                      + "LicenseNotice carrying it (LicenseDeclaration.notices).")
            }
            // Port code under custom terms and no notice saying what linking it owes (contract 1.62.0).
            if let license = manifest.license.portCodeLicenseLackingNotice {
                print("[License] \(manifest.provenance.sourceRepo): port code is under \(license), not a "
                      + "standard open-source code licence, and no LicenseNotice names it — a host that "
                      + "links the package cannot see what it owes (LicenseDeclaration.notices).")
            }
        }
        let gate = policy.evaluate(manifest.license)
        guard !gate.isAdmitted else { return }
        guard licenseEnforcement == .advisory else {
            throw EngineError.licenseRejected(gate)
        }
        guard recordAdvisory,
              let advisory = gate.advisory(repo: manifest.provenance.sourceRepo, policy: policy)
        else { return }
        if !licenseAdvisories.contains(advisory) {
            licenseAdvisories.append(advisory)
            print("[License] \(advisory.summary)")
        }
    }

    /// Process-environment requirements a registered package declared that the process contradicts
    /// (contract 1.60.0, AB-A-0215): the variable was already set, by the host or an earlier
    /// package, to a value other than the one the package needs. The engine does not override it.
    public private(set) var processEnvironmentFindings: [ProcessEnvironmentFinding] = []

    /// Set each declared variable the process has not set (`setenv(…, overwrite: 0)`), BEFORE the
    /// package's first MLX op — MLX reads some of them once, on the process's first matmul. A
    /// variable already set differently is left alone and recorded. Declaration, not a gate.
    private func applyProcessEnvironment(_ required: [String: String], source: String) {
        for (name, value) in required.sorted(by: { $0.key < $1.key }) {
            if let current = getenv(name).map({ String(cString: $0) }) {
                guard current != value else { continue }
                let finding = ProcessEnvironmentFinding(name: name, required: value, actual: current, requiredBy: source)
                if !processEnvironmentFindings.contains(finding) {
                    processEnvironmentFindings.append(finding)
                    FileHandle.standardError.write(Data(
                        "[Env] \(source) needs \(name)=\(value) before its first MLX op; the process has \(name)=\(current) and the engine leaves it.\n".utf8))
                }
            } else {
                setenv(name, value, 0)
            }
        }
    }

    @discardableResult
    public func register(_ registration: PackageRegistration,
                         configuration: any PackageConfiguration,
                         id: PackageID? = nil) async throws -> PackageID {
        // C7/C8: both layers must be DECLARED (the contract requirement). Whether a declaration
        // outside `policy` also *blocks* is the host's call — `.advisory` since contract 1.28.0, so
        // the finding is recorded and logged like an unregistered specialty rather than thrown.
        try noteLicense(registration.manifest)
        applyProcessEnvironment(registration.manifest.requirements.processEnvironment,
                                source: registration.manifest.provenance.sourceRepo)

        let eligibility = deviceProfile.eligibility(for: registration.manifest.requirements)
        guard eligibility.isEligible else { throw EngineError.ineligible(eligibility) }

        // C6 vocabulary governance (3.5): a `Specialty` is a string literal, so an unregistered
        // term silently forks the namespace ("line-art" vs "lineart") and quietly breaks
        // Model-Manager ranking. WARN, never reject — a hard rejection would break unknown
        // third-party conformers with no deprecation window. Staying warn-only is DECIDED
        // (2026-07-26), not deferred: same rule as the 1.28.0 license change — the engine reports
        // declaration problems, it does not refuse to run. See `Specialty.registeredVocabulary`.
        let unregistered = registration.manifest.specialties.map(\.specialty).filter { !$0.isRegistered }
        if !unregistered.isEmpty {
            unregisteredSpecialties.formUnion(unregistered)
            print("[Specialty] \(registration.manifest.provenance.sourceRepo) declares unregistered "
                  + "specialt\(unregistered.count == 1 ? "y" : "ies"): "
                  + unregistered.map(\.rawValue).sorted().joined(separator: ", ")
                  + " — add to Specialty.registeredVocabulary or use an existing term.")
        }

        // Stamp the download root onto the configuration so the package materializes weights in the
        // engine's model store rather than its default cache. Configs that don't opt in (don't
        // conform to `ModelStorable`) are left untouched.
        var configuration = configuration
        if var storable = configuration as? ModelStorable {
            storable.modelsRootDirectory = modelStore.root
            if let restamped = storable as? any PackageConfiguration { configuration = restamped }
        }

        let packageID = id ?? PackageID(
            registration.manifest.surfaces.first?.name
                ?? registration.manifest.provenance.sourceRepo)
        if let existing = packages[packageID] {
            // AB-A-0109: with a DERIVED id, a replacement by a different configuration or package is
            // almost always two variants registered without `id:`, and the last one would silently
            // win every route. Say so, and record it. An explicit id marks an intended update.
            if id == nil {
                let previous = Self.describe(existing.configuration)
                let incoming = Self.describe(configuration)
                let samePackage = existing.registration.manifest == registration.manifest
                if previous != incoming || !samePackage {
                    registrationReplacements.append(RegistrationReplacement(
                        packageID: packageID, samePackage: samePackage,
                        previousConfiguration: previous, newConfiguration: incoming))
                    print("[Register] \(packageID) was already registered "
                        + (samePackage ? "with a different configuration"
                                       : "by a different package (\(existing.registration.manifest.provenance.sourceRepo))")
                        + ", and this registration REPLACES it: every route to \(packageID) now runs "
                        + "the new one. Registering one package for two variants? Give each its own "
                        + "id:. Replacing on purpose? Pass id: to say so. Was: \(previous). Now: \(incoming).")
                }
            }
            // Replacement: drop any resident built from the stale registration.
            await evictResident(packageID)
            for capability in backing.keys {
                backing[capability]?.removeAll { $0 == packageID }
            }
        }

        // Resolve the registered variant's (persistent weights, transient activation peak) split:
        // a `FootprintConfigured` hint (measured per-mode bytes — resolves same-quant multi-mode configs
        // like BiRefNet fast/best) wins; else the `QuantConfigured` quant match (avoids the largest-
        // that-fits under-reserve of bf16 when bf16 > budget); else largest-that-fits. Transient defaults
        // to 0 when undeclared (the reactive R-MEM-1 trigger covers any overflow).
        // Per-surface quant eligibility (3.2): a surface declaring a `quantFloor` above the
        // configuration's selected quant is NOT backed by this registration — while the package's
        // other surfaces still are. `nil` floor (every existing conformer) admits everything.
        let selectedQuant = (configuration as? QuantConfigured)?.quant
        let admittedCapabilities = registration.manifest.surfaces
            .filter { Self.meetsSurfaceFloor($0, quant: selectedQuant) }
            .map(\.capability)
        guard !admittedCapabilities.isEmpty else {
            let surface = registration.manifest.surfaces[0]
            throw EngineError.ineligible(.quantBelowSurfaceFloor(
                capability: surface.capability,
                required: surface.quantFloor ?? .fp32,
                selected: selectedQuant ?? .int4))
        }

        let (split, scaling) = resolveFootprint(registration.manifest.requirements, configuration)
        // The FIT rules, at the one place the RESOLVED pair is known (1.41.0). Logged, never
        // refused: a declaration-shape error is a conformance failure for the package's own
        // suite (FootprintConformance), not a runtime brick for the app that registered it —
        // the 1.28.0 stance. The reserve is left as declared; under-reserving is R-MEM-1's
        // domain and the log line is what makes it not silent.
        if let scaling {
            let gb = { (b: UInt64) in String(format: "%.2f GB", Double(b) / 1e9) }
            if !scaling.isWellFormed {
                print("[Footprint] \(packageID): activationScaling is malformed (FIT-1) — "
                    + "ceiling \(scaling.measuredCeiling) \(scaling.axis), slope "
                    + "\(scaling.bytesPerUnit) B/unit; a non-positive ceiling refuses every run")
            } else if !scaling.isCovered(by: split.transient),
                      !(configuration is WorkloadDeclaring) {
                // 1.42.0: a configuration that maps workloads is covered PER RUN
                // (`runReserve(for:id:)` reserves max(scalar, projection)), so an uncovered pair
                // is a finding only when nothing can ever map a request to the line.
                print("[Footprint] \(packageID): declared activation scaling projects "
                    + "\(gb(scaling.bytesAtCeiling)) at its ceiling of "
                    + "\(scaling.measuredCeiling) \(scaling.axis), but admission reserves "
                    + "\(gb(split.transient)) and the configuration does not adopt "
                    + "WorkloadDeclaring, so no run can be sized past that (FIT-2/FIT-3). Adopt "
                    + "WorkloadDeclaring, raise peakActivationBytes / the lane hint, or lower "
                    + "measuredCeiling to what the reserve was measured at.")
            }
        }
        // Adapter declarations (1.53.0): reported like FIT findings, never refused — a surface
        // whose declaration is incoherent refuses its adapter requests at pre-flight instead.
        for surface in registration.manifest.surfaces {
            guard let support = surface.adapters else { continue }
            var problems = support.validationProblems
            if !surface.adaptersMatchCapability {
                problems.append("declared on \(surface.capability.rawValue), which carries no adapters")
            }
            if support.binding == .loadTime, !(configuration is AdapterConfigured) {
                problems.append("load-time binding, but the configuration does not adopt "
                    + "AdapterConfigured — every adapter request will be refused")
            }
            if !problems.isEmpty {
                print("[Adapters] \(packageID) \(surface.name): " + problems.joined(separator: "; "))
            }
        }
        loadTimeAdapters[packageID] = nil
        packages[packageID] = Entry(registration: registration,
                                    configuration: configuration,
                                    persistent: split.persistent,
                                    transient: split.transient,
                                    scaling: scaling)
        for capability in admittedCapabilities {
            backing[capability, default: []].append(packageID)
            defaults[capability] = packageID
        }
        return packageID
    }

    /// A configuration's identity for the replacement check (AB-A-0109): its type plus sorted-key JSON.
    /// Every `PackageConfiguration` is `Codable`; `String(describing:)` covers one that fails to
    /// encode. Both sides are compared after the model-store stamp, so the stamp never differs.
    private static func describe(_ configuration: any PackageConfiguration) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(configuration),
              let json = String(data: data, encoding: .utf8)
        else { return String(describing: configuration) }
        return "\(type(of: configuration)) \(json)"
    }

    /// The capabilities currently backed by at least one registered package.
    public var registeredCapabilities: [Capability] { Array(backing.keys) }

    /// Every package backing a capability, in registration order.
    public func packages(for capability: Capability) -> [PackageID] {
        backing[capability] ?? []
    }

    /// The package a capability currently routes to by default.
    public func defaultPackage(for capability: Capability) -> PackageID? {
        defaults[capability]
    }

    /// Re-point a capability's default routing to one of its registered backers.
    public func setDefault(_ id: PackageID, for capability: Capability) throws {
        guard backing[capability]?.contains(id) == true else {
            throw EngineError.unknownPackage(capability, id)
        }
        defaults[capability] = id
    }

    /// A registered package's manifest (for Model-Manager UI / variant ranking).
    public func manifest(for id: PackageID) -> PackageManifest? {
        packages[id]?.registration.manifest
    }

    /// Observable memory state (budget / resident / available / pressure + per-package charge).
    public var memory: MemorySnapshot {
        // Per-capability view (API-stable): each resident package's charge is reported under
        // every capability it backs whose default is that package.
        var byCapability: [Capability: UInt64] = [:]
        for (capability, id) in defaults {
            if let bytes = residentFootprint[id] { byCapability[capability] = bytes }
        }
        let real = physFootprint()
        let realCeiling = realPressureCeiling
        // Reserve-aware available: budget − Σ persistent − one transient reserve − everything
        // external tenants declare (1.43.0). The package fields stay the packages' own.
        let reserve = packageTransientReserve()
        let external = externalDeclared()
        let used = governor.residentBytes &+ reserve &+ external.totalBytes
        let available = governor.budgetBytes > used ? governor.budgetBytes &- used : 0
        let held = governor.residentBytes &+ external.persistentBytes
        return MemorySnapshot(
            budgetBytes: governor.budgetBytes,
            residentBytes: governor.residentBytes,
            availableBytes: available,
            underPressure: Double(held) >= Double(governor.budgetBytes) * governor.highWatermark,
            residents: byCapability,
            realResidentBytes: real,
            underRealPressure: (real ?? 0) > realCeiling,
            transientReserveBytes: reserve,
            externalBytes: external.totalBytes,
            externalTenants: liveExternalTenants().reduce(into: [:]) { byID, tenant in
                let f = tenant.footprint
                let prior = byID[tenant.id] ?? .zero
                byID[tenant.id] = ExternalFootprint(
                    persistentBytes: prior.persistentBytes &+ f.persistentBytes,
                    transientBytes: prior.transientBytes &+ f.transientBytes)
            }
        )
    }

    // MARK: - External GPU tenants (contract 1.43.0, AB-R-0289 / AB-R-0292)

    /// Declare a non-package tenant of the GPU this engine shares — a Metal compositor, a
    /// renderer, anything in this process holding GPU memory the engine did not allocate. Until a
    /// tenant declares itself its memory is invisible to admission (AB-R-0289: a 24 MP document's
    /// ~1.36 GB left `admissibility` unchanged; only R-MEM-1 saw it, as unexplained footprint).
    ///
    /// **Accounting.** The tenant's `persistentBytes` count in residency like a package's weights.
    /// Its `transientBytes` are reserved IN ADDITION to the packages' one serialized transient —
    /// they do not compete for the max. The max rule rests on `@InferenceActor` serializing
    /// package runs: two package peaks never coexist. A tenant is not on that actor — a
    /// compositor's render (upload staging, readback) runs whenever the user scrolls, including
    /// during a model's activation peak — so folding it into the max would under-reserve by
    /// exactly the overlap case. Both flow into admission, `admissibility`, `prepare`,
    /// `machineFitAdvisory`, the `BudgetAware` stamp, and `memory` (`externalBytes`,
    /// `externalTenants`).
    ///
    /// **Shrink requests.** When an admission — a fresh load, or a run whose reserve no longer
    /// fits — finds the accounting over budget, the engine asks tenants FIRST, before evicting
    /// any package: a tenant's cache rebuilds in milliseconds, a model's weights in seconds to
    /// minutes. Tenants are asked largest-first for the remaining deficit, each bounded by
    /// `ExternalTenantPolicy.shrinkTimeout`, each at most once per admission; after each, the
    /// engine re-reads the DECLARATION (the handler must `update` before it returns). Then, if
    /// the working set cannot fit beside what the tenants still declare even with every package
    /// evicted, admission is refused with `EngineError.externalTenantsHoldMemory` before anything
    /// is evicted; otherwise the usual eviction ladder closes what remains. A handler that
    /// releases nothing costs one call, never a loop.
    ///
    /// **Real pressure (1.44.0, AB-A-0093).** The R-MEM-1 pass asks tenants first too: when the
    /// process's `phys_footprint` is over the high-watermark, tenants not yet asked in this
    /// admission are asked for the real overage before any idle resident is evicted. Their
    /// DECLARED drop during the admission is credited against the real reading — Metal returns a
    /// freed texture to `phys_footprint` only once the last command buffer holding it retires
    /// (≤ 250 ms, AB-A-0093), so an immediate re-read would see nothing and evict a model for
    /// memory that is already gone. The credit lasts one admission; the next re-reads fresh.
    /// From 1.45.0 a run on an already-resident package under real pressure asks tenants the same
    /// way, even when no admission happens (the steady state of one model beside a canvas). That
    /// path evicts nothing.
    ///
    /// **Why it is asked (1.46.0, AB-A-0097).** Register with a request-form handler
    /// (`ExternalShrinkRequestHandler`) to receive an `ExternalShrinkRequest`: the bytes, the
    /// `reason`, and the package. `.admission` — a package is being admitted (both passes of a
    /// fresh load, and a run whose reserve no longer fits the declared budget): a cache drop is
    /// what lets it in. `.runUnderRealPressure` — the 1.45.0 path above, on which nothing is
    /// loaded or evicted: shed only what will not be needed again on the next frame. The
    /// bytes-only `ExternalShrinkHandler` form is unchanged; it is wrapped and never sees the
    /// reason.
    ///
    /// **Not covered.** Tenant bytes are not wired (the HV1 tickets carry MLX allocations only).
    ///
    /// Registering an `id` that is already live withdraws the earlier tenant (the `register`
    /// replacement rule). Keep the returned handle: dropping it withdraws the tenant.
    public func registerExternalTenant(id: String,
                                       persistentBytes: UInt64 = 0,
                                       transientBytes: UInt64 = 0,
                                       onShrinkRequest: ExternalShrinkHandler? = nil)
        -> ExternalTenant
    {
        addExternalTenant(id: id, persistentBytes: persistentBytes,
                          transientBytes: transientBytes,
                          handler: ExternalShrinkRequest.wrap(onShrinkRequest))
    }

    /// `registerExternalTenant` with a request-form handler (1.46.0, AB-A-0097): the handler
    /// receives an `ExternalShrinkRequest` carrying the reason the engine is asking — an
    /// admission, or a resident run under real pressure — and the package, so the tenant can
    /// decide what is worth shedding. Everything else is the bytes-only form's contract.
    @_disfavoredOverload
    public func registerExternalTenant(id: String,
                                       persistentBytes: UInt64 = 0,
                                       transientBytes: UInt64 = 0,
                                       onShrinkRequest: ExternalShrinkRequestHandler?)
        -> ExternalTenant
    {
        addExternalTenant(id: id, persistentBytes: persistentBytes,
                          transientBytes: transientBytes, handler: onShrinkRequest)
    }

    private func addExternalTenant(id: String, persistentBytes: UInt64, transientBytes: UInt64,
                                   handler: ExternalShrinkRequestHandler?) -> ExternalTenant {
        pruneWithdrawnExternalTenants()
        for (token, state) in externalTenantStates where state.id == id {
            state.withdraw()
            externalTenantStates[token] = nil
        }
        let state = ExternalTenantState(
            id: id,
            footprint: ExternalFootprint(persistentBytes: persistentBytes,
                                         transientBytes: transientBytes),
            handler: handler)
        externalTenantClock &+= 1
        externalTenantStates[externalTenantClock] = state
        return ExternalTenant(state: state)
    }

    /// Each live external tenant's current declaration, by id.
    public var externalTenants: [String: ExternalFootprint] { memory.externalTenants }

    private func liveExternalTenants() -> [ExternalTenantState] {
        externalTenantStates.values.filter { !$0.isWithdrawn }
    }

    private func pruneWithdrawnExternalTenants() {
        externalTenantStates = externalTenantStates.filter { !$0.value.isWithdrawn }
    }

    /// Σ over live tenants, read fresh — the declaration is lock-guarded on the tenant's side, so
    /// this is the value as of THIS accounting step.
    private func externalDeclared() -> ExternalFootprint {
        externalTenantStates.values.reduce(into: ExternalFootprint.zero) { sum, state in
            let f = state.footprint   // `.zero` once withdrawn
            sum.persistentBytes &+= f.persistentBytes
            sum.transientBytes &+= f.transientBytes
        }
    }

    /// What one admission has asked of its external tenants (1.44.0): who was asked — each at most
    /// once per admission, across the declared-byte pass and the R-MEM-1 pass — and the
    /// declared bytes they dropped, which R-MEM-1 credits against a `phys_footprint` reading that
    /// has not caught up yet. Since 1.46.0 it also carries why the tenants are asked and for which
    /// package, which every request it makes passes on (AB-A-0097).
    struct ExternalShrinkLedger {
        let reason: ExternalShrinkRequest.Reason
        let package: PackageID?
        var asked: Set<ObjectIdentifier> = []
        var releasedBytes: UInt64 = 0
        /// Whether the R-MEM-1 pass has made its one round of requests.
        var askedUnderRealPressure = false
    }

    /// Ask tenants for `deficit` bytes, largest declaration first, until the declared drop covers
    /// it or every tenant with a handler has been asked once. Tenants the `ledger` shows as asked
    /// in this admission are skipped; the declared drop is added to it. Each request carries the
    /// ledger's reason and package (1.46.0). Bounded per call by the
    /// policy's timeout; never loops on a tenant that releases nothing.
    private func requestExternalShrink(_ deficit: UInt64,
                                       ledger: inout ExternalShrinkLedger) async {
        pruneWithdrawnExternalTenants()
        var remaining = deficit
        let tenants = MemoryPolicy.shrinkOrder(
            liveExternalTenants().filter { !ledger.asked.contains(ObjectIdentifier($0)) },
            footprint: \.footprint)
        for tenant in tenants where remaining > 0 {
            guard let handler = tenant.handler else { continue }
            ledger.asked.insert(ObjectIdentifier(tenant))
            let before = tenant.footprint.totalBytes
            let request = ExternalShrinkRequest(requestedBytes: remaining, reason: ledger.reason,
                                                package: ledger.package)
            let reported = await ExternalShrinkCall.run(
                handler, request: request, timeout: externalTenantPolicy.shrinkTimeout)
            let after = tenant.footprint.totalBytes
            let released = before > after ? before - after : 0
            if let reported, reported > released {
                print("[ExternalTenant] \(tenant.id) reported releasing \(reported) B but its "
                    + "declaration dropped \(released) B — the declaration is what admission "
                    + "counts; update() before returning from the shrink handler.")
            } else if reported == nil {
                print("[ExternalTenant] \(tenant.id) shrink request timed out after "
                    + "\(externalTenantPolicy.shrinkTimeout); counting its declaration as-is.")
            }
            remaining = remaining > released ? remaining - released : 0
            ledger.releasedBytes &+= released
        }
    }

    /// The external-tenant step of an admission (1.43.0), run BEFORE any package is evicted:
    /// ask tenants for the deficit, then refuse when the working set cannot fit beside what they
    /// still declare even with every package gone — evicting residents only to refuse would
    /// throw away weights for nothing. When no tenant is registered this is free and never
    /// throws. Returns the admission's ledger, which `makeHeadroom`'s R-MEM-1 pass continues —
    /// so both passes ask with `.admission` for `id`.
    private func claimFromExternalTenants(persistent p: UInt64, transient t: UInt64,
                                          keeping id: PackageID) async throws
        -> ExternalShrinkLedger
    {
        var ledger = ExternalShrinkLedger(reason: .admission, package: id)
        guard !externalTenantStates.isEmpty else { return ledger }
        let policy = memoryPolicy
        let admission = MemoryAdmission(tenant: id.rawValue, persistentBytes: p, transientBytes: t)
        let deficit = policy.externalTenantDeficit(admission, in: memoryState())
        if deficit > 0 {
            await requestExternalShrink(deficit, ledger: &ledger)
        }
        if let refusal = policy.externalRefusal(admission, in: memoryState()) {
            throw EngineError(refusal)
        }
        return ledger
    }

    /// Resident packages and the bytes charged for each (the package-keyed memory view).
    public var residentPackages: [PackageID: UInt64] { residentFootprint }

    /// Evaluate requirements against the device (C10) + current memory budget **without loading** —
    /// for surfacing "what can this machine run?" and for a Model Manager to rank variants.
    ///
    /// Pass `quant`/`hint` to evaluate the **selected** variant (the same footprint a real
    /// registration of that config would charge) rather than the variant-agnostic largest-that-fits
    /// survey — closing the static-manifest-vs-configured-variant gap on the admissibility side. Both
    /// default to `nil`, so `admissibility(for: requirements)` keeps the survey behavior.
    public func admissibility(for requirements: RequirementsManifest,
                              quant: Quant? = nil,
                              hint: UInt64? = nil,
                              transientHint: UInt64? = nil) -> Admissibility {
        let split = governor.footprintSplit(for: requirements, quant: quant,
                                            persistentHint: hint, transientHint: transientHint)
        let ownPeak = split.persistent &+ split.transient                       // weights + its scratch
        // Right-now fit under the serialized-inference accounting (none excluded — it isn't resident).
        let required = residency() &+ split.persistent &+ transientReserve(extra: split.transient)
        return Admissibility(
            eligibility: deviceProfile.eligibility(for: requirements),
            footprint: ownPeak,
            fitsBudget: ownPeak <= governor.budgetBytes,
            fitsAvailable: required <= governor.budgetBytes
        )
    }

    /// Does a surface's declared `quantFloor` admit this configuration's quant? `nil` floor always
    /// admits; a config with no declared quant (`QuantConfigured` not adopted) can't be judged, so
    /// it admits too — the floor is a declaration-vs-declaration check, never a guess.
    static func meetsSurfaceFloor(_ surface: ToolDescriptor, quant: Quant?) -> Bool {
        guard let floor = surface.quantFloor, let quant else { return true }
        return quant.meets(floor: floor)
    }

    /// Per-surface admissibility (3.2): the config-aware verdict for ONE capability of a package.
    ///
    /// Identical to `admissibility(for:configuration:)` except that a surface whose declared
    /// `ToolDescriptor.quantFloor` outranks the configuration's quant reports
    /// `.quantBelowSurfaceFloor` — the seam a Model Manager uses to see that an int4 config backs a
    /// package's analysis surface but not its generation surface.
    public func admissibility(for manifest: PackageManifest,
                              configuration: any PackageConfiguration,
                              capability: Capability) -> Admissibility {
        let base = admissibility(for: manifest.requirements, configuration: configuration)
        let quant = (configuration as? QuantConfigured)?.quant
        guard let surface = manifest.surfaces.first(where: { $0.capability == capability }),
              let floor = surface.quantFloor, let quant, !quant.meets(floor: floor)
        else { return base }
        return Admissibility(
            eligibility: .quantBelowSurfaceFloor(capability: capability, required: floor,
                                                 selected: quant),
            footprint: base.footprint,
            fitsBudget: base.fitsBudget,
            fitsAvailable: base.fitsAvailable)
    }

    /// Config-aware admissibility: evaluate exactly the variant a given configuration would load,
    /// reading its `QuantConfigured` quant and `FootprintConfigured` hints (persistent + transient) the
    /// same way `register` does. The ergonomic seam for a Model Manager ranking a concrete configuration.
    public func admissibility(for requirements: RequirementsManifest,
                              configuration: any PackageConfiguration) -> Admissibility {
        let fc = configuration as? FootprintConfigured
        return admissibility(for: requirements,
                             quant: (configuration as? QuantConfigured)?.quant,
                             hint: fc?.residentBytesHint,
                             transientHint: fc?.peakActivationBytesHint)
    }

    /// Admit + run one request: resolve the package for `request.capability` (the capability's
    /// default, or `package` when the caller selects a specific module), lazily construct and
    /// page it in (evicting LRU residents if needed), then run on the `InferenceActor`.
    ///
    /// **Two cancellation lanes** (V3, run-lifecycle program — the `ModelPackage.run` contract
    /// made real):
    /// - **User cancel** — the sanctioned app seam is *cancelling the `Task` that wraps this
    ///   call*. The engine forwards that cancellation into the run (structured propagation via
    ///   a cancellation handler on the engine-scoped run task), the package's cooperative
    ///   checkpoints throw, and the `CancellationError` surfaces to the caller **unchanged**
    ///   (classify it `.cancelled`, not failed).
    /// - **Governor preemption** — when a queued contender can't fit after idle-LRU eviction,
    ///   the governor may cancel this run as a *last resort* (see `PreemptionPolicy`). The
    ///   engine marks the run-handle preempted *before* cancelling, so the same
    ///   `CancellationError` is recognized as its own doing and the request is **requeued**
    ///   through normal admission — the caller keeps awaiting and eventually gets a genuine
    ///   response. Repeated preemption is bounded by `PreemptionPolicy.maxRequeues`, degrading
    ///   to `EngineError.preemptionRetryExhausted`. If the caller cancels *while* a preemption
    ///   is in flight, the user lane wins: `CancellationError` surfaces, nothing requeues.
    ///   A requeued attempt never preempts others — it waits — so two requests can't
    ///   preempt-ping-pong.
    ///
    /// **Pool hygiene runs on every outcome of every attempt** (V1): a run that throws — a user
    /// cancel, a governor preemption, or a genuine failure — has already churned the GPU buffer
    /// pool, so it still counts toward `trimEveryRuns`; a cancelled/preempted run whose package
    /// declares a large transient peak additionally trims the pool right now
    /// (`GPUCacheConfiguration.trimAfterCancelBytes` — the LTX-scale multi-GB mid-denoise
    /// abandonment case). A thrown run also still `touch`es LRU recency — deliberate: its
    /// weights are hot and the measured post-cancel pattern is an immediate re-run (the LTX
    /// cancel→re-run recovery). Genuine errors propagate to the caller unchanged.
    ///
    /// **Per-run progress** (1.51.0): a `RunProgress.sink` the caller binds around this call
    /// receives every `RunPhaseReport` of this request, synchronously and in order, alongside
    /// `runProgress`. A governor requeue reports `RunPhase.requeue` to it before the request
    /// waits to be re-admitted.
    public func run(_ request: any CapabilityRequest,
                    package: PackageID? = nil) async throws -> any CapabilityResponse {
        // `STTSessionRequest` is a `CapabilityRequest` so that ONE declared-control pre-flight
        // covers both entry points (contract 1.39.0). The cost is that it type-checks here;
        // this is the signpost, so a caller never gets `unsupportedCapability(.stt)` from a
        // package that plainly supports `.stt`.
        if request is STTSessionRequest {
            throw PackageError.unsupportedRequestFeature(
                "STTSessionRequest opens a LIVE transcription session — call "
                    + "MLXServeEngine.transcribeLive(_:package:). run(_:) transcribes one "
                    + "complete utterance and takes an STTRequest")
        }
        let capability = request.capability
        let id = try resolveRoute(request, package)
        try preflight(request, id: id)
        // Adapters (1.53.0): fetch + hash-check what the request names, OUTSIDE the admission
        // gate (a download can take minutes), and stamp the package-facing `resolvedAdapters`.
        let request = try await resolveAdapters(request, id: id)
        // Read on the caller's task, before runAttempt rebinds the task-local for the package.
        let callerSink = RunProgress.sink
        var requeues = 0
        while true {
            // A user cancel that lands between attempts (e.g. during a requeue wait, where the
            // in-flight awaits are not cancellation-responsive) surfaces here, at the next
            // admission boundary.
            try Task.checkCancellation()
            let conduct: AdmissionConduct = !preemption.enabled ? .idleOnly
                : (requeues == 0 ? .preempting : .waiting)
            switch try await runAttempt(request, id: id, capability: capability, conduct: conduct,
                                        callerSink: callerSink) {
            case .response(let response):
                return response
            case .preempted:
                requeues += 1
                guard requeues <= preemption.maxRequeues else {
                    throw EngineError.preemptionRetryExhausted(requeues: requeues)
                }
                callerSink?(RunPhaseReport(phase: .requeue, step: requeues,
                                           totalSteps: preemption.maxRequeues))
                // Queue behavior on requeue: let the in-flight runs (including the admission
                // that preempted us) finish before re-admitting, rather than contending for
                // residency they hold.
                await drainActiveRuns()
            }
        }
    }

    private enum RunAttemptOutcome {
        case response(any CapabilityResponse)
        case preempted
    }

    /// One admission + execution attempt. Admission (residency + run-handle registration) runs
    /// inside the admission gate; the package's `run()` executes in an engine-scoped task — the
    /// run-handle the governor can cancel — while a cancellation handler keeps the caller's own
    /// cancellation structurally propagating into it.
    private func runAttempt(_ request: any CapabilityRequest,
                            id: PackageID,
                            capability: Capability,
                            conduct: AdmissionConduct,
                            callerSink: RunProgress.Sink?) async throws -> RunAttemptOutcome {
        // What THIS run reserves (1.42.0): the scalar, or the declared model at the mapped
        // workload when that is larger. Sized before admission so the headroom is made for it.
        let reserve = runReserve(for: request, id: id)
        await lockAdmission()
        let instance: any ModelPackage
        do {
            await reconcileLoadTimeAdapters(request, id: id)
            instance = try await resident(id, conduct: conduct, reserve: reserve)
        } catch {
            unlockAdmission()
            throw error
        }

        // Bind the ambient run-progress sink around the package's run() — the run-time mirror
        // of the WeightDownloadProgress binding in resident() (V2). Reports land on the
        // observable `runProgress` monitor, on the run-handle (the governor's preemption-
        // policy signal) and on the caller's own sink (1.51.0). Task-local, so the binding
        // scopes to exactly this attempt; cleared on EVERY exit (return, throw, cancel): no run
        // in flight must read as nil.
        let pkg = id.description
        runTokenClock &+= 1
        let token = runTokenClock
        let sink = makeRunSink(capability: capability, package: pkg, token: token,
                               forwardingTo: callerSink)
        // The `.active` wired ticket (HV1) scopes to exactly this attempt's run task: the wired
        // limit rises to Σ reservations + this transient while the package computes, and the
        // pairing survives all three exits (return / throw / cancel — including governor
        // preemption, whose CancellationError takes the catch path inside the wrapper).
        let wiredTicket = makeActiveWiredTicket(transientBytes: reserve.transient)
        let task = Task {
            try await withActiveWiredTicket(wiredTicket) {
                try await RunProgress.$sink.withValue(sink) {
                    try await instance.run(request)
                }
            }
        }
        activeRuns[token] = ActiveRun(id: id, task: task, transientBytes: reserve.transient)
        gpuAnnouncer?.begin(pkg) // fleet GPU lock: a run is in flight (1.69.0)
        unlockAdmission()

        defer {
            activeRuns[token] = nil
            gpuAnnouncer?.end(pkg)
            Task { @MainActor [runProgress] in
                runProgress.clear(capability, package: pkg)
            }
        }
        do {
            let response = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel() // the user lane: caller's Task cancel → the run-handle
            }
            touch(id) // mark recently used after a completed run
            noteRunForTrimPolicy()
            return .response(response)
        } catch {
            touch(id) // hot weights + likely re-run — keep the package most-recently-used
            noteRunForTrimPolicy()
            if error is CancellationError {
                noteCancelledRun(transientBytes: activeRuns[token]?.transientBytes ?? 0)
                // Engine-initiated AND the caller still wants the result → requeue. If the
                // caller cancelled too (or instead), the user lane wins and `.cancelled`
                // surfaces below.
                if activeRuns[token]?.preempted == true, !Task.isCancelled {
                    return .preempted
                }
            }
            throw error
        }
    }

    // MARK: - Streaming (contract 1.25.0, ENGINE-NEEDS N2)

    /// Admit + stream one TTS request through a `StreamEmitting` package (contract 1.25.0).
    ///
    /// Returns immediately; admission (residency, license/eligibility raised at register-time,
    /// memory) runs inside the spawned run task, and **every** failure — admission errors,
    /// run errors, the caller's own cancellation, governor preemption — surfaces as the chunk
    /// stream's terminal throw (the single error channel). `completion` resolves to the same
    /// aggregated `.wav` response `run()` would have produced, after the last chunk.
    ///
    /// Semantics (see `ContractVersion` 1.25.0):
    /// - **Consume the stream.** An abandoned stream (dropped handle / cancelled iteration)
    ///   cancels the underlying run — no orphan GPU work. Completion-only callers use `run()`.
    /// - **Non-requeueable:** governor preemption surfaces as `EngineError.streamPreempted`
    ///   (retryable), never a `CancellationError` the caller didn't cause.
    /// - Buffering defaults to `.unbounded`: dropping audio is corruption; the bound is
    ///   ~176 KB/s of float PCM, capped by utterance length.
    public nonisolated func stream(
        _ request: TTSRequest,
        package: PackageID? = nil,
        bufferingPolicy: AsyncThrowingStream<TTSStreamChunk, Error>.Continuation.BufferingPolicy = .unbounded
    ) -> TTSStreamHandle {
        let (chunks, continuation) = AsyncThrowingStream.makeStream(
            of: TTSStreamChunk.self, bufferingPolicy: bufferingPolicy)
        // The sink bound around this call gets the stream's reports too, as on `run` (1.51.0).
        let callerSink = RunProgress.sink
        let runTask = Task {
            try await self.streamAttempt(request, package: package, continuation: continuation,
                                         callerSink: callerSink)
        }
        continuation.onTermination = { @Sendable reason in
            // Consumer stopped iterating / dropped the stream → cancel the run. `.finished`
            // (engine-side finish) must NOT cancel — the completion task may still be awaited.
            if case .cancelled = reason { runTask.cancel() }
        }
        let completion = Task { () throws -> TTSResponse in
            guard let response = try await runTask.value as? TTSResponse else {
                // A StreamEmitting TTS package that returns a non-TTS response is a package
                // bug; surface it legibly rather than trapping.
                throw PackageError.unsupportedCapability(request.capability)
            }
            return response
        }
        return TTSStreamHandle(chunks: chunks, completion: completion,
                               onCancel: { runTask.cancel() })
    }

    /// One admission + streaming execution (no requeue loop — streams are non-requeueable).
    /// Mirrors `runAttempt`: admission gate → resident → sink binding → run-handle →
    /// cancellation handler → LRU touch + pool hygiene → classification; finishes the consumer
    /// stream on every exit.
    private func streamAttempt(
        _ request: any CapabilityRequest,
        package: PackageID?,
        continuation: AsyncThrowingStream<TTSStreamChunk, Error>.Continuation,
        callerSink: RunProgress.Sink?
    ) async throws -> any CapabilityResponse {
        let capability = request.capability
        do {
            try Task.checkCancellation()   // entry boundary (caller may cancel pre-admission)
            let id = try resolve(capability, package)
            try preflight(request, id: id)
            let reserve = runReserve(for: request, id: id)   // 1.42.0, as in runAttempt

            await lockAdmission()
            let instance: any ModelPackage
            do {
                instance = try await resident(
                    id, conduct: preemption.enabled ? .preempting : .idleOnly, reserve: reserve)
            } catch {
                unlockAdmission()
                throw error
            }
            guard let streamer = instance as? any StreamEmitting else {
                unlockAdmission()
                throw EngineError.streamingUnsupported(id)
            }

            let pkg = id.description
            runTokenClock &+= 1
            let token = runTokenClock
            let sink = makeRunSink(capability: capability, package: pkg, token: token,
                                   forwardingTo: callerSink)
            // Same `.active` wired-ticket scope as `runAttempt` (HV1) — a stream is one
            // serialized inference with a chunked delivery surface.
            let wiredTicket = makeActiveWiredTicket(transientBytes: reserve.transient)
            let task = Task {
                try await withActiveWiredTicket(wiredTicket) {
                    try await RunProgress.$sink.withValue(sink) {
                        try await streamer.runStream(request) { chunk in
                            continuation.yield(chunk)
                        }
                    }
                }
            }
            activeRuns[token] = ActiveRun(id: id, task: task, transientBytes: reserve.transient)
            gpuAnnouncer?.begin(pkg) // fleet GPU lock: a stream is in flight (1.69.0)
            unlockAdmission()

            defer {
                activeRuns[token] = nil
                gpuAnnouncer?.end(pkg)
                Task { @MainActor [runProgress] in
                    runProgress.clear(capability, package: pkg)
                }
            }
            do {
                let response = try await withTaskCancellationHandler {
                    try await task.value
                } onCancel: {
                    task.cancel() // user lane: caller / onTermination cancel → the run-handle
                }
                touch(id)
                noteRunForTrimPolicy()
                continuation.finish()
                return response
            } catch {
                touch(id) // hot weights + likely retry — keep most-recently-used
                noteRunForTrimPolicy()
                var surfaced = error
                if error is CancellationError {
                    noteCancelledRun(transientBytes: activeRuns[token]?.transientBytes ?? 0)
                    // Governor preemption (marked before its cancel) with the caller still
                    // interested → the distinguishable, retryable streamPreempted. If the
                    // caller cancelled too, the user lane wins and CancellationError surfaces.
                    if activeRuns[token]?.preempted == true, !Task.isCancelled {
                        surfaced = EngineError.streamPreempted(id)
                    }
                }
                continuation.finish(throwing: surfaced)
                throw surfaced
            }
        } catch {
            // Admission-path failures (resolve/resident/unsupported/pre-admission cancel):
            // route through the stream too — the single error channel. finish() after a
            // finish(throwing:) inside the inner path is a no-op, so this is safe on all exits.
            continuation.finish(throwing: error)
            throw error
        }
    }

    // MARK: - Live transcription (contract 1.39.0, companion N2)

    /// Open a live transcription session on a `LiveTranscribing` package — the plane for audio
    /// that is **still arriving** (contract 1.39.0, AB-D-0069).
    ///
    /// Unlike `stream()` this is `async throws` and admits BEFORE it returns: there is nothing
    /// useful a caller can do with a session that does not exist yet, and buffering audio against
    /// a pending admission would only move the back-pressure problem into the caller.
    ///
    /// Semantics:
    /// - **Residency is held for the session's lifetime** and counts for admission, but the
    ///   session does NOT occupy `@InferenceActor` between buffers — the package's driver hops on
    ///   per buffer. That is the whole reason this is not `StreamEmitting`.
    /// - **Non-requeueable.** The governor may end a session to reclaim memory, but only after
    ///   idle residents and in-flight batch runs (which requeue and lose nothing); it surfaces as
    ///   `EngineError.livePreempted`, never a `CancellationError` the caller did not cause.
    /// - **Abandoning the handle ends the session** (the abandoned-stream rule), and a handle
    ///   dropped without iterating is caught by the idle watchdog
    ///   (`LiveSessionPolicy.idleTimeout` → `EngineError.liveSessionIdle`).
    /// - The declared-control pre-flight runs here exactly as it does on `run()`: an
    ///   undeclared `context` is refused before admission.
    /// - **A planned session (`STTSessionRequest.plannedDuration`, 1.47.0)** is refused before
    ///   admission when its package maps the plan past the declared ceiling
    ///   (`workloadExceedsDeclaredCeiling`, the shared `preflight`); is admitted against
    ///   `runReserve(for:id:)` — `max(scalar, projectedBytes(at: plan))` — and holds that reserve
    ///   until it ends, refused with `workloadExceedsMemoryBudget` when the package plus that
    ///   reserve cannot fit the budget even alone; and is `finish()`ed by the engine when its
    ///   accepted audio reaches the plan (`STTLiveHandle.endReason == .reachedPlannedDuration`).
    ///   A plan that is not positive and finite is refused before admission. `nil` changes
    ///   nothing: the session opens exactly as before 1.47.0.
    ///
    /// Per-buffer compute runs under the package's residency wired reservation, not under an
    /// `.active` ticket: the engine does not bracket a session's inference, so it has no window
    /// to scope one to.
    public func transcribeLive(_ request: STTSessionRequest,
                               package: PackageID? = nil) async throws -> STTLiveHandle {
        try Task.checkCancellation()
        let id = try resolve(.stt, package)
        if let planned = request.plannedDuration, !(planned.isFinite && planned > 0) {
            // Before `preflight`: a NaN plan would otherwise reach the ceiling check and be
            // refused as a workload of NaN seconds, and a non-positive one would open a session
            // that ends at its first push.
            throw PackageError.unsupportedRequestFeature(
                "plannedDuration \(planned) — a plan is a positive, finite number of seconds of "
                    + "audio; pass nil for an open-ended session")
        }
        try preflight(request, id: id)
        // The advertisement half of LIV-1, enforced before anything is loaded: a package whose
        // surface does not declare a discipline has no live plane to open, even if the type
        // happens to conform.
        guard declaredLiveDiscipline(id) != nil else {
            throw EngineError.liveTranscriptionUnsupported(id)
        }
        // What THIS session reserves for its lifetime (1.47.0): the 1.42.0 per-run rule at the
        // plan. An open-ended session passes no reserve, so its admission is exactly the 1.39.0
        // one: it rides the package's idle scalar.
        let reserve = request.plannedDuration == nil ? nil : runReserve(for: request, id: id)

        await lockAdmission()
        let session: any STTSession
        do {
            let instance = try await resident(
                id, conduct: preemption.enabled ? .preempting : .idleOnly, reserve: reserve)
            guard let live = instance as? any LiveTranscribing else {
                throw EngineError.liveTranscriptionUnsupported(id)
            }
            session = try await live.startLiveTranscription(request)
        } catch {
            unlockAdmission()
            throw error
        }

        runTokenClock &+= 1
        let token = runTokenClock
        let activity = LiveActivityClock()
        let gate = LivePlanGate(plannedSeconds: request.plannedDuration)
        let (updates, continuation) = AsyncThrowingStream.makeStream(of: STTStreamChunk.self)

        // No `await` from here to the `liveSessions[token] =` below: the actor cannot be
        // re-entered mid-sequence, so the pump can never reach `finishLiveSession` before the
        // record it tears down exists.
        let pump = Task { [weak self] in
            var failure: (any Error)?
            do {
                for try await chunk in session.updates { continuation.yield(chunk) }
            } catch {
                failure = error
            }
            // Classify on the actor: an engine-initiated end marked the record BEFORE cancelling
            // the session, so preemption and the idle watchdog surface as themselves rather than
            // as the `CancellationError` the package raised on their behalf.
            let surfaced = await self?.finishLiveSession(token, failure: failure) ?? failure
            if let surfaced {
                continuation.finish(throwing: surfaced)
            } else {
                // Recorded BEFORE the stream ends, so a consumer reading `endReason` after its
                // `for try await` loop always sees it.
                gate.noteEndedCleanly()
                continuation.finish()
            }
        }
        continuation.onTermination = { @Sendable reason in
            // Consumer dropped the stream / cancelled its iteration → end the session.
            // `.finished` is our own terminal yield and must not re-enter cancel.
            if case .cancelled = reason { session.cancel() }
        }

        let policy = liveSessionPolicy
        let watchdog: Task<Void, Never>? = policy.idleTimeout > 0
            ? Task { [weak self] in
                let interval = UInt64(max(0.05, policy.idleCheckInterval) * 1_000_000_000)
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: interval)
                    if Task.isCancelled { return }
                    guard activity.idleSeconds > policy.idleTimeout else { continue }
                    await self?.endLiveSession(token, with: .liveSessionIdle(id))
                    return
                }
            }
            : nil

        liveSessions[token] = LiveSessionRecord(
            id: id, session: session, pump: pump, watchdog: watchdog, activity: activity,
            reservedTransientBytes: reserve?.transient ?? 0)
        touch(id)
        unlockAdmission()

        return STTLiveHandle(
            updates: updates,
            // From the SESSION, not the descriptor: the session is what produces the chunks, so
            // if the two ever disagree the handle tells the truth and LIV-1 catches the lie.
            discipline: session.discipline,
            maxBufferedSeconds: session.maxBufferedSeconds,
            expectedSampleRate: session.expectedSampleRate,
            onPush: { samples, rate in
                activity.touch()
                let (outcome, reachedPlan) = gate.push(samples, sampleRate: rate, into: session)
                if reachedPlan {
                    // The engine's end at the plan (1.47.0): an ordinary `finish()`, so the tail is
                    // flushed and the final chunk delivered. Called off the audio thread, because
                    // `finish()` is not held to `push`'s copy-only rule. The gate already answers
                    // `.ended` to every push that arrives before this runs.
                    Task.detached { session.finish() }
                }
                return outcome
            },
            onFinish: {
                gate.noteCallerFinish()
                session.finish()
            },
            onCancel: { session.cancel() },
            endReason: { gate.endReason })
    }

    /// The `liveDiscipline` declared by `id`'s `stt` surface, or nil when it declares none.
    private func declaredLiveDiscipline(_ id: PackageID) -> STTStreamDiscipline? {
        packages[id]?.registration.manifest.surfaces
            .first(where: { $0.capability == .stt })?.sttControls?.liveDiscipline
    }

    /// Number of open live sessions — internal observability for the engine's own tests.
    var openLiveSessionCount: Int { liveSessions.count }

    /// Tear down one session's bookkeeping as its pump ends, and say what the caller should see.
    /// Returns the engine's own reason when the engine ended it, otherwise whatever the package
    /// raised (nil = a clean `finish()`).
    private func finishLiveSession(_ token: UInt64, failure: (any Error)?) -> (any Error)? {
        guard let record = liveSessions.removeValue(forKey: token) else { return failure }
        record.watchdog?.cancel()
        touch(record.id)   // hot weights, and a dictation UI's next session is imminent
        return record.endedBy ?? failure
    }

    /// End a session on the engine's initiative. Marks the reason first so the pump classifies
    /// correctly, then cancels — the `ActiveRun.preempted` sequence, transposed.
    private func endLiveSession(_ token: UInt64, with error: EngineError) {
        guard let record = liveSessions[token] else { return }
        liveSessions[token]?.endedBy = error
        record.session.cancel()
    }

    /// End every open session on `id` and wait for their pumps, so a caller that evicts a
    /// package never races an in-flight chunk into a stream whose model is gone.
    private func endLiveSessions(for id: PackageID, with error: EngineError) async {
        for token in liveSessions.filter({ $0.value.id == id }).map(\.key) {
            guard let pump = liveSessions[token]?.pump else { continue }
            endLiveSession(token, with: error)
            await pump.value
        }
    }

    /// Last-resort reclaim of a live session's residency. Unlike `reclaimActiveRun` there is no
    /// `.waiting` variant: a session ends when the speaker stops, which is not a wait the
    /// admission path can make.
    private func reclaimLiveSession(_ token: UInt64) async {
        guard let record = liveSessions[token] else { return }
        endLiveSession(token, with: .livePreempted(record.id))
        await record.pump.value
        await evictResident(record.id)
    }

    /// The sink bound around one attempt's `run()` / `runStream()`. Each report goes to the
    /// caller's sink first — synchronously, on the run loop, so the host sees reports in order
    /// (1.51.0) — then to the `runProgress` monitor and the run-handle.
    private func makeRunSink(capability: Capability, package pkg: String, token: UInt64,
                             forwardingTo callerSink: RunProgress.Sink?) -> RunProgress.Sink {
        { [runProgress] report in
            callerSink?(report)
            Task { @MainActor in
                runProgress.update(capability, package: pkg, to: report)
            }
            Task { await self.noteRunProgress(token: token, report: report) }
        }
    }

    /// Record a run's latest phase report on its handle (the preemption-policy signal).
    private func noteRunProgress(token: UInt64, report: RunPhaseReport) {
        activeRuns[token]?.latestReport = report
    }

    /// Internal observability for offline tests: the latest phase report an in-flight run of
    /// `id` has delivered to the preemption policy (nil = no active run, or no report landed).
    func activeRunLatestReport(for id: PackageID) -> RunPhaseReport? {
        activeRuns.values.first { $0.id == id }?.latestReport
    }

    /// Await completion of every currently in-flight run (snapshot; runs started later are not
    /// waited). Cheap when nothing is running.
    private func drainActiveRuns() async {
        for run in activeRuns.values {
            _ = try? await run.task.value
        }
    }

    // MARK: - Admission gate (V3)

    /// Acquire the admission critical section. FIFO-ish: each `unlockAdmission` wakes one
    /// waiter, which re-checks and claims the gate.
    private func lockAdmission() async {
        while admissionLocked {
            await withCheckedContinuation { admissionWaiters.append($0) }
        }
        admissionLocked = true
    }

    private func unlockAdmission() {
        admissionLocked = false
        if !admissionWaiters.isEmpty { admissionWaiters.removeFirst().resume() }
    }

    /// The `trimEveryRuns` knob: drop the buffer pool after every N runs (returned or thrown).
    private func noteRunForTrimPolicy() {
        guard let every = gpuCache.trimEveryRuns, every > 0 else { return }
        runsSinceTrim += 1
        if runsSinceTrim >= every {
            runsSinceTrim = 0
            performPolicyTrim()
        }
    }

    /// The `trimAfterCancelBytes` knob: a cancelled run abandoned its in-flight activations
    /// into the pool, so when the package's resolved transient peak says those are big,
    /// return them to the OS now rather than waiting for the next managed-limit rollover.
    /// Takes the bytes (carried on the run-handle) rather than a package id: on the preempt
    /// path the victim's `residentTransient` entry is already gone by eviction time.
    private func noteCancelledRun(transientBytes: UInt64) {
        guard let threshold = gpuCache.trimAfterCancelBytes,
              transientBytes >= threshold else { return }
        performPolicyTrim()
    }

    /// One engine-policy pool trim: count it (offline-test observable), then best-effort drop
    /// the pool (no-op in a process that can't initialize MLX's Metal device).
    private func performPolicyTrim() {
        policyTrimCount += 1
        try? MLX.withError { Memory.clearCache() }
    }

    /// Ensure the package for a capability is constructed + loaded, returning it. Warms a model
    /// (and applies memory admission) before the first `run`. Prepare never preempts a running
    /// inference — warming is not worth throwing away in-flight work (v1 idle-LRU semantics).
    @discardableResult
    public func prepare(_ capability: Capability,
                        package: PackageID? = nil) async throws -> any ModelPackage {
        let id = try resolve(capability, package)
        await lockAdmission()
        defer { unlockAdmission() }
        return try await resident(id)
    }

    /// Evict a capability's resident instance (`unload()` + release its budget); the registration
    /// remains so it can be admitted again later. Pass `package` to evict a specific backer;
    /// otherwise the capability's default is evicted.
    public func evict(_ capability: Capability, package: PackageID? = nil) async {
        guard let id = package ?? defaults[capability] else { return }
        await evictResident(id)
    }

    /// Evict a specific package's resident instance regardless of capability routing.
    public func evict(package id: PackageID) async {
        await evictResident(id)
    }

    // MARK: - Download-only materialization (1.57.0, AB-A-0206 item 2)

    /// Download a registered package's missing weights into the model store, and stop: the
    /// package is not constructed, not loaded and not charged to the governor. The download half
    /// of `prepare`, resolved the same way (the registered configuration's `WeightSourcing` lane,
    /// the store root stamped at `register()`, the MS-2 missing-set probe, the MS-3 disk
    /// precheck), so a later `prepare` finds nothing to fetch.
    ///
    /// - Progress: `PreparationMonitor` reports `.downloading(fraction:bytesPerSecond:)` (also on
    ///   `preparation.events()`), and `progress`, when given, receives the same byte-weighted
    ///   reports. Afterwards the phase returns to `.idle` (on disk, not resident) unless the
    ///   package was resident already, whose phase is left alone.
    /// - Cancel: cancel the calling task. Large files keep their chunk ledger, so the next
    ///   `materialize` or `prepare` resumes rather than restarts.
    /// - Concurrency: a `prepare` of the same package while this runs waits for it; a second
    ///   `materialize` joins the first.
    /// - Errors name the repo, revision and URL (`WeightMaterializer.MaterializeError.source`).
    ///
    /// - Throws: `.packageNotRegistered`; `.materializationUnavailable` for a `SelfMaterializing`
    ///   or undeclared configuration, no model store, or a source still missing afterwards;
    ///   `.insufficientDisk`; the materializer's error.
    @discardableResult
    public func materialize(package id: PackageID,
                            progress: WeightDownloadProgress.Sink? = nil) async throws -> MaterializationReport {
        guard let entry = packages[id] else { throw EngineError.packageNotRegistered(id) }
        let configuration = entry.configuration
        let pkg = id.description
        let caps = entry.registration.manifest.capabilities
        let root = modelStore.root

        guard let sourcing = configuration as? WeightSourcing else {
            if configuration is BundledWeightSourcing, !(configuration is SelfMaterializing) {
                return MaterializationReport(packageID: pkg, storeRoot: root,
                                             materialization: .bundled,
                                             downloaded: [], alreadyPresent: [])
            }
            throw EngineError.materializationUnavailable(id, reason: configuration is SelfMaterializing
                ? "the configuration is SelfMaterializing: the package downloads inside load(), so prepare() is the only way to fetch it"
                : "the configuration declares no WeightSourcing, so the engine does not know what to fetch; prepare() fetches through the package's own cache")
        }
        guard !(configuration is SelfMaterializing) else {
            throw EngineError.materializationUnavailable(id, reason:
                "the configuration is SelfMaterializing: the package downloads inside load(), so prepare() is the only way to fetch it")
        }
        guard let root else {
            throw EngineError.materializationUnavailable(id, reason:
                "the engine has no model store; call useModelStore(_:) first")
        }

        // What this call reports as downloaded: missing now, whether this call or a joined one fetches it.
        let missing = sourcing.missingWeightSources(storeRoot: root)
        if let inflight = materializations[id] {
            try await inflight.value
        } else {
            if !missing.isEmpty {
                let wasResident = residents[id] != nil
                // Registered before its first suspension, so a concurrent `materialize` or
                // `prepare` of this package joins it instead of starting a second download.
                let task = Task { [materializer, preparation] in
                    try await self.assertDiskFits(entry)
                    let sink: WeightDownloadProgress.Sink = { fraction, bps in
                        progress?(fraction, bps)
                        guard !wasResident else { return }
                        Task { @MainActor in
                            for cap in caps {
                                preparation.update(cap, package: pkg,
                                                   to: .downloading(fraction: fraction, bytesPerSecond: bps))
                            }
                        }
                    }
                    try await WeightDownloadProgress.$sink.withValue(sink) {
                        try await materializer.materialize(missing, into: root)
                    }
                }
                materializations[id] = task
                if !wasResident {
                    await updatePhase(.downloading(fraction: 0, bytesPerSecond: nil), caps: caps, package: pkg)
                }
                do {
                    try await withTaskCancellationHandler {
                        try await task.value
                    } onCancel: {
                        task.cancel()
                    }
                } catch {
                    materializations[id] = nil
                    if !wasResident { await updatePhase(.failed("\(error)"), caps: caps, package: pkg) }
                    throw error
                }
                materializations[id] = nil
                if !wasResident { await updatePhase(.idle, caps: caps, package: pkg) }
            }
        }

        let stillMissing = sourcing.missingWeightSources(storeRoot: root)
        guard stillMissing.isEmpty else {
            throw EngineError.materializationUnavailable(id, reason:
                "the download finished but the configuration still reports "
                + stillMissing.map { "\($0.repo)@\($0.revision ?? "main")" }.joined(separator: ", ")
                + " missing; its missingWeightSources(storeRoot:) checks for files its weightSources do not fetch")
        }
        // Stamp the storage UI's install markers, as a prepare would (`resident()`).
        for source in sourcing.weightSources {
            modelStore.writeMarker(repo: source.repo, revision: source.revision ?? "main",
                                   capabilities: caps)
        }
        return MaterializationReport(packageID: pkg, storeRoot: root, materialization: .engine,
                                     downloaded: missing,
                                     alreadyPresent: sourcing.weightSources.filter { !missing.contains($0) })
    }

    /// `materialize(package:)` for the package a capability routes to (its default, or `package`).
    @discardableResult
    public func materialize(_ capability: Capability, package: PackageID? = nil,
                            progress: WeightDownloadProgress.Sink? = nil) async throws -> MaterializationReport {
        try await materialize(package: try resolve(capability, package), progress: progress)
    }

    // MARK: - Exported facts (1.57.0, AB-A-0206 items 1 and 5)

    /// The registered configuration's resolved lane, as data: the footprint split the governor
    /// charges, its sources, and who materializes them. Equal to `ResolvedLane(manifest:
    /// configuration: budgetBytes:)` against this engine's budget — the value a plugin build
    /// writes into its manifest.
    public func resolvedLane(for id: PackageID) throws -> ResolvedLane {
        guard let entry = packages[id] else { throw EngineError.packageNotRegistered(id) }
        return ResolvedLane(manifest: entry.registration.manifest,
                            configuration: entry.configuration,
                            budgetBytes: governor.budgetBytes)
    }

    /// What this engine holds, for the host that assigned its `WorkerBudget` — or for any host
    /// that wants the declared charge and the measured footprint side by side.
    public func workerMemoryReport() -> WorkerMemoryReport {
        let snapshot = memory
        let pool = gpuPoolSnapshot()
        return WorkerMemoryReport(
            budgetBytes: snapshot.budgetBytes,
            residentBytes: snapshot.residentBytes,
            transientReserveBytes: snapshot.transientReserveBytes,
            availableBytes: snapshot.availableBytes,
            physFootprintBytes: snapshot.realResidentBytes,
            gpuActiveBytes: pool?.activeBytes,
            gpuCacheBytes: pool?.cacheBytes,
            residents: residentFootprint.reduce(into: [:]) { $0[$1.key.description] = $1.value },
            running: Array(Set(activeRuns.values.map(\.id.description))).sorted(),
            externalTenants: snapshot.externalTenants.mapValues {
                ExternalTenantCharge(persistentBytes: $0.persistentBytes, transientBytes: $0.transientBytes)
            },
            externalBytes: snapshot.externalBytes)
    }

    // MARK: - Wired-limit tickets (HV1)

    /// Start the `.reservation` ticket for a freshly loaded resident: its persistent weights now
    /// participate in wired-limit computation (raised only while some run is active — an idle
    /// engine's residents stay pageable). Ticket calls are wrapped in the log-and-continue MLX
    /// error handler: an apply above the live working set is rejected by the allocator
    /// (`set_wired_limit` throws) and must degrade to a logged line, never kill the process.
    private func startWiredReservation(_ id: PackageID, persistent: UInt64) async {
        guard let wiredPolicy else { return }
        let ticket = WiredMemoryTicket(
            size: persistent > UInt64(Int.max) ? Int.max : Int(persistent),
            policy: wiredPolicy, manager: wiredManager, kind: .reservation)
        wiredReservations[id] = ticket
        _ = await withErrorHandler(noteWiredApplyFailure) { await ticket.start() }
    }

    /// End an evicted resident's `.reservation` ticket (no-op when coordination is off or the
    /// resident predates a `_useWiredManager` swap — the dict is the source of truth).
    private func endWiredReservation(_ id: PackageID) async {
        guard let ticket = wiredReservations.removeValue(forKey: id) else { return }
        _ = await withErrorHandler(noteWiredApplyFailure) { await ticket.end() }
    }

    /// Mint the `.active` ticket for one run attempt: the in-flight transient (the same resolved
    /// bytes the serialized-inference reserve accounts). While it lives, the wired limit rises to
    /// Σ reservations + this transient, clamped to the ceiling; `withActiveWiredTicket` pairs
    /// start/end across return, throw, and cancel. A zero transient still elevates the
    /// reservations — weights get wired during runs even when no activation peak is declared.
    private func makeActiveWiredTicket(transientBytes: UInt64) -> WiredMemoryTicket? {
        guard let wiredPolicy else { return nil }
        return WiredMemoryTicket(
            size: transientBytes > UInt64(Int.max) ? Int.max : Int(transientBytes),
            policy: wiredPolicy, manager: wiredManager, kind: .active)
    }

    // MARK: - Memory accounting (serialized-inference reserve)

    /// The admission policy (1.58.0, MLXMemoryPolicy): the governor's budget and watermark under
    /// the engine's preemption policy, with the engine's accounting — every resident keeps its
    /// idle transient in the reserve (a resident package runs again without a new admission) and
    /// is charged its declared persistent bytes.
    private var memoryPolicy: MemoryPolicy {
        MemoryPolicy(governor: governor, preemption: preemption)
    }

    /// The engine's bookkeeping as the policy reads it, fresh at every accounting step. Tenants are
    /// the charged packages (a package mid-unload is still charged but no longer evictable), runs
    /// and live sessions are keyed by their tokens, in token order — the policy breaks ties by
    /// that order.
    private func memoryState() -> MemoryState {
        let ids = Set(residentFootprint.keys).union(residentTransient.keys)
            .sorted { $0.rawValue < $1.rawValue }
        return MemoryState(
            tenants: ids.map { id in
                MemoryTenant(id: id.rawValue,
                             persistentBytes: residentFootprint[id] ?? 0,
                             peakTransientBytes: residentTransient[id] ?? 0,
                             lastUsed: lastUsed[id] ?? 0,
                             evictable: residents[id] != nil)
            },
            runs: activeRuns.sorted { $0.key < $1.key }.map { token, run in
                MemoryRun(token: String(token), tenant: run.id.rawValue,
                          transientBytes: run.transientBytes, progress: progressFraction(run))
            },
            liveSessions: liveSessions.sorted { $0.key < $1.key }.map { token, live in
                MemoryLiveSession(token: String(token), tenant: live.id.rawValue,
                                  reservedTransientBytes: live.reservedTransientBytes,
                                  idleSeconds: live.activity.idleSeconds)
            },
            externalTenants: externalTenantStates.sorted { $0.key < $1.key }.map { _, state in
                ExternalTenantDeclaration(id: state.id, footprint: state.footprint)
            })
    }

    /// Σ persistent resident weights, optionally excluding one id (the incoming, not yet charged),
    /// plus every external tenant's declared persistent bytes (1.43.0).
    private func residency(excluding skip: PackageID? = nil) -> UInt64 {
        memoryPolicy.residency(memoryState(), excluding: skip?.rawValue)
    }

    /// The single transient activation headroom to reserve: `max(peakActivation)` across residents,
    /// since only one model runs at a time — and, since 1.42.0, across the runs IN FLIGHT, whose
    /// per-run reserve may exceed their package's idle scalar (`runReserve(for:id:)`), and since
    /// 1.47.0 across the open PLANNED live sessions, whose reserve is held for their lifetime.
    /// `extra` folds in an incoming model's transient; `skip` excludes one id. External tenants'
    /// transients (1.43.0) are ADDED on top — they are not serialized with package runs.
    private func transientReserve(extra: UInt64 = 0, excluding skip: PackageID? = nil) -> UInt64 {
        memoryPolicy.transientReserve(memoryState(), extra: extra, excluding: skip?.rawValue)
    }

    /// The packages' own serialized reserve: the max over residents, in-flight runs, and open
    /// live sessions (an open-ended session contributes 0 — it rides its resident's scalar).
    private func packageTransientReserve(extra: UInt64 = 0,
                                         excluding skip: PackageID? = nil) -> UInt64 {
        memoryPolicy.tenantReserve(memoryState(), extra: extra, excluding: skip?.rawValue)
    }

    /// Total budget to account for if `(persistent, transient)` were resident alongside the current
    /// residents (excluding `id`): Σ persistent + one max transient.
    private func accountedRequired(persistent p: UInt64, transient t: UInt64,
                                   excluding id: PackageID) -> UInt64 {
        memoryPolicy.required(MemoryAdmission(tenant: id.rawValue, persistentBytes: p,
                                              transientBytes: t), in: memoryState())
    }

    // MARK: - Admission

    /// Pre-flight canonical-control check (contract 1.38.0). A control the resolved surface does
    /// not DECLARE is refused here — before admission, before weights are touched — instead of
    /// being silently dropped inside the package.
    ///
    /// **Why the coordinator and not each package.** Silently ignoring a canonical request field
    /// is a contract violation (the rule 1.16.0 set when `responseFormat` landed), but enforcing
    /// it package-side would make every shipped TTS/STT conformer retroactively non-conformant —
    /// the thing 1.27.0/1.28.0 both refused to do. The engine already holds the manifest and the
    /// request, so it can enforce declaration-vs-use for free, and a package that has not adopted
    /// the plane simply never sees the field. The failure this prevents is specific: a dub cue
    /// sent with `targetDuration` to a package with no duration control returns audio of the
    /// wrong length, and nothing in the response says why.
    /// The pre-admission gate `run`, `stream`, and `transcribeLive` share — the 1.38.0
    /// declared-control check plus the 1.41.0 workload ceiling. Both refuse BEFORE weights are
    /// touched, and one site means the three doors cannot drift.
    private func preflight(_ request: any CapabilityRequest, id: PackageID) throws {
        try checkDeclaredControls(request, id: id)
        try checkDeclaredWorkloadCeiling(request, id: id)
        _ = try adapterPlans(request, id: id)
    }

    /// What ONE run reserves, and why (contract 1.42.0, AB-A-0075 — the AB-D-0075 §6 follow-up).
    private struct RunReserve {
        /// The transient this run is admitted against and the `.active` wired ticket carries.
        let transient: UInt64
        /// The mapped workload the transient was projected from, for the refusal message; nil
        /// when the run reserves the plain scalar.
        let workload: (axis: WorkloadAxis, units: Double)?
    }

    /// Per-run reserve sizing (1.42.0): `max(scalar, projectedBytes(at: workload))` when the
    /// resolved package declares `ActivationScaling` AND its configuration maps this request
    /// (`WorkloadDeclaring`); the resolved scalar (or lane hint) otherwise — an unmappable request
    /// (a request type the package does not map, a planned session whose package does not map
    /// the plan) and a scalar-only package reserve exactly what they did before. A PLANNED live
    /// session (1.47.0) is sized here too, at its `plannedDuration`, and holds the result for its
    /// lifetime; an open-ended one is never sized (`transcribeLive` passes no reserve).
    ///
    /// Why `max` and not the projection alone: the scalar is the author's representative case,
    /// measured, and a projection below it says only that the line is a first-order model —
    /// reserving less than the scalar for a short workload would be admitting on a number that
    /// was never measured as a peak. Why per run and not per registration: the scalar stays the
    /// idle reserve (`residentTransient`), so a package keeps fitting the machines its
    /// representative case fits, and only the run that actually needs more reserves more — for
    /// exactly its duration (the active-run transient rides `transientReserve` while it runs).
    /// Runs past the ceiling never reach here (`checkDeclaredWorkloadCeiling` refused them), so
    /// the projection is always inside the measured envelope — never the extrapolation.
    private func runReserve(for request: any CapabilityRequest, id: PackageID) -> RunReserve {
        guard let entry = packages[id] else { return RunReserve(transient: 0, workload: nil) }
        let base: RunReserve
        if let scaling = entry.scaling,
           let units = (entry.configuration as? WorkloadDeclaring)?.workloadUnits(for: request) {
            base = RunReserve(transient: max(entry.transient, scaling.projectedBytes(at: units)),
                              workload: (scaling.axis, units))
        } else {
            base = RunReserve(transient: entry.transient, workload: nil)
        }
        return adapterReserve(base, request: request, entry: entry)
    }

    /// The adapter share of a run's reserve (contract 1.53.0): the activation peak times the
    /// largest declared `activationMultiplier` (a reference-conditioned adapter lengthens the
    /// sequence), plus every per-request adapter's `residentBytes` — they are held only while the
    /// run applies them. A `.loadTime` set is persistent instead (`loadTimeAdapterBytes`).
    private func adapterReserve(_ base: RunReserve, request: any CapabilityRequest,
                                entry: Entry) -> RunReserve {
        let resolved = (request as? any AdapterCarrying)?.resolvedAdapters ?? []
        guard !resolved.isEmpty else { return base }
        let multiplier = max(1, resolved.map(\.footprint.activationMultiplier).max() ?? 1)
        let scaled = multiplier > 1
            ? UInt64(min((Double(base.transient) * multiplier).rounded(.up), Double(UInt64.max / 2)))
            : base.transient
        let binding = entry.registration.manifest.surfaces
            .first { $0.capability == request.capability }?.adapters?.binding
        let held = binding == .loadTime ? 0
            : resolved.reduce(UInt64(0)) { $0 &+ $1.footprint.residentBytes }
        return RunReserve(transient: scaled &+ held, workload: base.workload)
    }

    /// Pre-flight workload-ceiling check (contract 1.41.0, AB-A-0069). When the resolved
    /// package declares `ActivationScaling` AND its configuration maps this request to units
    /// (`WorkloadDeclaring`) AND those units exceed `measuredCeiling`, the request is refused
    /// here — before admission — instead of being admitted against a reserve that was never
    /// sized for it. A configuration that cannot map the request (`nil`) is never refused:
    /// unknowable is not the same as over.
    private func checkDeclaredWorkloadCeiling(_ request: any CapabilityRequest,
                                              id: PackageID) throws {
        guard let entry = packages[id], let scaling = entry.scaling,
              let declaring = entry.configuration as? WorkloadDeclaring,
              let units = declaring.workloadUnits(for: request)
        else { return }
        guard scaling.covers(units) else {
            throw EngineError.workloadExceedsDeclaredCeiling(
                package: id, axis: scaling.axis, requested: units,
                ceiling: scaling.measuredCeiling)
        }
    }

    private func checkDeclaredControls(_ request: any CapabilityRequest, id: PackageID) throws {
        guard let surface = packages[id]?.registration.manifest.surfaces
            .first(where: { $0.capability == request.capability })
        else { return }

        if let tts = request as? TTSRequest {
            if let emotion = tts.emotion,
               surface.ttsControls?.emotionModes.contains(emotion.mode) != true {
                throw PackageError.unsupportedRequestFeature(
                    "emotion(.\(emotion.mode.rawValue)) — \(id) declares no such emotion mode "
                        + "(ToolDescriptor.ttsControls)")
            }
            if tts.targetDuration != nil, surface.ttsControls?.supportsTargetDuration != true {
                throw PackageError.unsupportedRequestFeature(
                    "targetDuration — \(id) declares no native duration control; synthesize "
                        + "without it and time-stretch the result instead")
            }
            // Multi-speaker cast (contract 1.49.0, AB-A-0136): declaration-gated like a2v, because
            // an ignored voice is wrong output — the scene in one voice, or speaker 2 in a voice
            // nobody asked for — with nothing in the `.wav` to say so. An empty list asks for nothing.
            if let extra = tts.additionalSpeakers, !extra.isEmpty {
                let declared = surface.ttsControls?.maxSpeakers ?? 1
                if extra.count + 1 > declared {
                    throw PackageError.unsupportedRequestFeature(declared == 1
                        ? "additionalSpeakers — \(id) is a single-voice surface (declares no "
                            + "TTSControls.speakerTags); render each speaker's turns separately, or "
                            + "choose a package that declares speakerTags"
                        : "additionalSpeakers — \(extra.count + 1) voices, but \(id) declares "
                            + "\(declared) speakers (TTSControls.speakerTags)")
                }
            }
            // Speech timings (contract 1.65.0, AB-A-0289): refused like `targetDuration`. The
            // caller asked for timings in order to route on them, so silently returning audio
            // without them is a contract violation, not a degraded result.
            if let detail = tts.timingDetail {
                guard let declared = surface.ttsControls?.timings else {
                    throw PackageError.unsupportedRequestFeature(
                        "timingDetail(.\(detail.rawValue)) — \(id) declares no speech timings "
                            + "(TTSControls.timings); choose a package where "
                            + "ttsControls.providesWordTimings, or align the audio afterwards")
                }
                if !declared.covers(detail) {
                    throw PackageError.unsupportedRequestFeature(
                        "timingDetail(.phonemes) — \(id) declares word timings only (no "
                            + "TTSTimingDeclaration.phonemeAlphabet); ask for .words")
                }
            }
        }

        // a2v (contract 1.40.0, AB-A-0023 / AB-A-0066): declaration-gated, unlike `initImage` /
        // `referenceImages`, by the implementer's own verdict. A silently ignored track yields a
        // video UNRELATED to the audio the caller supplied — wrong output, not degraded output,
        // and invisible in the response.
        if let t2v = request as? T2VRequest, t2v.initAudio != nil,
           surface.t2vControls?.supportsInitAudio != true {
            throw PackageError.unsupportedRequestFeature(
                "initAudio — \(id) declares no audio-to-video conditioning "
                    + "(ToolDescriptor.t2vControls); choose a package that declares "
                    + "supportsInitAudio, or drop the track")
        }

        // MES Video 0.1 levers (contract 1.61.0, AB-A-0236): every one is declaration-gated, because
        // an ignored lever is wrong output nothing in the file reveals — a retake that regenerated the
        // whole clip, a keyframe the clip never reaches, an upscaler run for the wrong content. A
        // surface with no controls block refuses all of them (`Controls()` declares nothing), so a
        // package that declares nothing behaves exactly as before. The rules live in MLXToolKit so a
        // directly driven package refuses identically.
        if let reason = Self.videoLeverRefusal(request, surface: surface) {
            throw PackageError.unsupportedRequestFeature("\(reason) [\(id)]")
        }

        // Native alpha (contract 1.48.0): declaration-gated like a2v. An ignored `.transparent` comes
        // back OPAQUE — a caller compositing it gets a full-canvas rectangle over its layout, and
        // nothing in the response says so short of inspecting alpha.
        if let t2i = request as? T2IRequest, t2i.background == .transparent,
           surface.t2iControls?.supportsTransparentBackground != true {
            throw PackageError.unsupportedRequestFeature(
                "background(.transparent) — \(id) declares no native-alpha generation "
                    + "(ToolDescriptor.t2iControls); choose a package that declares "
                    + "supportsTransparentBackground, or generate opaque and matte the result")
        }

        // speechEdit (contract 1.50.0, AB-A-0137; 1.59.0, AB-A-0188): every edit is declaration-gated —
        // the operation, a label or grid step outside a declared set, an empty transcript a surface
        // requires, a length it does not take. The check runs here, before a multi-GB load, rather than
        // inside the package after it; the rule lives in MLXToolKit so a directly driven package
        // refuses identically.
        if let speech = request as? SpeechEditRequest {
            guard let declared = surface.speechEditControls else {
                throw PackageError.unsupportedRequestFeature(
                    "edit(.\(speech.edit.kind.rawValue)) — \(id) declares no such speech edit "
                        + "(ToolDescriptor.speechEditControls)")
            }
            if let reason = declared.refusal(for: speech) {
                throw PackageError.unsupportedRequestFeature("\(reason) [\(id)]")
            }
        }

        // audioSeparation speaker picks (contract 1.59.0, AB-A-0188) and described targets with spans
        // (1.62.0, AB-A-0268): declaration-gated, because a separator that ignored the pick returns
        // every voice, and one that ignored a description returns its own fixed stems — the wrong
        // sound, under the right name. A surface with no controls block runs a plain stem request
        // exactly as before; one WITH a block is always checked, so a description-only surface
        // refuses a request that names no target before a multi-GB load.
        if let separation = request as? AudioSeparationRequest {
            if let declared = surface.audioSeparationControls {
                if let reason = declared.refusal(for: separation) {
                    throw PackageError.unsupportedRequestFeature("\(reason) [\(id)]")
                }
            } else if let lever = separation.declaredLever {
                throw PackageError.unsupportedRequestFeature(
                    "\(lever) — \(id) declares no \(separation.speaker != nil ? "speaker selection" : "described-target separation") "
                        + "(ToolDescriptor.audioSeparationControls)")
            }
        }

        // Image input on chat turns (contract 1.54.0, AB-A-0190): declaration-gated like a2v. A
        // text-only model that dropped the images would answer about an image it never saw — wrong
        // output, and nothing in the text says so.
        if let llm = request as? LLMRequest, !llm.images.isEmpty {
            guard let declared = surface.llmControls, declared.acceptsImages else {
                throw PackageError.unsupportedRequestFeature(
                    "images — \(id) declares no image input (ToolDescriptor.llmControls); choose a "
                        + "vision-language package (llmControls.acceptsImages), or describe the image in text")
            }
            if let turn = llm.messages.first(where: { $0.role != .user && !$0.images.isEmpty }) {
                throw PackageError.unsupportedRequestFeature(
                    "images on a .\(turn.role.rawValue) turn — images ride .user turns only")
            }
            if let limit = declared.maxImagesPerRequest, llm.images.count > limit {
                throw PackageError.unsupportedRequestFeature(
                    "images — \(llm.images.count) in the request, \(id) takes at most \(limit) "
                        + "(LLMControls.maxImagesPerRequest)")
            }
        }

        // music (contract 1.56.0, AB-A-0201 / AB-A-0202): every optional lever is declaration-gated —
        // a supplied score, a source clip, a timbre reference, anchors, a vocal language, a planning
        // mode, a length past the declared maximum. Ignored, each yields a DIFFERENT song from the one
        // asked for (a new song instead of a cover; the model's own plan instead of the edited score),
        // and nothing in the `.wav` says so. `guidanceScale` is deliberately not here (an ignored scale
        // still yields the song asked for). The rule lives in MLXToolKit so a directly driven package
        // refuses identically.
        if let music = request as? MusicRequest {
            guard let declared = surface.musicControls else {
                if !music.requestedFeatures.isEmpty {
                    throw PackageError.unsupportedRequestFeature(
                        "\(music.requestedFeatures.map(\.rawValue).sorted().joined(separator: ", ")) — "
                            + "\(id) declares no MusicControls (ToolDescriptor.musicControls); build the "
                            + "surface with MusicContract.descriptor(controls:)")
                }
                return
            }
            if let reason = declared.refusal(for: music) {
                throw PackageError.unsupportedRequestFeature("\(reason) [\(id)]")
            }
        }

        // characterPart (contract 1.63.0, AB-A-0277): the declaration is required and everything is
        // gated on it — the source, the box, the body, the part, the two switches. An ignored body
        // returns the part off the avatar, an ignored box reads the wrong head, and nothing in the GLB
        // says so. A surface with no declaration is refused outright: without it the engine cannot
        // know which source the package reads. The rule lives in MLXToolKit so a directly driven
        // package refuses identically.
        if let part = request as? CharacterPartRequest {
            guard let declared = surface.characterPartControls else {
                throw PackageError.unsupportedRequestFeature(
                    "characterPart — \(id) declares no CharacterPartControls "
                        + "(ToolDescriptor.characterPartControls); build the surface with "
                        + "CharacterPartContract.descriptor(controls:)")
            }
            if let reason = declared.refusal(for: part) {
                throw PackageError.unsupportedRequestFeature("\(reason) [\(id)]")
            }
        }

        // imageLocate (contract 1.66.0, AB-A-0295): the declaration is required, and a count above
        // the surface's maxCount is refused rather than silently cut (MES: 422 out_of_limits) — a
        // caller asking for every window must not mistake "the model returns one" for "there is
        // one". An empty prompt and a count below 1 are refused on any surface.
        if let locate = request as? ImageLocateRequest {
            guard let declared = surface.imageLocateControls else {
                throw PackageError.unsupportedRequestFeature(
                    "imageLocate — \(id) declares no ImageLocateControls "
                        + "(ToolDescriptor.imageLocateControls); build the surface with "
                        + "ImageLocateContract.descriptor(controls:)")
            }
            if let reason = declared.refusal(for: locate) {
                throw PackageError.unsupportedRequestFeature("\(reason) [\(id)]")
            }
        }

        // imageVectorize (contract 1.70.0, AB-A-0367): the declaration is required. A cap above the
        // surface's maxTokens is refused rather than silently cut, and a temperature above 0 on a
        // greedy-only surface is refused rather than ignored (the caller asked for variety it would
        // not get). A seed on an unseeded surface is ignored. A truncated or ill-formed SVG is the
        // package's flagged result, never an engine error.
        if let vectorize = request as? ImageVectorizeRequest {
            guard let declared = surface.imageVectorizeControls else {
                throw PackageError.unsupportedRequestFeature(
                    "imageVectorize — \(id) declares no ImageVectorizeControls "
                        + "(ToolDescriptor.imageVectorizeControls); build the surface with "
                        + "ImageVectorizeContract.descriptor(controls:)")
            }
            if let reason = declared.refusal(for: vectorize) {
                throw PackageError.unsupportedRequestFeature("\(reason) [\(id)]")
            }
        }

        // motionCapture (contract 1.72.0, AB-A-0439): the declaration is required. A point on a surface
        // that picks the person itself would follow somebody else, an ignored field of view puts the
        // person at the wrong distance, and a video longer than the surface reads would come back as a
        // clip of its beginning: each is refused, never ignored or cut. A video whose length only its
        // file knows is the package's to refuse. Nobody found is the package's answer, not an error.
        if let capture = request as? MotionCaptureRequest {
            guard let declared = surface.motionCaptureControls else {
                throw PackageError.unsupportedRequestFeature(
                    "motionCapture — \(id) declares no MotionCaptureControls "
                        + "(ToolDescriptor.motionCaptureControls); build the surface with "
                        + "MotionCaptureContract.descriptor(controls:)")
            }
            if let reason = declared.refusal(for: capture) {
                throw PackageError.unsupportedRequestFeature("\(reason) [\(id)]")
            }
        }

        // imageTo3D cameras and frame (contract 1.64.0, AB-A-0284): declaration-gated, unlike
        // `additionalViews`. An ignored field of view reconstructs the subject at the wrong scale and
        // depth, ignored poses back-project the views into the wrong places, and an ignored `.world`
        // returns the mesh in the object frame — a scene placing it lands it in the wrong spot. Nothing
        // in the GLB says so. A surface with no declaration refuses them and runs every other request
        // as before. The rule lives in MLXToolKit so a directly driven package refuses identically.
        // The guide mesh (contract 1.71.0, AB-A-0403) rides the same rule: refused where undeclared or
        // in a frame the refiner does not take (a refiner cannot recover a rotation), and a refiner
        // that declares it required refuses a request without one — here, not inside run().
        if let reconstruction = request as? ImageTo3DRequest,
           let reason = ImageTo3DControls.refusal(for: reconstruction, declared: surface.imageTo3DControls) {
            throw PackageError.unsupportedRequestFeature("\(reason) [\(id)]")
        }

        // BOTH stt entry points, one site (contract 1.39.0). `STTSessionRequest` is a
        // `CapabilityRequest` precisely so this refusal cannot drift between `run()` and
        // `transcribeLive()`: a caller must not get biasing on one door and silence on the other.
        let sttContext = (request as? STTRequest)?.context
            ?? (request as? STTSessionRequest)?.context
        if let context = sttContext, !context.isEmpty,
           surface.sttControls?.supportsContextBiasing != true {
            throw PackageError.unsupportedRequestFeature(
                "context — \(id) declares no recognition-biasing surface "
                    + "(ToolDescriptor.sttControls)")
        }

        // The 16-bit boundary (contract 1.52.0, AB-A-0158): declaration-gated, because a package that
        // never adopted `.rawRGBA16` fails it as a decode error deep inside its own codec — after the
        // load — or, worse, reads 8 bytes a pixel as two BGRA8 pixels. Refused here with the fix named.
        if !surface.acceptsRawRGBA16, Self.carriesImage(request, format: .rawRGBA16) {
            throw PackageError.unsupportedRequestFeature(
                "rawRGBA16 image — \(id) declares no 16-bit boundary "
                    + "(ToolDescriptor.rawImageFormats); send .rawBGRA8 or png, or choose a package "
                    + "that declares .rawRGBA16")
        }
    }

    /// The MES Video 0.1 refusal for `request` against `surface` (contract 1.61.0), or nil. Static and
    /// pure so a test can drive it without an engine.
    static func videoLeverRefusal(_ request: any CapabilityRequest, surface: ToolDescriptor) -> String? {
        switch request {
        case let edit as VEditRequest:
            return (surface.videoEditControls ?? VEditControls()).refusal(for: edit)
        case let t2v as T2VRequest:
            return (surface.t2vControls ?? T2VControls()).refusal(for: t2v)
        case let upscale as VideoUpscaleRequest:
            return (surface.videoUpscaleControls ?? VideoUpscaleControls()).refusal(for: upscale)
        case let interpolate as FrameInterpolateRequest:
            return (surface.frameInterpolateControls ?? FrameInterpolateControls()).refusal(for: interpolate)
        default:
            return nil
        }
    }

    /// Whether any `Image` a request carries — a stored property, an optional one, or an array of them —
    /// is in `format`. Reflection rather than a per-request accessor, so an image capability added
    /// later is covered without remembering to list its fields here.
    static func carriesImage(_ request: any CapabilityRequest, format: Image.Format) -> Bool {
        Mirror(reflecting: request).children.contains { child in
            switch child.value {
            case let image as Image: return image.format == format
            case let images as [Image]: return images.contains { $0.format == format }
            case let messages as [ChatMessage]:   // chat-turn images (1.54.0)
                return messages.contains { $0.images.contains { $0.format == format } }
            case let refs as [AdapterRef]:   // a reference-conditioned adapter's inputs (1.53.0)
                return refs.contains { ref in
                    ref.conditioning.contains {
                        if case .image(let image) = $0.media { return image.format == format }
                        return false
                    }
                }
            default: return false
            }
        }
    }

    private func resolve(_ capability: Capability, _ package: PackageID?) throws -> PackageID {
        if let package {
            guard backing[capability]?.contains(package) == true else {
                throw EngineError.unknownPackage(capability, package)
            }
            return package
        }
        guard let id = defaults[capability] else { throw EngineError.noPackage(capability) }
        return id
    }

    private func resident(_ id: PackageID,
                          conduct: AdmissionConduct = .idleOnly,
                          reserve: RunReserve? = nil) async throws -> any ModelPackage {
        // Every package load and run passes here: the last moment to land a pool-cap write that
        // failed at init, before GPU work allocates under MLX's unbounded default (AB-A-0130).
        gpuCacheLimit.applyIfPending()
        if let existing = residents[id] {
            // Already resident, and this run reserves MORE than the idle scalar (1.42.0): the
            // per-run headroom is made here, under the same accounting and the same eviction
            // ladder as a fresh admission — a resident package is not a free pass past the budget.
            if let reserve, reserve.transient > (residentTransient[id] ?? 0) {
                try await makeRunHeadroom(id, reserve: reserve, conduct: conduct)
            } else if let reserve, !externalTenantStates.isEmpty,
                      accountedRequired(persistent: residentFootprint[id] ?? 0,
                                        transient: reserve.transient,
                                        excluding: id) > governor.budgetBytes {
                // A tenant grew past the budget after this package was admitted (1.43.0): the
                // run is an admission too, so it asks the tenants and makes headroom exactly
                // as a fresh one would rather than running on an over-committed budget.
                try await makeRunHeadroom(id, reserve: reserve, conduct: conduct)
            } else if !externalTenantStates.isEmpty, let real = physFootprint(),
                      real > realPressureCeiling {
                // Steady-state real pressure (1.45.0, AB-A-0093): the declared sum fits, but the
                // process sits over the R-MEM-1 ceiling with this model resident beside a tenant
                // — and this run's activation peak lands on top of it. Ask the tenants (the
                // cheapest memory there is), credited as at admission; evict NOTHING here: idle
                // residents are reclaimed at admissions, as before. Without tenants this branch
                // does not even read the footprint. The tenants are told so (1.46.0): nothing
                // is being loaded, so a cache they would re-upload next frame buys nothing.
                var shrunk = ExternalShrinkLedger(reason: .runUnderRealPressure, package: id)
                _ = await creditedRealReading(real, ceiling: realPressureCeiling, shrunk: &shrunk)
            }
            touch(id)
            return existing
        }
        guard let entry = packages[id] else {
            throw EngineError.noPackage(.llm) // unreachable: resolve() validated the id
        }
        let manifest = entry.registration.manifest
        let caps = manifest.capabilities
        let pkg = id.description

        do {
            await updatePhase(.registering, caps: caps, package: pkg)

            // Defensive re-check — the engine constructs, never the package (C13). Under `.advisory`
            // this is a no-op for admission; under `.blocking` it is the second line of defence
            // against a package that somehow reached construction with a barred license.
            try noteLicense(manifest, recordAdvisory: false)

            // Memory admission (serialized-inference reserve): residency = Σ persistent weights, plus a
            // single transient activation reserve (only one model runs at a time). The model's own peak
            // (persistent + transient) must fit the budget; then evict idle LRU until the co-resident
            // accounting fits.
            let persistent = entry.persistent &+ loadTimeAdapterBytes(id)
            let transient = entry.transient
            if let refusal = memoryPolicy.ownPeakRefusal(persistentBytes: persistent,
                                                         transientBytes: transient) {
                throw EngineError(refusal)
            }
            // Per-run reserve sizing (1.42.0): the package fits at its representative case, but
            // THIS run may reserve more — check that before loading a working set only to refuse
            // the run, and make headroom for the larger of the two.
            let runTransient = max(transient, reserve?.transient ?? 0)
            if runTransient > transient, !governor.fitsBudget(persistent &+ runTransient) {
                throw runBudgetRefusal(id, persistent: persistent, reserve: reserve!)
            }
            // External tenants first (1.43.0): cheapest memory to rebuild, and the refusal when
            // they still hold too much comes before any package is evicted.
            var shrunk = try await claimFromExternalTenants(persistent: persistent,
                                                            transient: runTransient, keeping: id)
            await makeHeadroom(persistent: persistent, transient: runTransient, keeping: id,
                               conduct: conduct, shrunk: &shrunk)

            // Stamp the headroom this model is loading into onto a BudgetAware config (for memory-adaptive
            // dtype), computed AFTER eviction so it reflects the real available room. Mirrors how
            // ModelStorable is stamped — additive, non-conformers untouched.
            var configuration = entry.configuration
            if var budgetAware = configuration as? BudgetAware {
                let used = residency(excluding: id) &+ transientReserve(excluding: id)
                budgetAware.availableBudgetBytes = governor.budgetBytes > used
                    ? governor.budgetBytes &- used : 0
                if let restamped = budgetAware as? any PackageConfiguration { configuration = restamped }
            }
            // Disk admission (MS-3), the storage-side sibling of the memory check above: refuse a
            // load whose pending download can't fit the store volume, instead of discovering it
            // gigabytes into the write. Skipped silently whenever the size isn't knowable.
            try await assertDiskFits(entry)

            // Ambient download-progress sink: bound around the engine's own materialization pass
            // below AND around load(), so both the engine executor and a package that forwards its
            // native downloader's progress surface a real `.downloading` fraction.
            let sink: WeightDownloadProgress.Sink = { [preparation] fraction, bps in
                Task { @MainActor in
                    for cap in caps {
                        preparation.update(cap, package: pkg,
                                           to: .downloading(fraction: fraction, bytesPerSecond: bps))
                    }
                }
            }

            // Engine-executed materialization (contract 1.24): download the declared-but-missing
            // sources into the store BEFORE the package is constructed, so `load()` just loads.
            // `SelfMaterializing` configurations keep executing their own downloads (non-HF hosts,
            // wrappers whose runtime fetches internally); packages that still self-materialize
            // defensively stay correct — their own missing-check finds nothing left. No store
            // root ⇒ nothing the engine can execute into; the package falls back to its cache.
            if let inflight = materializations[id] {
                // A download-only `materialize` of this package is running (1.57.0): let it land
                // (or fail) first, then the probe below decides what is still missing.
                await updatePhase(.downloading(fraction: 0, bytesPerSecond: nil), caps: caps, package: pkg)
                _ = try? await inflight.value
                try Task.checkCancellation()
            }
            if let root = modelStore.root,
               let sourcing = configuration as? WeightSourcing,
               !(configuration is SelfMaterializing) {
                let missing = sourcing.missingWeightSources(storeRoot: root)
                if !missing.isEmpty {
                    await updatePhase(.downloading(fraction: 0, bytesPerSecond: nil),
                                      caps: caps, package: pkg)
                    try await WeightDownloadProgress.$sink.withValue(sink) {
                        try await materializer.materialize(missing, into: root)
                    }
                }
            }

            // Weights-volume gate (1.34.0 floor + 1.35.0 advisories, AB-T-0070 / AB-A-0013):
            // measure the volume BEFORE construction, prewarm, or the first command buffer — the
            // I9 class fails inside live Metal command buffers, where the only symptom is a
            // GPU-watchdog abort. EVERY branch records a StorageAdvisory: under .warnOnly the
            // advisory IS the surface (print-only was gap 1 — the posture an operator chooses
            // for UX produced nothing an app could show), and under .enforce it is recorded
            // BEFORE the throw so the app can render the why after the failure.
            if let prewarming = entry.configuration as? WeightPrewarming {
                storageAdvisories[pkg] = []   // fresh per prepare — advisories describe THIS attempt
                let footprint = entry.registration.manifest.requirements.footprints
                    .first { $0.quant == (configuration as? QuantConfigured)?.quant }
                let floor = footprint?.minSustainedReadBytesPerSecond
                // Lane-resolved read volume wins over the quant-keyed one, exactly as the other
                // FootprintConfigured hints do — read volume is usually a tier property.
                let expectedRead = (configuration as? FootprintConfigured)?
                    .expectedWeightReadBytesPerRunHint ?? footprint?.expectedWeightReadBytesPerRun
                // Probe unconditionally for prewarming configs (cached per volume, 30 min):
                // even packages with no floor get the characterization surfaced for advisory UI.
                if let characterization = VolumeProbe.characterize(paths: prewarming.prewarmPaths) {
                    volumeCharacterizations[pkg] = characterization
                    let gbs = { (b: UInt64) in String(format: "%.2f GB/s", Double(b) / 1e9) }
                    let measured = characterization.sustainedReadBytesPerSecond
                    // PERFORMANCE projection (1.35.0, informational, no threshold): the engine
                    // computes, the app decides what is worth showing. Slowness is not a crash.
                    if let expectedRead, let measured, measured > 0 {
                        let seconds = Double(expectedRead) / Double(measured)
                        let gib = String(format: "%.1f", Double(expectedRead) / 1_073_741_824.0)
                        let secs = String(format: "%.0f", seconds)
                        let projMsg = "this configuration reads ~\(gib) GiB of weights per run; "
                            + "the volume \(characterization.volumePath) measured \(gbs(measured)) "
                            + "sustained, projecting ~\(secs) s of weight I/O per run."
                        storageAdvisories[pkg, default: []].append(StorageAdvisory(
                            package: pkg, kind: .projectedIO, message: projMsg,
                            measuredBytesPerSecond: measured,
                            expectedReadBytesPerRun: expectedRead,
                            projectedIOSecondsPerRun: seconds))
                    }
                    if let floor, let measured, measured < floor {
                        let msg = "weights volume \(characterization.volumePath) "
                            + "(\(characterization.protocolName ?? "unknown protocol")"
                            + "\(characterization.isRemovable == true ? ", removable" : "")) measured "
                            + "\(gbs(measured)) sustained read; this variant declares a floor of "
                            + "\(gbs(floor)) because below it the run crashes mid-generation "
                            + "(GPU-watchdog, the I9 class) rather than slowing down. Move the "
                            + "weights to internal/PCI-E storage, or override with "
                            + "setStorageFloorPolicy(.warnOnly) if this volume is a deliberate choice."
                        storageAdvisories[pkg, default: []].append(StorageAdvisory(
                            package: pkg, kind: .belowCrashFloor, message: msg,
                            measuredBytesPerSecond: measured, requiredBytesPerSecond: floor))
                        if floorPolicy(for: pkg) == .enforce {
                            await updatePhase(.failed(msg), caps: caps, package: pkg)
                            throw PackageError.weightsVolumeBelowFloor(msg)
                        } else {
                            print("[MLXServeEngine] ⚠️ storage floor (override active): \(msg)")
                        }
                    } else if let floor, measured == nil {
                        // The probe found weights but could not read a cold window of them (the
                        // page cache would not let go, AB-A-0242): a speed from memory would have
                        // passed any floor, so there is no speed — and no speed is unverifiable.
                        let msg = "a storage floor of \(floor) B/s is declared but the weights "
                            + "volume \(characterization.volumePath) could not be measured "
                            + "uncached — the floor is UNVERIFIABLE for this prepare "
                            + "(proceeding; unverifiable is never treated as passed)."
                        storageAdvisories[pkg, default: []].append(StorageAdvisory(
                            package: pkg, kind: .floorUnverifiable, message: msg,
                            requiredBytesPerSecond: floor))
                        print("[MLXServeEngine] ⚠️ \(pkg): \(msg)")
                    }
                } else if let floor {
                    let msg = "a storage floor of \(floor) B/s is declared but no probeable "
                        + "weight file was found — the floor is UNVERIFIABLE for this prepare "
                        + "(proceeding; unverifiable is never treated as passed)."
                    storageAdvisories[pkg, default: []].append(StorageAdvisory(
                        package: pkg, kind: .floorUnverifiable, message: msg,
                        requiredBytesPerSecond: floor))
                    print("[MLXServeEngine] ⚠️ \(pkg): \(msg)")
                }
            }

            // Fleet GPU lock (1.69.0): a cold load is GPU work in flight (prewarm, `load()`, any
            // warm-up inside it), whether `prepare` or a run's admission started it. The
            // download above is not, and a `prepare` of a resident package never reaches here.
            gpuAnnouncer?.begin(pkg)
            defer { gpuAnnouncer?.end(pkg) }
            let instance = try entry.registration.makePackage(configuration)
            // Cold-start watchdog mitigation: page the package's declared weight files into the OS cache
            // before load() issues GPU evals, so file-I/O latency never stalls a live Metal command
            // buffer. Opt-in (config conforms to WeightPrewarming) + best-effort (never fails prepare()).
            if let prewarming = entry.configuration as? WeightPrewarming {
                let onPrewarm: @Sendable (Double) -> Void = { [preparation] fraction in
                    Task { @MainActor in
                        for cap in caps {
                            preparation.update(cap, package: pkg, to: .prewarming(fraction: fraction))
                        }
                    }
                }
                await WeightPrewarmer.prewarm(prewarming.prewarmPaths, label: pkg, onProgress: onPrewarm)
            }

            // Keep the sink bound around load() too: a `SelfMaterializing` package (or one still
            // shipping its own executor) forwards its downloader's progress from inside load().
            await updatePhase(.loading, caps: caps, package: pkg)
            try await WeightDownloadProgress.$sink.withValue(sink) {
                try await instance.load()
            }

            // Weights are now materialized under the store root — stamp the marker(s) the storage
            // UI counts. Declared `WeightSource`s first (the precise signal — a variant-multiplexed
            // package materializes under repos its static provenance never names, so a provenance
            // marker would credit the wrong row), then the manifest's provenance repo for packages
            // that declare no sources. Mirrors `residentHolder(of:)`. No-op when no store root is set.
            if let sourcing = configuration as? WeightSourcing, !sourcing.weightSources.isEmpty {
                for source in sourcing.weightSources {
                    modelStore.writeMarker(repo: source.repo,
                                           revision: source.revision ?? "main",
                                           capabilities: manifest.capabilities)
                }
            } else {
                modelStore.writeMarker(repo: manifest.provenance.sourceRepo,
                                       revision: manifest.provenance.revision,
                                       capabilities: manifest.capabilities)
            }
            residents[id] = instance
            residentFootprint[id] = persistent
            residentTransient[id] = transient
            governor.charge(persistent)
            await startWiredReservation(id, persistent: persistent)
            touch(id)
            await updatePhase(.ready, caps: caps, package: pkg)
            return instance
        } catch {
            await updatePhase(.failed("\(error)"), caps: caps, package: pkg)
            throw error
        }
    }

    /// Record a preparation phase across every capability the package backs (so a consumer can observe
    /// by capability alone or by exact package id). Hops to the main actor where the monitor lives.
    private func updatePhase(_ phase: PreparePhase, caps: [Capability], package: String) async {
        await MainActor.run {
            for cap in caps { preparation.update(cap, package: package, to: phase) }
        }
    }

    /// Best-effort pre-`prepare` check: will this capability's package still need to materialize weights
    /// from the network? A consumer uses it to route the user into the download UI first.
    ///
    /// Bundled-only packages (`BundledWeightSourcing`, no `WeightSourcing`) read `false` as soon as
    /// their vendored sources resolve — they can never need the network. Otherwise, heuristic: if the
    /// configuration declares local weight paths (`WeightPrewarming`) and they all exist → no
    /// download. If it declares its network sources (`WeightSourcing`) → the MS-2 missing-set probe
    /// decides (the precise signal — a variant-multiplexed package materializes under repos its
    /// static provenance never names, and this is the same set the install markers are stamped
    /// for). Otherwise → needs download when the per-package install marker is absent under the
    /// current store root (the same signal the storage UI counts).
    public func needsDownload(_ capability: Capability, package: PackageID? = nil) -> Bool {
        guard let id = try? resolve(capability, package), let entry = packages[id] else { return false }
        if let bundled = entry.configuration as? BundledWeightSourcing,
           !(entry.configuration is WeightSourcing) {   // hybrids fall through to the network heuristics
            let sources = bundled.bundledWeightSources
            if !sources.isEmpty, sources.allSatisfy({ source in
                source.url.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
            }) {
                return false
            }
        }
        if let prewarming = entry.configuration as? WeightPrewarming {
            let paths = prewarming.prewarmPaths
            if !paths.isEmpty,
               paths.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) {
                return false
            }
        }
        // Declared sources beat the provenance marker: probe them directly (an override honoring
        // an explicit local-path escape hatch can clear this even without a store root).
        if let sourcing = entry.configuration as? WeightSourcing, !sourcing.weightSources.isEmpty {
            return !sourcing.missingWeightSources(storeRoot: modelStore.root).isEmpty
        }
        let repo = entry.registration.manifest.provenance.sourceRepo
        guard modelStore.root != nil else { return true }
        return !modelStore.hasMarker(for: repo)
    }

    /// What this capability's package would still have to download, and whether the store volume
    /// can take it (MS-3) — the "needs 34 GB, 41 GB free" affordance, computed **before** any
    /// package code runs.
    ///
    /// Sizes only the sources the MS-2 probe reports **missing**: an already-materialized source
    /// costs nothing. Returns `nil` when the capability resolves to no package or its configuration
    /// declares no `WeightSourcing` (nothing to preview). Degrades honestly when the hub is
    /// unreachable — unknown sizes, `fits == nil`, never a refusal.
    public func materializationPreview(_ capability: Capability,
                                       package: PackageID? = nil) async -> MaterializationPreview? {
        guard let id = try? resolve(capability, package), let entry = packages[id],
              let sourcing = entry.configuration as? WeightSourcing else { return nil }
        return await MaterializationPreview.make(
            missing: sourcing.missingWeightSources(storeRoot: modelStore.root),
            storeRoot: modelStore.root,
            provider: hubMetadata)
    }

    /// The `resident()` precheck: throw rather than let a downloader fail mid-write, but ONLY on a
    /// preview we could actually obtain (known total, known free, and it doesn't fit). Unknown
    /// sizes — offline, private repo, no store root — proceed exactly as before.
    private func assertDiskFits(_ entry: Entry) async throws {
        guard diskPrecheckEnabled, modelStore.root != nil,
              let sourcing = entry.configuration as? WeightSourcing else { return }
        let missing = sourcing.missingWeightSources(storeRoot: modelStore.root)
        guard !missing.isEmpty else { return }
        let preview = await MaterializationPreview.make(missing: missing,
                                                        storeRoot: modelStore.root,
                                                        provider: hubMetadata)
        guard let required = preview.totalBytes, let free = preview.freeBytes,
              required > free else { return }
        throw EngineError.insufficientDisk(required: required, free: free)
    }

    /// Delete a repo's weights from the model store (MS-4) — the disk-side sibling of `evict`.
    ///
    /// Refuses while a **resident** package draws on that repo (declared `WeightSource`, or its
    /// manifest provenance for packages that don't declare sources): unloading is the caller's
    /// decision, and pulling files out from under a loaded package is not the engine's to do.
    /// Registered-but-not-resident IS deletable — the weights re-materialize on the next prepare,
    /// which is the design, not a hazard.
    ///
    /// - Throws: `.weightsInUse` when a resident holds the repo; `FileManager`'s error on a real
    ///   deletion failure. Deleting an unmaterialized repo is a no-op.
    public func deleteWeights(repo: String) throws {
        if let holder = residentHolder(of: repo) {
            throw EngineError.weightsInUse(repo: repo, packageID: holder)
        }
        try modelStore.remove(repo: repo)
    }

    /// The first resident package drawing on `repo`, or nil. Declared `WeightSource`s first (the
    /// precise signal — a multi-source package holds repos its provenance never names), then the
    /// manifest's provenance repo for packages that declare no sources.
    private func residentHolder(of repo: String) -> PackageID? {
        for id in residents.keys {
            guard let entry = packages[id] else { continue }
            if let sourcing = entry.configuration as? WeightSourcing {
                if sourcing.weightSources.contains(where: { $0.repo == repo }) { return id }
            } else if entry.registration.manifest.provenance.sourceRepo == repo {
                return id
            }
        }
        return nil
    }

    /// Evict least-recently-used idle residents until the incoming model's accounting fits the budget.
    /// Terminates because the caller has checked `persistent + transient ≤ budget`: evicting every other
    /// resident frees the full budget.
    ///
    /// Passes, cheapest lever first:
    /// (1) **Declared-byte** headroom under the serialized-inference accounting (Σ persistent
    /// weights + one max transient): evict **idle** LRU residents — a package with a run in
    /// flight is never idle (V3 closed the v1 hazard where a long run's stale `lastUsed` tick
    /// made it the LRU "idle" victim and it was unloaded mid-inference). When idle eviction
    /// isn't enough and `conduct` allows, reclaim from a RUNNING victim as a **last resort**:
    /// `.preempting` cancels it (unless its V2 progress reads nearly done, in which case it is
    /// waited for); `.waiting` (requeued admissions) only ever waits. Either way the victim's
    /// run ends before its weights are evicted and the contender loads — the preempted
    /// request's own `run()` requeues it (see `runAttempt`).
    /// (2) **R-MEM-1 real-pressure** — declared `QuantFootprint` bytes are a *floor*, so even
    /// when the declared sum fits, the process's *actual* `phys_footprint` may be over the
    /// governor's high-watermark (activations/scratch the declarations omit). In that case evict
    /// idle LRU residents until real pressure clears or none remain. Conservative and bounded:
    /// it only reclaims our own idle residents (never the incoming `id`), and stops when
    /// nothing's left to evict, so external (non-engine) memory pressure can't loop. Degrades to
    /// the declared-byte pass when no host reading is available. External tenants are asked
    /// FIRST here too (1.44.0, AB-A-0093): before the first eviction, tenants not yet asked in
    /// this admission are asked for the overage, and the declared bytes tenants dropped during
    /// the admission (`shrunk`, either pass) are credited against the real reading —
    /// `phys_footprint` lags a Metal tenant's release — so eviction runs only while
    /// `real − credited > ceiling`. No tenants: no request, no credit, no extra reading.
    /// The per-run headroom for a package that is ALREADY resident (1.42.0): its own persistent
    /// weights are charged already, so the accounting question is whether Σ residency + one
    /// transient reserve at THIS run's size fits — evicting idle LRU (and, under a preempting
    /// conduct, reclaiming) exactly as a fresh admission would. Refused without evicting when the
    /// package + this run cannot fit the budget even alone.
    private func makeRunHeadroom(_ id: PackageID, reserve: RunReserve,
                                 conduct: AdmissionConduct) async throws {
        let persistent = residentFootprint[id] ?? 0
        guard governor.fitsBudget(persistent &+ reserve.transient) else {
            throw runBudgetRefusal(id, persistent: persistent, reserve: reserve)
        }
        var shrunk = try await claimFromExternalTenants(persistent: persistent,
                                                        transient: reserve.transient, keeping: id)
        await makeHeadroom(persistent: persistent, transient: reserve.transient, keeping: id,
                           conduct: conduct, shrunk: &shrunk)
    }

    /// The refusal for a per-run reserve that cannot fit even alone: names the WORKLOAD when the
    /// reserve was projected from one (the usual case — a scalar-sized run cannot exceed a budget
    /// its registration already passed).
    private func runBudgetRefusal(_ id: PackageID, persistent: UInt64,
                                  reserve: RunReserve) -> EngineError {
        let required = persistent &+ reserve.transient
        if let workload = reserve.workload {
            return .workloadExceedsMemoryBudget(package: id, axis: workload.axis,
                                                requested: workload.units, required: required,
                                                budget: governor.budgetBytes)
        }
        return .exceedsMemoryBudget(required: required, budget: governor.budgetBytes)
    }

    private func makeHeadroom(persistent p: UInt64, transient t: UInt64, keeping id: PackageID,
                              conduct: AdmissionConduct = .idleOnly,
                              shrunk: inout ExternalShrinkLedger) async {
        // The policy decides (MLXMemoryPolicy, 1.58.0); the engine executes, one step at a time
        // against fresh state — a run can end and a tenant can shrink across each await.
        let policy = memoryPolicy
        let admission = MemoryAdmission(tenant: id.rawValue, persistentBytes: p, transientBytes: t)

        // (1) Declared-byte headroom under the serialized-inference accounting (Σ persistent + one
        // max transient). Idle LRU first; a running victim only as a last resort; live sessions
        // rank BELOW batch runs (1.39.0: a preempted run requeues and loses nothing, a preempted
        // session loses audio nobody can replay), and only a first attempt may take one —
        // `.waiting` has no way to wait for a session, which ends when the speaker does. Stops
        // when nothing is left to evict (or reclaim).
        while case .step(let step) = policy.nextStep(admission, in: memoryState(), conduct: conduct) {
            switch step {
            case .evict(let tenant):
                await evictResident(PackageID(tenant))
            case .preempt(let run, _):
                await reclaimActiveRun(runToken(run), cancel: true)
            case .awaitRun(let run, _):
                await reclaimActiveRun(runToken(run), cancel: false)
            case .endLiveSession(let session, _):
                await reclaimLiveSession(runToken(session))
            }
        }

        // (2) R-MEM-1: real-memory pressure trigger. Tenants first, credited by their declared
        // drop (the real reading lags a Metal release); then idle LRU residents. Stops when none
        // remain: the remaining pressure is external.
        let ceiling = policy.realPressureCeiling
        while let real = physFootprint() {
            let effective = await creditedRealReading(real, ceiling: ceiling, shrunk: &shrunk)
            guard case .step(.evict(let victim)) = policy.nextRealPressureStep(
                admitting: id.rawValue, reading: effective, in: memoryState()) else { break }
            await evictResident(PackageID(victim))
        }
    }

    /// A run or live-session token as the engine keys it (the policy carries it as a string).
    private func runToken(_ token: String) -> UInt64 {
        guard let value = UInt64(token) else { preconditionFailure("not an engine token: \(token)") }
        return value
    }

    /// The R-MEM-1 ceiling: `budget × highWatermark`, compared against `phys_footprint`.
    private var realPressureCeiling: UInt64 { memoryPolicy.realPressureCeiling }

    /// R-MEM-1's tenant step (1.44.0): `real` net of the declared bytes tenants dropped during
    /// this admission. When that is still over `ceiling`, and the admission has not yet asked under
    /// real pressure, the tenants not yet asked are asked for the overage first, then the reading
    /// is re-credited. `phys_footprint` lags a Metal release, so the DECLARED drop is what counts
    /// here. Without tenants this makes no request, and without a credit it returns `real`.
    private func creditedRealReading(_ real: UInt64, ceiling: UInt64,
                                     shrunk: inout ExternalShrinkLedger) async -> UInt64 {
        var effective = MemoryPolicy.credited(real, released: shrunk.releasedBytes)
        if effective > ceiling, !shrunk.askedUnderRealPressure, !externalTenantStates.isEmpty {
            shrunk.askedUnderRealPressure = true
            await requestExternalShrink(effective - ceiling, ledger: &shrunk)
            effective = MemoryPolicy.credited(real, released: shrunk.releasedBytes)
        }
        return effective
    }

    /// The V2 progress signal as a fraction: `step/totalSteps` of the run's latest report,
    /// 0 when unknown. Deliberately coarse — a denoise step 90/100 with decode still ahead
    /// reads as 0.9; good enough for "don't throw away minutes of GPU work".
    private func progressFraction(_ run: ActiveRun) -> Double {
        guard let report = run.latestReport,
              let step = report.step, let total = report.totalSteps, total > 0 else { return 0 }
        return Double(step) / Double(total)
    }

    /// Last-resort reclaim of a running victim's residency. `cancel` (the policy's `.preempt`)
    /// cancels it first — marking the handle so the victim's own `run()` recognizes the engine's
    /// doing and requeues; the policy awaits instead (`.awaitRun`) when the conduct is `.waiting`
    /// or the run's progress reads at/past the nearly-done threshold, where waiting preserves the
    /// work. Either way the run ends before its weights are evicted. The handle stays in `activeRuns` (the victim's catch path still reads its
    /// `preempted` marker; the victim's own `runAttempt` defer removes it) — eviction makes the
    /// package non-resident, which is what disqualifies it from being picked again.
    private func reclaimActiveRun(_ token: UInt64, cancel: Bool) async {
        guard let run = activeRuns[token] else { return }
        if cancel {
            activeRuns[token]?.preempted = true
            run.task.cancel()
        }
        _ = try? await run.task.value // prompt if cancelled; else runs to completion
        await evictResident(run.id)
    }

    private func evictResident(_ id: PackageID) async {
        // A live session holds the model too (contract 1.39.0). End it — and wait for its pump —
        // before unloading, or the weights stay alive past eviction and a chunk can race a
        // half-unloaded model into the caller's stream.
        await endLiveSessions(for: id, with: .livePreempted(id))
        guard let instance = residents.removeValue(forKey: id) else { return }
        await instance.unload()
        if let bytes = residentFootprint.removeValue(forKey: id) {
            governor.release(bytes)
        }
        await endWiredReservation(id)
        residentTransient.removeValue(forKey: id)
        lastUsed.removeValue(forKey: id)
        // Belt-and-braces on top of the package's own unload()-time clearCache: with the
        // knob on, eviction also returns pooled transients to the OS immediately.
        if gpuCache.trimAfterEvict {
            performPolicyTrim()
        }
    }

    private func touch(_ id: PackageID) {
        useClock &+= 1
        lastUsed[id] = useClock
    }

    // MARK: - Adapters (contract 1.53.0, AB-A-0189)

    /// Add (or replace) one curated adapter in the catalog requests resolve `AdapterRef.id`
    /// against. Validated first — a revision that is not a full commit hash, a malformed digest,
    /// a reference-conditioned adapter with no slots or no footprint all throw
    /// `EngineError.invalidAdapter` — then its licence is classified against the engine's
    /// `LicensePolicy` exactly as a package's weight licence is: recorded on
    /// `licenseAdvisories` under `.advisory` enforcement, `EngineError.licenseRejected` under
    /// `.blocking`.
    public func registerAdapter(_ descriptor: AdapterDescriptor) throws {
        let problems = descriptor.validationProblems
        guard problems.isEmpty else {
            throw EngineError.invalidAdapter(id: descriptor.id, problems: problems)
        }
        if !policy.admits(descriptor.license) {
            guard licenseEnforcement == .advisory else {
                throw EngineError.licenseRejected(.rejectedWeight(descriptor.license))
            }
            let advisory = LicenseAdvisory(repo: descriptor.source.repo, layer: .weight,
                                           license: descriptor.license, policy: policy)
            if !licenseAdvisories.contains(advisory) {
                licenseAdvisories.append(advisory)
                print("[License] adapter \(descriptor.id): \(advisory.summary)")
            }
        }
        if let previous = adapterCatalog[descriptor.id], previous != descriptor {
            print("[Adapters] replacing catalog entry \(descriptor.id) "
                + "(\(previous.source.sha256.prefix(12)) → \(descriptor.source.sha256.prefix(12)))")
        }
        adapterCatalog[descriptor.id] = descriptor
    }

    /// Register several catalog entries; stops at the first that throws.
    public func registerAdapters(_ descriptors: [AdapterDescriptor]) throws {
        for descriptor in descriptors { try registerAdapter(descriptor) }
    }

    /// Remove a catalog entry. Its file stays on disk; a `.loadTime` package built with it keeps
    /// it until a run names another set.
    public func unregisterAdapter(id: String) {
        adapterCatalog[id] = nil
    }

    /// Every catalog entry, by id.
    public var registeredAdapters: [AdapterDescriptor] {
        adapterCatalog.values.sorted { $0.id < $1.id }
    }

    public func adapter(id: String) -> AdapterDescriptor? { adapterCatalog[id] }

    /// The catalog entries the resolved package's surface for `capability` admits (base model,
    /// kind and format all match) — what a host offers for that model. Empty when the surface
    /// declares no `AdapterSupport`.
    public func adapters(for capability: Capability, package: PackageID? = nil) -> [AdapterDescriptor] {
        guard let id = try? resolve(capability, package),
              let support = packages[id]?.registration.manifest.surfaces
                .first(where: { $0.capability == capability })?.adapters
        else { return [] }
        return registeredAdapters.filter { support.mismatch($0, capability: capability) == nil }
    }

    /// Whether a run may fetch a missing adapter itself. `.preparedOnly` is the consent posture:
    /// runs never download, `prepareAdapters` does.
    public func setAdapterFetchPolicy(_ policy: AdapterFetchPolicy) {
        adapterFetchPolicy = policy
    }

    /// Whether the adapter still has to be downloaded (or was never hash-checked). `false` for an
    /// id not in the catalog — there is nothing the engine could fetch.
    public func adapterNeedsDownload(id: String) -> Bool {
        guard let descriptor = adapterCatalog[id] else { return false }
        return !modelStore.hasVerifiedAdapter(descriptor.source)
    }

    /// What fetching these adapters would cost, and whether the store volume can take it — the
    /// consent preview (MS-3's affordance, for adapters). Only adapters not yet verified on disk
    /// appear; ids not in the catalog are left out. Sizes come from the catalog's declared
    /// `bytes`, else from the hub listing at the PINNED revision; an unreachable hub reads as
    /// unknown (`totalBytes == nil`), never as "won't fit".
    public func adapterMaterializationPreview(_ ids: [String]) async -> MaterializationPreview {
        let missing = ids.compactMap { adapterCatalog[$0] }
            .filter { !modelStore.hasVerifiedAdapter($0.source) }
        var sources: [MaterializationPreview.Source] = []
        var total: UInt64? = 0
        for descriptor in missing {
            var bytes = descriptor.source.bytes
            if bytes == nil {
                bytes = try? await hubMetadata
                    .files(repo: descriptor.source.repo, revision: descriptor.source.revision)
                    .first { $0.path == descriptor.source.file }?.size
            }
            sources.append(MaterializationPreview.Source(role: "adapter:\(descriptor.id)",
                                                         repo: descriptor.source.repo,
                                                         expectedBytes: bytes))
            if let bytes, let running = total { total = running &+ bytes } else { total = nil }
        }
        return MaterializationPreview(sources: sources, totalBytes: sources.isEmpty ? 0 : total,
                                      freeBytes: modelStore.root.flatMap(MaterializationPreview.freeBytes(at:)))
    }

    /// Fetch and hash-check adapters NOW, whatever the fetch policy — the consent path: preview,
    /// ask, then call this. Returns each id's verified file. Bind `WeightDownloadProgress.sink`
    /// around the call to observe the download.
    /// - Throws: `PackageError.unsupportedRequestFeature` for an id not in the catalog,
    ///   `EngineError.adapterStoreUnset` without a models root, `EngineError.adapterDigestMismatch`
    ///   when the bytes are not the catalog's, or the materializer's own error.
    @discardableResult
    public func prepareAdapters(_ ids: [String]) async throws -> [String: URL] {
        var files: [String: URL] = [:]
        for id in ids {
            guard let descriptor = adapterCatalog[id] else {
                throw PackageError.unsupportedRequestFeature(
                    "adapter \"\(id)\" — not in the engine's adapter catalog")
            }
            files[id] = try await materializedAdapterFile(descriptor, fetch: true)
        }
        return files
    }

    /// The package a request runs on. With no package named and adapters asked for, the adapter
    /// implies its base model (AB-D-0155): when the capability's default does not admit them,
    /// the first backer that admits every one is chosen. When none does, the default stays and
    /// its pre-flight names the reason.
    private func resolveRoute(_ request: any CapabilityRequest, _ package: PackageID?) throws -> PackageID {
        let id = try resolve(request.capability, package)
        guard package == nil, let carrying = request as? any AdapterCarrying,
              !carrying.adapters.isEmpty, (try? adapterPlans(request, id: id)) == nil
        else { return id }
        for candidate in backing[request.capability] ?? [] where candidate != id {
            if (try? adapterPlans(request, id: candidate)) != nil { return candidate }
        }
        return id
    }

    /// Validate a request's adapters against the resolved surface and the catalog — the 1.53.0
    /// pre-flight, before admission and before any download. `[]` when the request carries none.
    private func adapterPlans(_ request: any CapabilityRequest,
                              id: PackageID) throws -> [AdapterSupport.Plan] {
        guard let carrying = request as? any AdapterCarrying, !carrying.adapters.isEmpty,
              let entry = packages[id],
              let surface = entry.registration.manifest.surfaces
                .first(where: { $0.capability == request.capability })
        else { return [] }
        guard let support = surface.adapters, surface.adaptersMatchCapability else {
            throw PackageError.unsupportedRequestFeature(
                "adapters — \(id) declares no adapter support (ToolDescriptor.adapters); choose a "
                    + "package that does, or drop the adapters")
        }
        if support.binding == .loadTime, !(entry.configuration is AdapterConfigured) {
            throw PackageError.unsupportedRequestFeature(
                "adapters — \(id) declares load-time adapters, but its configuration does not adopt "
                    + "AdapterConfigured, so the engine cannot build it with them")
        }
        return try support.plan(carrying.adapters, capability: request.capability,
                                quant: (entry.configuration as? QuantConfigured)?.quant,
                                lookup: { adapterCatalog[$0] })
    }

    /// Fetch, verify and stamp a request's adapters (always re-stamping — a caller's own
    /// `resolvedAdapters` never reaches the package).
    private func resolveAdapters(_ request: any CapabilityRequest,
                                 id: PackageID) async throws -> any CapabilityRequest {
        guard let carrying = request as? any AdapterCarrying else { return request }
        return try await stampAdapters(carrying, id: id)
    }

    private func stampAdapters<R: AdapterCarrying>(_ request: R, id: PackageID) async throws -> R {
        var resolved: [ResolvedAdapter] = []
        for plan in try adapterPlans(request, id: id) {
            let descriptor = plan.descriptor
            let file = try await materializedAdapterFile(descriptor,
                                                         fetch: adapterFetchPolicy == .onDemand)
            resolved.append(ResolvedAdapter(
                id: descriptor.id, kind: descriptor.kind, format: descriptor.format, fileURL: file,
                source: descriptor.source, strength: plan.strength,
                conditioning: plan.conditioning, footprint: descriptor.resolvedFootprint))
        }
        return request.resolving(resolved)
    }

    /// The verified local file for an adapter: reused when its marker says it was checked,
    /// hashed when it is present without one, otherwise downloaded at the pinned revision (when
    /// `fetch`) and hashed. A mismatching file is deleted and refused. Concurrent callers for one
    /// digest share a single fetch.
    private func materializedAdapterFile(_ descriptor: AdapterDescriptor,
                                         fetch: Bool) async throws -> URL {
        let store = modelStore
        guard store.root != nil, let file = store.adapterFile(for: descriptor.source) else {
            throw EngineError.adapterStoreUnset(id: descriptor.id)
        }
        if store.hasVerifiedAdapter(descriptor.source) { return file }
        let digest = descriptor.source.sha256
        if let inFlight = adapterFetches[digest] {
            try await inFlight.value
            return file
        }
        if !FileManager.default.fileExists(atPath: file.path), !fetch {
            throw EngineError.adapterNotMaterialized(id: descriptor.id)
        }
        let materializer = materializer
        let task = Task<Void, Error> {
            let fm = FileManager.default
            // Present but never verified (copied in, or its marker write was lost): hash it
            // before paying for a download.
            if fm.fileExists(atPath: file.path) {
                if try await AdapterDigest.sha256Detached(of: file) == digest {
                    store.writeAdapterMarker(for: descriptor)
                    return
                }
                try? fm.removeItem(at: file)
                guard fetch else { throw EngineError.adapterNotMaterialized(id: descriptor.id) }
            }
            try fm.createDirectory(at: file.deletingLastPathComponent(),
                                   withIntermediateDirectories: true)
            try await materializer.materializeFile(repo: descriptor.source.repo,
                                                   revision: descriptor.source.revision,
                                                   path: descriptor.source.file, to: file)
            let actual = try await AdapterDigest.sha256Detached(of: file)
            guard actual == digest else {
                try? fm.removeItem(at: file)
                throw EngineError.adapterDigestMismatch(id: descriptor.id, expected: digest,
                                                        actual: actual)
            }
            store.writeAdapterMarker(for: descriptor)
        }
        adapterFetches[digest] = task
        defer { adapterFetches[digest] = nil }
        try await task.value
        return file
    }

    /// Bring a `.loadTime` adapter package to the set this run names (contract 1.53.0). Runs
    /// inside the admission gate: when the resident set differs, wait for the package's in-flight
    /// runs, evict it, and re-stamp its `AdapterConfigured` configuration so `resident()` builds
    /// it with the new set. Conditioning inputs are per run and never part of the built set.
    private func reconcileLoadTimeAdapters(_ request: any CapabilityRequest, id: PackageID) async {
        guard let entry = packages[id],
              entry.registration.manifest.surfaces
                .first(where: { $0.capability == request.capability })?.adapters?.binding == .loadTime,
              var configured = entry.configuration as? AdapterConfigured
        else { return }
        let wanted = ((request as? any AdapterCarrying)?.resolvedAdapters ?? []).map {
            ResolvedAdapter(id: $0.id, kind: $0.kind, format: $0.format, fileURL: $0.fileURL,
                            source: $0.source, strength: $0.strength, footprint: $0.footprint)
        }
        let built = loadTimeAdapters[id] ?? configured.loadedAdapters
        guard wanted != built else { return }
        if residents[id] != nil {
            for run in activeRuns.values where run.id == id { _ = try? await run.task.value }
            await evictResident(id)
        }
        configured.loadedAdapters = wanted
        if let restamped = configured as? any PackageConfiguration {
            packages[id]?.configuration = restamped
        }
        loadTimeAdapters[id] = wanted
    }

    /// The persistent bytes of the adapter set a `.loadTime` package is built with.
    private func loadTimeAdapterBytes(_ id: PackageID) -> UInt64 {
        (loadTimeAdapters[id] ?? []).reduce(UInt64(0)) { $0 &+ $1.footprint.residentBytes }
    }

    // MARK: - GPU buffer-pool policy (N5)

    /// Drop MLX's buffer-recycling pool now, returning pooled (unreferenced) GPU memory to
    /// the OS. The explicit "after a burst of work" hook — mirrors what
    /// `MLXEngineTestKit.ValidationRun` does between measurement phases. Live tensors
    /// (`GPUPoolSnapshot.activeBytes`) are unaffected. Process-global and cheap; `nonisolated`
    /// so hosts can call it from any context without hopping the actor. Best-effort no-op in
    /// a process that can't initialize MLX's Metal device.
    public nonisolated func trimCaches() {
        try? MLX.withError { Memory.clearCache() }
    }

    /// A point-in-time reading of MLX's GPU buffer accounting (active / cache / peak / the
    /// effective cache limit) so consumers get pool observability without importing MLX.
    /// Process-global — one MLX pool per process, whichever engine reads it. `nil` when the
    /// process can't initialize MLX's Metal device (some CI/test runners) — a process where
    /// this is nil has no pool to observe.
    ///
    /// Under a managed policy, `cacheLimitBytes` is the cap **this engine applied**, not re-read
    /// from MLX (a cold `Memory.cacheLimit` getter read mutates the process-global limit — see
    /// `GPUPoolSnapshot.current(cacheLimitBytes:)`). Consequence of the documented last-write-wins
    /// precedence: a host that wrote `Memory.cacheLimit` *after* the engine's write landed is not
    /// reflected here. While the engine's write has NOT landed (AB-A-0130), the limit reported is
    /// MLX's own default — never the intended cap, which mlx-swift's getter echoes even after a
    /// failed write. `.unmanaged` engines, and engines that yielded to a later host write, report
    /// the live read.
    public nonisolated func gpuPoolSnapshot() -> GPUPoolSnapshot? {
        switch gpuCacheLimit.snapshotLimit {
        case .applied(let bytes): return GPUPoolSnapshot.current(cacheLimitBytes: bytes)
        case .mlxDefault: return GPUPoolSnapshot.currentUnderMLXDefaultLimit()
        case .live: return GPUPoolSnapshot.current()
        }
    }

    /// The GPU cache policy this engine was constructed with (the *configured* intent;
    /// `gpuPoolSnapshot().cacheLimitBytes` is the *effective* process-global value, which a
    /// later host write may have changed — last-write-wins).
    public nonisolated var gpuCachePolicy: GPUCacheConfiguration { gpuCache }

    /// The wired-limit coordination this engine was constructed with (the *configured* intent;
    /// `wiredLimitCeilingBytes` is what it resolved to on this device in this process — nil
    /// when `.disabled` or when the process can't initialize MLX's Metal device).
    public nonisolated var wiredLimitConfiguration: WiredLimitConfiguration { wiredLimit }
}

extension EngineError {
    /// The engine's error for a refusal by the admission policy (1.58.0).
    init(_ refusal: AdmissionRefusal) {
        switch refusal {
        case .exceedsBudget(let required, let budget):
            self = .exceedsMemoryBudget(required: required, budget: budget)
        case .externalTenantsHoldMemory(let required, let external, let budget):
            self = .externalTenantsHoldMemory(required: required, external: external, budget: budget)
        }
    }
}
