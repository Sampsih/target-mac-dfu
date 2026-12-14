import Foundation

@main
struct AppModelTests {
    @MainActor
    static func main() async throws {
        let backend = TestBackend()
        let model = AppModel(backend: backend, startMonitoring: false)
        model.device = DeviceInfo(type: "Mac14,7", ecid: "0x1234", mode: "DFU")
        model.dfuDetected = true
        model.selectedFirmware = Firmware(version: "15.0", build: "TEST", date: "", size: 0,
            url: "https://updates.cdn-apple.com/test.ipsw", sha1: "", sha256: nil,
            filename: "test-\(UUID().uuidString).ipsw", beta: false)
        let downloadPhase = model.downloads.phase
        let initialFirmware = model.selectedFirmware!
        try await testDownloads(initialFirmware)

        model.requestRecovery()
        try expect(model.busy && model.preflightRunning && model.controlsLocked, "Restore request locks controls synchronously")
        model.requestRecovery()
        model.runPreflightNow()
        model.enterDFU()
        model.downloadOnly()
        model.refreshFirmwares()
        try await waitUntilIdle(model)
        try expect(backend.capabilityCalls == 1, "rapid clicks run one preflight only")
        try expect(backend.dfuCalls == 0 && backend.restoreCalls == 0, "blocked preflight never sends DFU or Restore")
        try expect(model.downloads.phase == downloadPhase, "blocked preflight never starts a download")
        try expect(!model.preflightReady && !model.controlsLocked && model.operations.current == nil, "failed preflight releases the gate")

        backend.changedDevice = true
        model.runPreflightNow()
        try await waitUntilIdle(model)
        try expect(model.preflightChecks.first { $0.id == "device" }?.state == .failed, "preflight detects changed ECID")

        backend.disconnected = true
        model.runPreflightNow()
        try await waitUntilIdle(model)
        try expect(model.preflightChecks.first { $0.id == "device" }?.state == .failed, "disconnected target fails preflight")
        try expect(!model.controlsLocked && backend.restoreCalls == 0, "connection failure releases the gate without Restore")

        backend.disconnected = false
        model.firmwares = [initialFirmware]
        model.deviceName = "Old Mac"
        model.lastCatalogRefresh = Date()
        await model.refreshDevice(silent: true)
        try expect(model.device?.ecid == "0x5678" && model.deviceName != "Old Mac", "new target replaces old name")
        try expect(model.firmwares.isEmpty && model.selectedFirmware == nil && model.lastCatalogRefresh == nil,
                   "device change invalidates catalog and selection even when refresh fails")
        try expect(model.preflightChecks.isEmpty, "old readiness checks discarded")
        model.selectedFirmware = initialFirmware
        model.preflightChecks = [PreflightCheck(id: "test", state: .passed, title: "", detail: "")]
        model.selectedFirmware = nil
        try expect(!model.preflightReady, "selection change resets readiness")

        model.sessionPhase = .completed
        model.status = "Completed"
        model.detail = "Next steps remain visible"
        let calls = backend.detectCalls
        await model.refreshDevice(silent: true)
        try expect(backend.detectCalls == calls && model.sessionPhase == .completed, "monitoring preserves completion guidance")
        model.sessionPhase = .recoveryNeeded
        await model.refreshDevice(silent: true)
        try expect(backend.detectCalls == calls && model.sessionPhase == .recoveryNeeded, "monitoring preserves recovery failure")

        for language in AppLanguage.allCases {
            try expect(!AppModel.completionDetail(for: "Mac14,7", language: language).isEmpty, "Apple silicon completion guidance")
            try expect(!AppModel.completionDetail(for: "MacBookPro16,1", language: language).isEmpty, "T2 completion guidance")
        }
        print("App model tests passed")
    }

    @MainActor
    private static func testDownloads(_ firmware: Firmware) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let downloads = DownloadManager(support: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        try expect(downloads.progressValue == nil && !downloads.progressText.contains("%"), "unknown size is indeterminate")
        downloads.start(firmware: firmware, directory: directory, demo: true)
        for _ in 0..<100 {
            if downloads.progress > 0 { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let pausedAt = downloads.progress
        downloads.pause()
        try await Task.sleep(nanoseconds: 60_000_000)
        try expect(pausedAt > 0 && downloads.progress == pausedAt && downloads.speedBytesPerSecond == 0, "pause freezes progress and clears speed")
        downloads.resume()
        try await Task.sleep(nanoseconds: 100_000_000)
        try expect(downloads.progress > pausedAt, "resume continues from pause")
        downloads.cancel()
        try await Task.sleep(nanoseconds: 60_000_000)
        try expect(downloads.phase == .idle && downloads.progress == 0, "cancel ignores late progress")

        let existing = directory.appendingPathComponent(firmware.filename)
        let original = Data("user file".utf8)
        try original.write(to: existing)
        downloads.start(firmware: firmware, directory: directory)
        for _ in 0..<100 {
            if downloads.phase != .validating { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        guard case .failed = downloads.phase else { throw TestFailure("bad archive accepted") }
        let preserved = try Data(contentsOf: existing)
        try expect(preserved == original, "failed validation leaves the existing file alone")
        try original.write(to: directory.appendingPathComponent("other.part"))
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("folder.ipsw"), withIntermediateDirectories: false)
        try expect(CacheInspector.ipswFiles(in: directory).isEmpty, "unmanaged files and folders are not cache")
        CacheInspector.markManaged(existing)
        try expect(CacheInspector.ipswFiles(in: directory).map(\.lastPathComponent) == [firmware.filename], "only app-owned files are cache")
    }

    @MainActor
    private static func waitUntilIdle(_ model: AppModel) async throws {
        for _ in 0..<300 {
            if !model.busy { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw TestFailure("Operation did not release its gate")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ name: String) throws {
        if !condition() { throw TestFailure(name) }
    }
}

private final class TestBackend: BackendServing, @unchecked Sendable {
    var demoMode = false
    var changedDevice = false
    var disconnected = false
    var capabilityCalls = 0
    var detectCalls = 0
    var dfuCalls = 0
    var restoreCalls = 0

    func run(_ arguments: [String], onOutput: ((String) -> Void)?) async throws -> String {
        switch arguments.first {
        case "capabilities":
            capabilityCalls += 1
            try await Task.sleep(nanoseconds: 30_000_000)
            return #"{"configuratorInstalled":true,"configuratorPath":"","cfgutilInstalled":false,"cfgutilPath":""}"#
        case "detect":
            detectCalls += 1
            if disconnected { throw NSError(domain: "TargetMacDFU.Backend", code: 6) }
            return changedDevice
                ? #"{"type":"Mac14,7","ecid":"0x5678","mode":"DFU"}"#
                : #"{"type":"Mac14,7","ecid":"0x1234","mode":"DFU"}"#
        case "dfu": dfuCalls += 1
        case "recover": restoreCalls += 1
        default: break
        }
        throw TestFailure("Unexpected backend command")
    }
}

private struct TestFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
