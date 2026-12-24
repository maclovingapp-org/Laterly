import Foundation

/// Loads one address into memory and stops as soon as it is larger than allowed. `URLSession.data(for:)` hands
/// the body over only when it's complete, and a server can send one that never ends.
final class LimitedLoader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    struct TooLarge: Error {}

    private let limit: @Sendable (URLResponse) -> Int
    private let lock = NSLock()
    private var allowed = 0
    private var data = Data()
    private var response: URLResponse?
    private var result: Result<(Data, URLResponse), any Error>?
    private var continuation: CheckedContinuation<(Data, URLResponse), any Error>?

    private init(limit: @escaping @Sendable (URLResponse) -> Int) { self.limit = limit }

    static func load(_ request: URLRequest, session: URLSession, limit: @escaping @Sendable (URLResponse) -> Int) async throws -> (Data, URLResponse) {
        let loader = LimitedLoader(limit: limit)
        let task = session.dataTask(with: request)
        task.delegate = loader
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                loader.wait(continuation)
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private func wait(_ continuation: CheckedContinuation<(Data, URLResponse), any Error>) {
        lock.lock()
        // A cancelled task can end before anyone waits for it.
        guard let result else {
            self.continuation = continuation
            lock.unlock()
            return
        }
        lock.unlock()
        continuation.resume(with: result)
    }

    /// The first outcome counts; later ones (the cancel that follows "too large") are ignored.
    private func finish(_ outcome: Result<(Data, URLResponse), any Error>) {
        lock.lock()
        guard result == nil else { return lock.unlock() }
        result = outcome
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(with: outcome)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        let allowed = limit(response)
        lock.withLock {
            self.response = response
            self.allowed = allowed
        }
        if response.expectedContentLength > Int64(allowed) {
            finish(.failure(TooLarge()))
            completionHandler(.cancel)
        } else {
            completionHandler(.allow)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        let isTooLarge = lock.withLock {
            data.append(chunk)
            return data.count > allowed
        }
        if isTooLarge {
            finish(.failure(TooLarge()))
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let error { return finish(.failure(error)) }
        let loaded = lock.withLock { response.map { (data, $0) } }
        finish(loaded.map { .success($0) } ?? .failure(URLError(.badServerResponse)))
    }
}
