import Testing
import Foundation
import MLXToolKit
@testable import MLXServeCore

// Contract 1.69.0 (AB-T-0643; the lock is AB-D-0307): while a run, a stream or a cold load is in
// flight the engine keeps one announce claim in the fleet GPU lock folder, and removes it when
// the last one ends. All offline, each test in its own temporary lock folder passed as
// `.directory(...)`: `FLEET_GPU_DIR` is process-global and the suite runs in parallel, so no test
// sets it. Nothing here touches /Users/Shared/fleet-gpu.

// MARK: - Mocks

private func announceManifest(_ capability: Capability) -> PackageManifest {
    PackageManifest(
        license: LicenseDeclaration(weightLicense: .apache2, portCodeLicense: .apache2),
        provenance: Provenance(sourceRepo: "mock/announce-\(capability.rawValue)", revision: "main", tier: 1),
        requirements: RequirementsManifest(
            footprints: [QuantFootprint(quant: .int4, residentBytes: 1)],
            requiredBackends: [.metalGPU]),
        surfaces: capability == .tts
            ? [TTSContract.descriptor(name: "mock-announce-tts", summary: "mock", streaming: .audioChunk)]
            : [ToolDescriptor(name: "mock-announce-\(capability.rawValue)", capability: capability,
                              summary: "mock")])
}

/// What a gated mock does once the test lets it go.
private enum Ending: Sendable { case succeed, fail }

private struct MockFailure: Error, Equatable {}

/// Holds a mock inside `run()` / `load()` until the test opens it, and says when it got there.
private final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var opened = false
    private var enteredCount = 0
    var ending: Ending = .succeed

    func open() { lock.withLock { opened = true } }
    var entered: Int { lock.withLock { enteredCount } }

    /// Called by the mock: returns when the gate opens, throws when the task is cancelled.
    func hold() async throws {
        lock.withLock { enteredCount += 1 }
        while !lock.withLock({ opened }) {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(1))
        }
        if ending == .fail { throw MockFailure() }
    }

    /// Called by the test: returns once `count` holders are inside.
    func waitForEntered(_ count: Int) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while entered < count {
            guard ContinuousClock.now < deadline else { throw MockFailure() }
            try await Task.sleep(for: .milliseconds(1))
        }
    }
}

/// The gates the mocks read. Keyed by `weightsRepo`, so parallel tests never share one.
private enum Gates {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var runGates: [String: Gate] = [:]
    nonisolated(unsafe) private static var loadGates: [String: Gate] = [:]
    static func setRun(_ gate: Gate, for key: String) { lock.withLock { runGates[key] = gate } }
    static func setLoad(_ gate: Gate, for key: String) { lock.withLock { loadGates[key] = gate } }
    static func run(_ key: String) -> Gate? { lock.withLock { runGates[key] } }
    static func load(_ key: String) -> Gate? { lock.withLock { loadGates[key] } }
}

@InferenceActor private final class GatedLLM: ModelPackage {
    typealias Configuration = StandardConfiguration
    nonisolated static var manifest: PackageManifest { announceManifest(.llm) }
    private let key: String
    nonisolated init(configuration: StandardConfiguration) { key = configuration.weightsRepo }
    func load() async throws { try await Gates.load(key)?.hold() }
    func unload() async {}
    func run(_ request: any CapabilityRequest) async throws -> any CapabilityResponse {
        try await Gates.run(key)?.hold()
        return LLMResponse(text: "ok", finishReason: .stop)
    }
}

@InferenceActor private final class GatedStreamingTTS: ModelPackage, StreamEmitting {
    typealias Configuration = StandardConfiguration
    nonisolated static var manifest: PackageManifest { announceManifest(.tts) }
    private let key: String
    nonisolated init(configuration: StandardConfiguration) { key = configuration.weightsRepo }
    func load() async throws {}
    func unload() async {}
    private var response: TTSResponse {
        TTSResponse(audio: Audio(format: .wav, data: Data(count: 44), sampleRate: 22_050, channels: 1))
    }
    func run(_ request: any CapabilityRequest) async throws -> any CapabilityResponse {
        try await Gates.run(key)?.hold()
        return response
    }
    func runStream(_ request: any CapabilityRequest,
                   emit: @escaping @Sendable (TTSStreamChunk) -> Void) async throws -> any CapabilityResponse {
        try await Gates.run(key)?.hold()
        emit(TTSStreamChunk(samples: [0, 0], sampleRate: 22_050, index: 0, isFinal: true))
        return response
    }
}

// MARK: - Helpers

/// A temporary lock folder; with `announce/` inside unless the test is about its absence.
private func lockFolder(withAnnounce: Bool = true) throws -> URL {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fleet-gpu-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    if withAnnounce {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("announce"),
                                                withIntermediateDirectories: false)
    }
    return root
}

/// The claims a reader would see: names ending in `.json` only (Foundation's atomic write leaves
/// `<name>.json.sb-…` beside the target for an instant; AB-D-0307, corrected).
private func claims(in root: URL) -> [[String: Any]] {
    let announce = root.appendingPathComponent("announce")
    let names = (try? FileManager.default.contentsOfDirectory(atPath: announce.path)) ?? []
    return names.filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }.compactMap { name in
        guard let data = try? Data(contentsOf: announce.appendingPathComponent(name)) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}

private func packages(_ claim: [String: Any]) -> [String] {
    ((claim["detail"] as? [String: Any])?["packages"] as? [String]) ?? []
}

private func engine(_ announce: FleetGPUAnnounce) -> MLXServeEngine {
    let device = DeviceProfile(chipTier: .max, macOS: SemanticVersion(major: 26, minor: 0, patch: 0),
                               backends: [.metalGPU], totalMemoryBytes: 64_000_000_000)
    return MLXServeEngine(device: device, governor: MemoryGovernor(budgetBytes: 3_000_000_000),
                          gpuCache: GPUCacheConfiguration(limit: .unmanaged), wiredLimit: .disabled,
                          physFootprint: { nil }, fleetGPUAnnounce: announce)
}

private func key() -> String { "mock/\(UUID().uuidString)" }

// MARK: - A run

@Test func runInFlightShowsOneClaimInTheFormatAndRemovesIt() async throws {
    let root = try lockFolder()
    let e = engine(FleetGPUAnnounce(mode: .directory(root)))
    let k = key(), gate = Gate()
    Gates.setRun(gate, for: k)
    try await e.register(PackageRegistration.of(GatedLLM.self),
                         configuration: StandardConfiguration(weightsRepo: k))
    try await e.prepare(.llm)
    e.flushFleetGPUAnnounce()
    #expect(claims(in: root).isEmpty) // a resident package with nothing running is not announced

    let before = Date().timeIntervalSince1970
    let run = Task { try await e.run(LLMRequest(prompt: "x")) }
    try await gate.waitForEntered(1)
    e.flushFleetGPUAnnounce()

    let seen = claims(in: root)
    #expect(seen.count == 1)
    let claim = try #require(seen.first)
    #expect(claim["v"] as? Int == 1)
    #expect(claim["kind"] as? String == "announce")
    #expect(claim["pid"] as? Int == Int(ProcessInfo.processInfo.processIdentifier))
    #expect(claim["who"] as? String == "mlx-engine")
    #expect(claim["gpu_pid"] == nil)
    let since = try #require(claim["since"] as? Double)
    #expect(since >= before - 1 && since <= Date().timeIntervalSince1970 + 1) // Unix seconds, not ms
    #expect(packages(claim).count == 1)
    let names = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("announce").path)
    #expect(names.filter { $0.hasSuffix(".json") }
        == ["\(ProcessInfo.processInfo.processIdentifier).mlx-engine.json"])

    gate.open()
    let response = try await run.value
    #expect((response as? LLMResponse)?.text == "ok")
    e.flushFleetGPUAnnounce()
    #expect(claims(in: root).isEmpty)
}

// MARK: - Reference counting

@Test func concurrentRunsAcrossTwoEnginesShareOneClaimUntilTheLastEnds() async throws {
    let root = try lockFolder()
    let policy = FleetGPUAnnounce(mode: .directory(root))
    let first = engine(policy), second = engine(policy) // one process, two engines, one claim
    let k1 = key(), k2 = key(), k3 = key()
    let g1 = Gate(), g2 = Gate(), g3 = Gate()
    Gates.setRun(g1, for: k1); Gates.setRun(g2, for: k2); Gates.setRun(g3, for: k3)
    try await first.register(PackageRegistration.of(GatedLLM.self),
                             configuration: StandardConfiguration(weightsRepo: k1))
    try await first.register(PackageRegistration.of(GatedStreamingTTS.self),
                             configuration: StandardConfiguration(weightsRepo: k2))
    try await second.register(PackageRegistration.of(GatedLLM.self),
                              configuration: StandardConfiguration(weightsRepo: k3))

    let r1 = Task { try await first.run(LLMRequest(prompt: "x")) }
    try await g1.waitForEntered(1)
    first.flushFleetGPUAnnounce()
    let since = try #require(claims(in: root).first?["since"] as? Double)

    let r2 = Task { try await first.run(TTSRequest(text: "x")) }
    let r3 = Task { try await second.run(LLMRequest(prompt: "x")) }
    try await g2.waitForEntered(1)
    try await g3.waitForEntered(1)
    first.flushFleetGPUAnnounce()
    var seen = claims(in: root)
    #expect(seen.count == 1)
    #expect(packages(seen[0]).count == 2) // the two package ids in flight (both LLMs share one)
    #expect(seen[0]["since"] as? Double == since) // rewriting the detail keeps `since`

    g1.open()
    _ = try await r1.value
    first.flushFleetGPUAnnounce()
    seen = claims(in: root)
    #expect(seen.count == 1) // the first run ended; two are still in flight
    #expect(seen.first?["since"] as? Double == since)

    g2.open()
    _ = try await r2.value
    first.flushFleetGPUAnnounce()
    #expect(claims(in: root).count == 1) // the other engine's run still holds it

    g3.open()
    _ = try await r3.value
    second.flushFleetGPUAnnounce()
    #expect(claims(in: root).isEmpty)
}

// MARK: - Every exit removes it

@Test func claimIsGoneAfterACancelledRunAndAfterAThrowingRun() async throws {
    let root = try lockFolder()
    let e = engine(FleetGPUAnnounce(mode: .directory(root)))
    let k = key(), gate = Gate()
    Gates.setRun(gate, for: k)
    try await e.register(PackageRegistration.of(GatedLLM.self),
                         configuration: StandardConfiguration(weightsRepo: k))

    let cancelled = Task { try await e.run(LLMRequest(prompt: "x")) }
    try await gate.waitForEntered(1)
    e.flushFleetGPUAnnounce()
    #expect(claims(in: root).count == 1)
    cancelled.cancel()
    await #expect(throws: (any Error).self) { _ = try await cancelled.value }
    e.flushFleetGPUAnnounce()
    #expect(claims(in: root).isEmpty)

    gate.ending = .fail
    let failing = Task { try await e.run(LLMRequest(prompt: "x")) }
    try await gate.waitForEntered(2)
    e.flushFleetGPUAnnounce()
    #expect(claims(in: root).count == 1)
    gate.open()
    await #expect(throws: MockFailure()) { _ = try await failing.value }
    e.flushFleetGPUAnnounce()
    #expect(claims(in: root).isEmpty)
}

// MARK: - A stream and a cold load

@Test func streamInFlightShowsAClaim() async throws {
    let root = try lockFolder()
    let e = engine(FleetGPUAnnounce(mode: .directory(root)))
    let k = key(), gate = Gate()
    Gates.setRun(gate, for: k)
    try await e.register(PackageRegistration.of(GatedStreamingTTS.self),
                         configuration: StandardConfiguration(weightsRepo: k))

    let handle = e.stream(TTSRequest(text: "x"))
    try await gate.waitForEntered(1)
    e.flushFleetGPUAnnounce()
    #expect(claims(in: root).count == 1)

    gate.open()
    for try await _ in handle.chunks {}
    _ = try await handle.completion.value
    e.flushFleetGPUAnnounce()
    #expect(claims(in: root).isEmpty)
}

@Test func coldLoadShowsAClaimAndPreparingAResidentPackageDoesNot() async throws {
    let root = try lockFolder()
    let e = engine(FleetGPUAnnounce(mode: .directory(root)))
    let k = key(), gate = Gate()
    Gates.setLoad(gate, for: k)
    try await e.register(PackageRegistration.of(GatedLLM.self),
                         configuration: StandardConfiguration(weightsRepo: k))

    let prepare = Task { try await e.prepare(.llm) }
    try await gate.waitForEntered(1)
    e.flushFleetGPUAnnounce()
    #expect(claims(in: root).count == 1)

    gate.open()
    _ = try await prepare.value
    e.flushFleetGPUAnnounce()
    #expect(claims(in: root).isEmpty)

    try await e.prepare(.llm) // already resident: nothing loads
    e.flushFleetGPUAnnounce()
    #expect(gate.entered == 1)
    #expect(claims(in: root).isEmpty)
}

// MARK: - Best-effort

@Test func withoutTheAnnounceFolderNothingIsCreatedAndTheRunIsUnchanged() async throws {
    let root = try lockFolder(withAnnounce: false)
    let e = engine(FleetGPUAnnounce(mode: .directory(root)))
    let k = key(), gate = Gate()
    Gates.setRun(gate, for: k)
    try await e.register(PackageRegistration.of(GatedLLM.self),
                         configuration: StandardConfiguration(weightsRepo: k))

    let run = Task { try await e.run(LLMRequest(prompt: "x")) }
    try await gate.waitForEntered(1)
    e.flushFleetGPUAnnounce()
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty) // no `announce/` made

    gate.open()
    #expect((try await run.value as? LLMResponse)?.text == "ok")
    e.flushFleetGPUAnnounce()
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
}

@Test func aFolderThatCannotBeWrittenNeverFailsTheRun() async throws {
    let root = try lockFolder()
    let announce = root.appendingPathComponent("announce")
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: announce.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: announce.path) }
    let e = engine(FleetGPUAnnounce(mode: .directory(root)))
    try await e.register(PackageRegistration.of(GatedLLM.self),
                         configuration: StandardConfiguration(weightsRepo: key()))

    #expect((try await e.run(LLMRequest(prompt: "x")) as? LLMResponse)?.text == "ok")
    #expect((try await e.run(LLMRequest(prompt: "x")) as? LLMResponse)?.text == "ok")
    e.flushFleetGPUAnnounce()
    #expect(claims(in: root).isEmpty)
}

// MARK: - The switch

@Test func disabledWritesNothing() async throws {
    let root = try lockFolder()
    // `.disabled` has no folder of its own; the engine below would announce into the default one
    // if the switch leaked, so the proof is that it holds no announcer at all.
    let e = engine(.disabled)
    #expect(FleetGPUAnnouncer.shared(for: .disabled) == nil)
    let k = key(), gate = Gate()
    Gates.setRun(gate, for: k)
    try await e.register(PackageRegistration.of(GatedLLM.self),
                         configuration: StandardConfiguration(weightsRepo: k))
    let run = Task { try await e.run(LLMRequest(prompt: "x")) }
    try await gate.waitForEntered(1)
    e.flushFleetGPUAnnounce()
    #expect(claims(in: root).isEmpty)
    gate.open()
    #expect((try await run.value as? LLMResponse)?.text == "ok")
}

@Test func automaticResolvesTheFolderFromTheEnvironmentAndStaysOutOfTestRunners() {
    let auto = FleetGPUAnnounce.automatic
    #expect(auto.resolvedDirectory(environment: [:], inTestRunner: false) == FleetGPUAnnounce.defaultDirectory)
    #expect(auto.resolvedDirectory(environment: ["FLEET_GPU_DIR": "/tmp/x"], inTestRunner: false)?.path == "/tmp/x")
    for off in ["0", "false", "OFF", "no"] {
        #expect(auto.resolvedDirectory(environment: ["MLX_ENGINE_GPU_ANNOUNCE": off], inTestRunner: false) == nil)
    }
    #expect(auto.resolvedDirectory(environment: ["MLX_ENGINE_GPU_ANNOUNCE": "1"], inTestRunner: false)
        == FleetGPUAnnounce.defaultDirectory)
    #expect(auto.resolvedDirectory(environment: [:], inTestRunner: true) == nil)
    // This process is a test runner: a default engine holds no announcer, so the suite's mock
    // runs never show as GPU tenants on a development Mac.
    #expect(FleetGPUAnnounce.isTestRunner)
    #expect(FleetGPUAnnouncer.shared(for: .automatic) == nil)

    let explicit = FleetGPUAnnounce(mode: .directory(URL(fileURLWithPath: "/tmp/y")))
    #expect(explicit.resolvedDirectory(environment: ["MLX_ENGINE_GPU_ANNOUNCE": "0"], inTestRunner: true)?.path == "/tmp/y")
    #expect(FleetGPUAnnounce.disabled.resolvedDirectory(environment: [:], inTestRunner: false) == nil)
}
