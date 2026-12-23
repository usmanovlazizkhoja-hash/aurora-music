import Foundation

/// Downloads files. Tests answer with prepared files.
protocol FileDownloading: Sendable {
    /// Downloads into a temporary file, which the caller owns.
    /// - Parameter progress: Receives the loaded share, from 0 to 1, if the size is known.
    func download(from url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> DownloadedFile
}

struct DownloadedFile: Sendable {
    let url: URL
    let mimeType: String?
    let suggestedName: String?
}

/// Leaves downloads to the system, which goes on with them while the screen is locked and while
/// AURORA is suspended, and waits for the connection to return.
struct BackgroundDownloads: FileDownloading {
    static let identifier = "aurora.downloads"

    private let session: URLSession
    private let events = DownloadEvents()

    static var configuration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.background(withIdentifier: identifier)
        configuration.isDiscretionary = false
        configuration.sessionSendsLaunchEvents = true
        // Several songs of an album come from the same server.
        configuration.httpMaximumConnectionsPerHost = 3
        configuration.timeoutIntervalForResource = 6 * 60 * 60
        return configuration
    }

    init(configuration: URLSessionConfiguration = Self.configuration) {
        configuration.httpAdditionalHeaders = ["User-Agent": URLSessionHTTPClient.userAgent]
        configuration.httpCookieStorage = nil
        session = URLSession(configuration: configuration, delegate: events, delegateQueue: nil)
    }

    func download(from url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> DownloadedFile {
        try Task.checkCancellation()
        if let file = events.takeFile(from: url) { return file }
        // The system may still be loading it for an earlier run of the app.
        let running = await session.allTasks.first { $0.originalRequest?.url == url && !events.isAwaited($0) }
        let task = running ?? session.downloadTask(with: url)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                events.wait(for: task, isNew: running == nil, url: url, progress: progress, continuation: continuation)
                if running == nil { task.resume() }
            }
        } onCancel: {
            task.cancel()
        }
    }
}

/// Hands the events of the session to whoever waits for the file. Files that nobody waits for
/// yet, because the app was started again meanwhile, are kept until they are asked for.
private final class DownloadEvents: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private struct Waiter {
        let progress: @Sendable (Double) -> Void
        let continuation: CheckedContinuation<DownloadedFile, any Error>
    }

    private let lock = NSLock()
    private var waiters: [Int: Waiter] = [:]
    /// Results of tasks that have a file but have not ended yet.
    private var results: [Int: Result<DownloadedFile, any Error>] = [:]
    private var unclaimed: [URL: Result<DownloadedFile, any Error>] = [:]

    func isAwaited(_ task: URLSessionTask) -> Bool {
        lock.withLock { waiters[task.taskIdentifier] != nil }
    }

    /// An earlier failure is forgotten: the file is loaded again.
    func takeFile(from url: URL) -> DownloadedFile? {
        try? lock.withLock { unclaimed.removeValue(forKey: url) }?.get()
    }

    func wait(
        for task: URLSessionTask,
        isNew: Bool,
        url: URL,
        progress: @escaping @Sendable (Double) -> Void,
        continuation: CheckedContinuation<DownloadedFile, any Error>
    ) {
        let ended = lock.withLock { () -> Result<DownloadedFile, any Error>? in
            // The task may have ended just now. An older failure says nothing about a new task.
            if !isNew, let result = unclaimed.removeValue(forKey: url) { return result }
            waiters[task.taskIdentifier] = Waiter(progress: progress, continuation: continuation)
            return nil
        }
        if let ended { continuation.resume(with: ended) }
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let share = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        lock.withLock { waiters[downloadTask.taskIdentifier] }?.progress(min(max(share, 0), 1))
    }

    /// The file is gone when this returns, so it is moved at once.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let result = Result { () throws -> DownloadedFile in
            guard let response = downloadTask.response else { throw OnlineError.noConnection }
            try URLSessionHTTPClient.check(response, from: downloadTask.originalRequest?.url)
            let target = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).download")
            try FileManager.default.moveItem(at: location, to: target)
            return DownloadedFile(url: target, mimeType: response.mimeType, suggestedName: response.suggestedFilename)
        }
        lock.withLock { results[downloadTask.taskIdentifier] = result }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let url = task.originalRequest?.url
        let waiter = lock.withLock { () -> (Waiter, Result<DownloadedFile, any Error>)? in
            let received = results.removeValue(forKey: task.taskIdentifier)
            let result: Result<DownloadedFile, any Error> = if let error {
                .failure(URLSessionHTTPClient.translate(error, url: url))
            } else {
                received ?? .failure(OnlineError.unavailable(service: url?.host() ?? ""))
            }
            if let waiter = waiters.removeValue(forKey: task.taskIdentifier) { return (waiter, result) }
            if let url { unclaimed[url] = result }
            return nil
        }
        if let (waiter, result) = waiter { waiter.continuation.resume(with: result) }
    }
}
