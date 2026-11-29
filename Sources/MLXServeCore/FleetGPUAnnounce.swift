import Foundation

/// Whether the engine tells the development fleet's GPU lock that it has GPU work in flight
/// (contract 1.69.0, AB-T-0643; the lock is AB-D-0307).
///
/// On a Mac where development sessions share one GPU, a timing or an exact-frame check taken while
/// another process draws measures both. The fleet's answer is a folder of *claims*
/// (`/Users/Shared/fleet-gpu/`, read by `bridge gpu status` and `bridge gpu run`). The engine
/// writes one **announce** claim while a run, a stream or a package load is in flight and removes
/// it when the last one ends. An announce claim blocks nobody: it only makes the work visible.
///
/// What the engine never does: create the folder, take or wait on the exclusive claim, announce
/// idle residents (weights loaded, nothing running), announce external tenants (it knows their
/// bytes, not when they draw: the host announces those), or fail or delay a run because a write
/// failed. On a Mac without the folder the cost is one `stat` each time the engine goes from idle
/// to busy.
public struct FleetGPUAnnounce: Sendable, Equatable {

    public enum Mode: Sendable, Equatable {
        /// Announce into the fleet folder when it exists: `FLEET_GPU_DIR` if set, else
        /// `/Users/Shared/fleet-gpu`. Off when the environment has `MLX_ENGINE_GPU_ANNOUNCE=0`
        /// (a host that announces for its workers can set it for them without rebuilding a
        /// plugin), and off inside a test runner (XCTest or swift-testing), whose mock runs do
        /// no GPU work and would otherwise show as tenants to every measurement on the Mac.
        case automatic
        /// Never announce. For a host that announces for itself.
        case disabled
        /// Announce into this lock folder (the one that holds `announce/`), whatever the
        /// environment says and also inside a test runner. For tests and unusual hosts.
        case directory(URL)
    }

    public var mode: Mode
    /// The claim's `who` label. Keep it short and without `/`; it is part of the file name.
    public var who: String

    public init(mode: Mode = .automatic, who: String = "mlx-engine") {
        self.mode = mode
        self.who = who
    }

    public static let automatic = FleetGPUAnnounce()
    public static let disabled = FleetGPUAnnounce(mode: .disabled)

    /// The fleet's stable lock folder (AB-D-0307 section 1).
    public static let defaultDirectory = URL(fileURLWithPath: "/Users/Shared/fleet-gpu", isDirectory: true)

    /// The lock folder this policy announces into, or nil when it does not announce.
    func resolvedDirectory(environment: [String: String] = ProcessInfo.processInfo.environment,
                           inTestRunner: Bool = FleetGPUAnnounce.isTestRunner) -> URL? {
        switch mode {
        case .disabled:
            return nil
        case .directory(let url):
            return url
        case .automatic:
            if let flag = environment["MLX_ENGINE_GPU_ANNOUNCE"]?.lowercased(),
               ["0", "false", "off", "no"].contains(flag) { return nil }
            if inTestRunner { return nil }
            if let override = environment["FLEET_GPU_DIR"], !override.isEmpty {
                return URL(fileURLWithPath: override, isDirectory: true)
            }
            return Self.defaultDirectory
        }
    }

    /// True in an XCTest or swift-testing runner process.
    static let isTestRunner: Bool = {
        let environment = ProcessInfo.processInfo.environment
        if environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestBundlePath"] != nil
            || environment["XCTestSessionIdentifier"] != nil { return true }
        let name = ProcessInfo.processInfo.processName.lowercased()
        return name == "xctest" || name.hasSuffix("xctest") || name.contains("swiftpm-testing-helper")
    }()
}

/// The process's one announce claim for a lock folder, reference-counted across every engine and
/// every concurrent run in the process (AB-D-0307 section 3: one claim per process is enough).
///
/// `begin` and `end` only count, under a lock; the file work runs on a serial utility queue, so
/// the engine actor never waits on the file system. The queue applies the newest state, so a
/// burst of runs costs one write.
final class FleetGPUAnnouncer: @unchecked Sendable {

    private static let registryLock = NSLock()
    nonisolated(unsafe) private static var registry: [String: FleetGPUAnnouncer] = [:]

    /// The announcer for a policy, shared by every engine in the process that resolves to the same
    /// folder and label. Nil when the policy does not announce.
    static func shared(for policy: FleetGPUAnnounce) -> FleetGPUAnnouncer? {
        guard let directory = policy.resolvedDirectory() else { return nil }
        let key = directory.standardizedFileURL.path + "\u{0}" + policy.who
        registryLock.lock()
        defer { registryLock.unlock() }
        if let existing = registry[key] { return existing }
        let made = FleetGPUAnnouncer(directory: directory, who: policy.who)
        registry[key] = made
        return made
    }

    private let announceDirectory: URL
    private let claimURL: URL
    private let who: String
    private let pid = ProcessInfo.processInfo.processIdentifier
    private let queue = DispatchQueue(label: "mlx-engine.fleet-gpu-announce", qos: .utility)

    private let lock = NSLock()
    /// Package id → how many runs, streams or loads of it are in flight.
    private var inFlight: [String: Int] = [:]
    private var generation: UInt64 = 0

    // Queue-confined.
    /// When the current claim was first written; kept across rewrites, cleared when it is removed.
    private var since: Double?
    private var written: [String]?
    private var applied: UInt64 = 0
    private var loggedFailure = false

    init(directory: URL, who: String) {
        self.announceDirectory = directory.appendingPathComponent("announce", isDirectory: true)
        self.who = who
        let safeWho = who.map { $0 == "/" || $0 == ":" ? "-" : $0 }
        self.claimURL = announceDirectory.appendingPathComponent("\(pid).\(String(safeWho)).json")
    }

    /// One more run, stream or load of `package` is in flight.
    func begin(_ package: String) {
        lock.lock()
        inFlight[package, default: 0] += 1
        generation &+= 1
        let snapshot = (generation, inFlight.keys.sorted())
        lock.unlock()
        queue.async { self.apply(generation: snapshot.0, packages: snapshot.1) }
    }

    /// The matching end of one `begin`.
    func end(_ package: String) {
        lock.lock()
        if let count = inFlight[package] {
            inFlight[package] = count > 1 ? count - 1 : nil
        }
        generation &+= 1
        let snapshot = (generation, inFlight.keys.sorted())
        lock.unlock()
        queue.async { self.apply(generation: snapshot.0, packages: snapshot.1) }
    }

    /// Wait until every `begin` and `end` so far has reached the file system. For tests and for a
    /// harness that reads `bridge gpu status` right after a call.
    func flush() {
        queue.sync {}
    }

    /// The claim file this process writes. For tests.
    var claimFileURL: URL { claimURL }

    private func apply(generation: UInt64, packages: [String]) {
        // A newer state is already queued behind this one: let it do the work.
        lock.lock()
        let newest = self.generation
        lock.unlock()
        guard generation == newest, generation != applied else { return }
        applied = generation

        if packages.isEmpty {
            if written != nil {
                try? FileManager.default.removeItem(at: claimURL)
            }
            written = nil
            since = nil
            return
        }
        guard packages != written else { return }
        // An announcer never creates the folder: no `announce/` means this Mac does no
        // development. One `stat`, no log.
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: announceDirectory.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return }

        let started = since ?? Date().timeIntervalSince1970
        var detail: [String: Any] = ["packages": packages,
                                     "process": ProcessInfo.processInfo.processName]
        if let bundleID = Bundle.main.bundleIdentifier { detail["bundle_id"] = bundleID }
        var claim: [String: Any] = ["v": 1, "kind": "announce", "pid": Int(pid), "who": who,
                                    "since": started, "detail": detail]
        if let host = Self.hostname { claim["host"] = host }
        do {
            let data = try JSONSerialization.data(withJSONObject: claim, options: [.sortedKeys])
            try data.write(to: claimURL, options: .atomic)
            since = started
            written = packages
        } catch {
            // Best-effort (a sandbox denial, a full disk): the run goes on, and the next change
            // of state tries again. Said once.
            if !loggedFailure {
                loggedFailure = true
                print("[MLXServeEngine] fleet GPU announce not written (\(claimURL.path)): \(error.localizedDescription). Runs are not affected.")
            }
        }
    }

    /// `gethostname`, not `ProcessInfo.hostName`, which can wait on a name lookup.
    private static let hostname: String? = {
        var buffer = [CChar](repeating: 0, count: 256)
        guard gethostname(&buffer, buffer.count - 1) == 0 else { return nil }
        let name = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return name.isEmpty ? nil : name
    }()
}
