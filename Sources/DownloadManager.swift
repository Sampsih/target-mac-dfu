import Foundation

@MainActor
final class DownloadManager: NSObject, ObservableObject {
    static let shared = DownloadManager()

    @Published private(set) var phase: DownloadPhase = .idle
    @Published private(set) var progress: Double = 0
    @Published private(set) var bytesWritten: Int64 = 0
    @Published private(set) var totalBytes: Int64 = 0
    @Published private(set) var speedBytesPerSecond: Double = 0
    @Published private(set) var estimatedSecondsRemaining: TimeInterval?
    @Published private(set) var activeFirmware: Firmware?
    @Published private(set) var completedURL: URL?

    var onCompletion: (@MainActor (Result<URL, Error>) -> Void)?

    private var session: URLSession!
    private var task: URLSessionDownloadTask?
    private var destination: URL?
    private var pausing = false
    private var lastSampleDate = Date()
    private var lastSampleBytes: Int64 = 0
    private var demoTask: Task<Void, Never>?
    private var demoModeActive = false
    private let resumeDataURL: URL
    private let resumeMetadataURL: URL

    init(support: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Target Mac DFU", isDirectory: true)) {
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        resumeDataURL = support.appendingPathComponent("download.resume")
        resumeMetadataURL = support.appendingPathComponent("download.json")
        super.init()
        let queue = OperationQueue()
        queue.name = "TargetMacDFU.DownloadDelegate"
        queue.maxConcurrentOperationCount = 1
        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 24 * 60 * 60
        configuration.allowsConstrainedNetworkAccess = true
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        restorePausedDownload()
    }

    func start(firmware: Firmware, directory: URL, demo: Bool = false) {
        guard !phase.isActive, firmware.validFileMetadata else {
            onCompletion?(.failure(AppError.message("Invalid IPSW file metadata.")))
            return
        }
        cancel(removeResumeData: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(firmware.filename)
        activeFirmware = firmware
        completedURL = nil
        progress = 0
        bytesWritten = 0
        totalBytes = firmware.size
        speedBytesPerSecond = 0
        estimatedSecondsRemaining = nil
        self.destination = destination
        if !demo { persistMetadata(firmware: firmware, directory: directory) }
        demoModeActive = demo

        if FileManager.default.fileExists(atPath: destination.path) {
            if demo {
                complete(destination)
            } else {
                validateAndComplete(destination, firmware: firmware)
            }
            return
        }

        if demo {
            startDemoDownload(destination: destination, size: max(1, firmware.size))
            return
        }
        demoModeActive = false

        let url: URL
        do {
            url = try IPSWValidator.validateDownloadURL(firmware.url)
        } catch {
            fail(error)
            return
        }
        phase = .downloading
        lastSampleDate = Date()
        lastSampleBytes = 0
        task = session.downloadTask(with: url)
        task?.resume()
    }

    func pause() {
        guard phase == .downloading else { return }
        guard !pausing else { return }
        speedBytesPerSecond = 0
        estimatedSecondsRemaining = nil
        if let demoTask {
            demoTask.cancel()
            self.demoTask = nil
            phase = .paused
            return
        }
        guard let current = task else { return }
        pausing = true
        current.cancel { [weak self] data in
            Task { @MainActor in
                guard let self, self.task === current else { return }
                try? FileManager.default.removeItem(at: self.resumeDataURL)
                if let data { try? data.write(to: self.resumeDataURL, options: .atomic) }
                self.task = nil
                self.phase = .paused
                self.pausing = false
            }
        }
    }

    func resume() {
        guard phase == .paused else { return }
        if demoModeActive, let firmware = activeFirmware, let destination = self.destination {
            startDemoDownload(destination: destination, size: max(1, firmware.size))
            return
        }
        guard let firmware = activeFirmware else { return }
        guard let data = try? Data(contentsOf: resumeDataURL) else {
            if let destination = self.destination {
                start(firmware: firmware, directory: destination.deletingLastPathComponent(), demo: demoModeActive)
            }
            return
        }
        phase = .downloading
        lastSampleDate = Date()
        lastSampleBytes = bytesWritten
        task = session.downloadTask(withResumeData: data)
        task?.resume()
    }

    func cancel(removeResumeData: Bool = true) {
        guard phase != .validating else { return }
        demoTask?.cancel()
        demoTask = nil
        demoModeActive = false
        task?.cancel()
        task = nil
        pausing = false
        if removeResumeData { clearResumeFiles() }
        if phase != .completed {
            phase = .idle
            progress = 0
            bytesWritten = 0
            speedBytesPerSecond = 0
            estimatedSecondsRemaining = nil
            activeFirmware = nil
        }
    }

    func prepareForTermination(completion: @escaping () -> Void) {
        guard phase == .downloading, let task else { completion(); return }
        pausing = true
        task.cancel { [weak self] data in
            Task { @MainActor in
                if let self, let data { try? data.write(to: self.resumeDataURL, options: .atomic) }
                completion()
            }
        }
    }

    var progressText: String {
        let percent = Int(progress * 100)
        let written = ByteCountFormatter.string(fromByteCount: bytesWritten, countStyle: .file)
        guard totalBytes > 0 else { return written }
        let total = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
        return "\(percent)% · \(written) / \(total)"
    }

    var progressValue: Double? { totalBytes > 0 ? progress : nil }

    func speedText(_ language: AppLanguage) -> String {
        guard speedBytesPerSecond > 0 else { return "" }
        return ByteCountFormatter.string(fromByteCount: Int64(speedBytesPerSecond), countStyle: .file) + (language == .russian ? "/с" : "/s")
    }

    private func startDemoDownload(destination: URL, size: Int64) {
        phase = .downloading
        let firstStep = min(100, Int(progress * 100) + 1)
        demoTask = Task { [weak self] in
            for step in firstStep...100 {
                guard !Task.isCancelled, let self else { return }
                try? await Task.sleep(nanoseconds: 25_000_000)
                guard !Task.isCancelled else { return }
                self.progress = Double(step) / 100
                self.totalBytes = size
                self.bytesWritten = Int64(Double(size) * self.progress)
                self.speedBytesPerSecond = Double(size) / 2.5
            }
            guard !Task.isCancelled, let self else { return }
            let data = Data(repeating: 0x54, count: Int(min(size, 10_000_000)))
            do {
                try data.write(to: destination, options: .withoutOverwriting)
                self.complete(destination)
            } catch { self.fail(error) }
        }
    }

    private func restorePausedDownload() {
        guard let data = try? Data(contentsOf: resumeMetadataURL),
              let metadata = try? JSONDecoder.history.decode(ResumeMetadata.self, from: data),
              metadata.firmware.validFileMetadata,
              (try? IPSWValidator.validateDownloadURL(metadata.firmware.url)) != nil,
              FileManager.default.fileExists(atPath: resumeDataURL.path) else { return }
        activeFirmware = metadata.firmware
        let destination = URL(fileURLWithPath: metadata.destinationDirectory, isDirectory: true)
            .appendingPathComponent(metadata.firmware.filename)
        self.destination = destination
        totalBytes = metadata.firmware.size
        phase = .paused
    }

    private func persistMetadata(firmware: Firmware, directory: URL) {
        let metadata = ResumeMetadata(
            firmware: firmware,
            destinationDirectory: directory.path,
            createdAt: Date()
        )
        if let data = try? JSONEncoder.history.encode(metadata) {
            try? data.write(to: resumeMetadataURL, options: .atomic)
        }
    }

    private func clearResumeFiles() {
        try? FileManager.default.removeItem(at: resumeDataURL)
        try? FileManager.default.removeItem(at: resumeMetadataURL)
    }

    private func complete(_ url: URL) {
        completedURL = url
        progress = 1
        bytesWritten = totalBytes > 0 ? totalBytes : bytesWritten
        speedBytesPerSecond = 0
        estimatedSecondsRemaining = nil
        phase = .completed
        clearResumeFiles()
        if !demoModeActive {
            CacheInspector.prune(
                directory: url.deletingLastPathComponent(),
                limitGB: AppSettings.shared.cacheLimitGB,
                excluding: url
            )
        }
        onCompletion?(.success(url))
    }

    private func fail(_ error: Error) {
        task = nil
        clearResumeFiles()
        phase = .failed(error.localizedDescription)
        speedBytesPerSecond = 0
        estimatedSecondsRemaining = nil
        onCompletion?(.failure(error))
    }

    private func validateAndComplete(_ url: URL, firmware: Firmware, movingTo destination: URL? = nil) {
        phase = .validating
        speedBytesPerSecond = 0
        estimatedSecondsRemaining = nil
        Task {
            do {
                let report = try await Task.detached {
                    let report = try IPSWValidator.validate(url: url, firmware: firmware)
                    if let destination {
                        // Never replace an IPSW created by someone else during the transfer.
                        try FileManager.default.moveItem(at: url, to: destination)
                        CacheInspector.markManaged(destination)
                    }
                    return report
                }.value
                totalBytes = report.fileSize
                complete(destination ?? url)
            } catch {
                if destination != nil { try? FileManager.default.removeItem(at: url) }
                fail(error)
            }
        }
    }
}

extension DownloadManager: URLSessionDownloadDelegate {
    nonisolated func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(request.url?.scheme?.lowercased() == "https" ? request : nil)
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        Task { @MainActor [weak self] in
            guard let self, self.task === downloadTask, !self.pausing else { return }
            let now = Date()
            let elapsed = now.timeIntervalSince(self.lastSampleDate)
            if elapsed >= 0.5 {
                self.speedBytesPerSecond = Double(max(0, totalBytesWritten - self.lastSampleBytes)) / elapsed
                self.lastSampleDate = now
                self.lastSampleBytes = totalBytesWritten
            }
            self.bytesWritten = totalBytesWritten
            if totalBytesExpectedToWrite > 0 { self.totalBytes = totalBytesExpectedToWrite }
            self.progress = self.totalBytes > 0 ? min(1, Double(totalBytesWritten) / Double(self.totalBytes)) : 0
            if self.speedBytesPerSecond > 0, self.totalBytes > totalBytesWritten {
                self.estimatedSecondsRemaining = Double(self.totalBytes - totalBytesWritten) / self.speedBytesPerSecond
            } else {
                self.estimatedSecondsRemaining = nil
            }
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        // URLSession removes location when this delegate method returns. Claim only a
        // unique temporary file until the main actor verifies the task's identity.
        let staged = location.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".ipsw")
        let result = Result {
            guard let response = downloadTask.response as? HTTPURLResponse,
                  (200...299).contains(response.statusCode), response.url?.scheme?.lowercased() == "https" else {
                throw URLError(.badServerResponse)
            }
            try FileManager.default.moveItem(at: location, to: staged)
        }
        Task { @MainActor [weak self] in
            guard let self, self.task === downloadTask, let firmware = self.activeFirmware,
                  let destination = self.destination else {
                if case .success = result { try? FileManager.default.removeItem(at: staged) }
                return
            }
            self.task = nil
            self.pausing = false
            switch result {
            case .success: self.validateAndComplete(staged, firmware: firmware, movingTo: destination)
            case .failure(let error): self.fail(error)
            }
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let error else { return }
        let nsError = error as NSError
        let resumeData = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard self.task === task, !self.pausing else { return }
            if let resumeData {
                try? resumeData.write(to: self.resumeDataURL, options: .atomic)
                self.task = nil
                self.speedBytesPerSecond = 0
                self.estimatedSecondsRemaining = nil
                self.phase = .paused
            } else {
                self.fail(error)
            }
        }
    }
}
