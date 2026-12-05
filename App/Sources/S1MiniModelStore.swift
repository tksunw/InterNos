// Download, verification and removal of the S1-mini model file.
//
// This is the only code in Internos that fetches anything other than an app
// update, and it runs only when the user clicks Download in Settings: one HTTPS
// GET of a file pinned by repository commit, from Hugging Face (PRIVACY.md).
// Nothing is installed unless its SHA-256 matches the hash compiled into the app
// (S1MiniModelFile.sha256), so the embedded llama.cpp only ever parses the one
// file that was reviewed.

import CryptoKit
import Foundation

@MainActor
final class S1MiniModelStore: ObservableObject {
    static let shared = S1MiniModelStore()

    enum State: Equatable {
        case notInstalled
        case downloading(fraction: Double)
        case verifying
        case installed
        case failed(String)
    }

    enum InstallError: Error, Equatable {
        case wrongSize
        case wrongChecksum
    }

    @Published private(set) var state: State

    private let destination: URL
    private var session: URLSession?
    private var downloadTask: URLSessionDownloadTask?
    /// Names one download; a callback from a cancelled or replaced one is ignored.
    private var generation = 0

    init(destination: URL = S1MiniModelFile.defaultURL()) {
        self.destination = destination
        state = S1MiniModelFile.installedURL(at: destination) != nil ? .installed : .notInstalled
    }

    /// Picks up a file added or removed behind the app's back (Settings re-reads
    /// on appear). Leaves a download in progress alone.
    func refresh() {
        switch state {
        case .downloading, .verifying: return
        case .notInstalled, .installed, .failed:
            if S1MiniModelFile.installedURL(at: destination) != nil {
                state = .installed
            } else if state == .installed {
                state = .notInstalled
            }
        }
    }

    func download() {
        switch state {
        case .downloading, .verifying, .installed: return
        case .notInstalled, .failed: break
        }
        generation += 1
        let current = generation
        let directory = destination.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            state = .failed("Couldn't create the model folder.")
            Log.error("S1-mini model folder creation failed (\(type(of: error)))")
            return
        }
        let staging = directory.appendingPathComponent(".\(S1MiniModelFile.fileName).\(UUID().uuidString).tmp")
        let delegate = DownloadDelegate(
            staging: staging,
            onProgress: { [weak self] fraction in
                Task { @MainActor in
                    guard let self, self.generation == current, case .downloading = self.state else { return }
                    self.state = .downloading(fraction: fraction)
                }
            },
            onFinish: { [weak self] failure in
                Task { @MainActor in self?.downloadEnded(generation: current, staging: staging, failure: failure) }
            })
        // Ephemeral: no cookies, no cache, nothing kept about the request.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 60 * 60
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        let task = session.downloadTask(with: S1MiniModelFile.downloadURL)
        self.session = session
        downloadTask = task
        state = .downloading(fraction: 0)
        Log.info("S1-mini model download started")
        task.resume()
    }

    func cancel() {
        guard case .downloading = state else { return }
        generation += 1
        downloadTask?.cancel()
        endSession()
        state = .notInstalled
        Log.info("S1-mini model download cancelled")
    }

    /// Deletes the installed model. The runtime lets go of it first.
    func remove() {
        guard state == .installed else { return }
        S1MiniRuntime.shared.shutdown()
        try? FileManager.default.removeItem(at: destination)
        state = S1MiniModelFile.installedURL(at: destination) != nil ? .installed : .notInstalled
        Log.info("S1-mini model removed")
    }

    private func endSession() {
        session?.finishTasksAndInvalidate()
        session = nil
        downloadTask = nil
    }

    private func downloadEnded(generation ended: Int, staging: URL, failure: String?) {
        guard ended == generation else {
            try? FileManager.default.removeItem(at: staging)
            return
        }
        endSession()
        if let failure {
            try? FileManager.default.removeItem(at: staging)
            state = .failed(failure)
            Log.error("S1-mini model download failed")
            return
        }
        state = .verifying
        let destination = destination
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = Result {
                try Self.install(
                    staged: staging, at: destination,
                    expectedSHA256: S1MiniModelFile.sha256, expectedSize: S1MiniModelFile.byteCount)
            }
            await self?.installEnded(generation: ended, result: result)
        }
    }

    private func installEnded(generation ended: Int, result: Result<Void, Error>) {
        guard ended == generation else { return }
        switch result {
        case .success:
            state = .installed
            Log.info("S1-mini model installed")
            // First load compiles the Metal shaders (about 5 s, once per app
            // version); do it now rather than under the first dictation.
            S1MiniRuntime.shared.prewarm(modelURL: destination)
        case .failure(let error):
            Log.error("S1-mini model install failed (\(error))")
            switch error as? InstallError {
            case .wrongSize, .wrongChecksum:
                state = .failed("The downloaded file didn't match the expected checksum and was discarded.")
            case nil:
                state = .failed("Couldn't save the model file.")
            }
        }
    }

    /// Verifies a staged file and moves it into place, or deletes it and throws.
    /// Nothing reaches `destination` unverified.
    nonisolated static func install(
        staged: URL, at destination: URL, expectedSHA256: String, expectedSize: Int64
    ) throws {
        do {
            let size = (try FileManager.default.attributesOfItem(atPath: staged.path)[.size] as? NSNumber)?.int64Value
            guard size == expectedSize else { throw InstallError.wrongSize }
            guard try sha256(of: staged) == expectedSHA256.lowercased() else { throw InstallError.wrongChecksum }
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staged.path)
            // rename(2) replaces an existing file atomically, as CustomizationStore does.
            guard rename(staged.path, destination.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
    }

    nonisolated static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// URLSession calls this on its own queue; it only moves the finished file out of
/// the way (the system deletes it when the callback returns) and reports back.
private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let staging: URL
    private let onProgress: @Sendable (Double) -> Void
    /// nil on success (the file is at `staging`), otherwise a message for Settings.
    private let onFinish: @Sendable (String?) -> Void
    private let lock = NSLock()
    private var finished = false

    init(staging: URL, onProgress: @escaping @Sendable (Double) -> Void, onFinish: @escaping @Sendable (String?) -> Void) {
        self.staging = staging
        self.onProgress = onProgress
        self.onFinish = onFinish
    }

    private func finish(_ failure: String?) {
        let first = lock.withLock {
            defer { finished = true }
            return !finished
        }
        if first { onFinish(failure) }
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        // The pinned size, not the server's Content-Length, is the denominator.
        onProgress(min(1, Double(totalBytesWritten) / Double(S1MiniModelFile.byteCount)))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else {
            finish("The download server refused the request. Try again later.")
            return
        }
        do {
            try FileManager.default.moveItem(at: location, to: staging)
            finish(nil)
        } catch {
            finish("Couldn't save the model file.")
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        if (error as? URLError)?.code == .cancelled { return }
        finish("The download didn't finish. Check the connection and try again.")
    }
}
