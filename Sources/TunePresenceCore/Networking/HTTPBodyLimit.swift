import Foundation

public enum HTTPBodyLimitError: Error, Equatable {
    /// The response declared or delivered more bytes than the caller allows.
    case tooLarge
    /// The response was not HTTP.
    case notHTTP
}

/// Fetches HTTP bodies with a hard upper bound, so a misbehaving server or proxy can never make the
/// app buffer an unbounded response.
public enum HTTPBodyLimit {
    /// Upper bound for iTunes Search API responses.
    public static let catalogJSONBytes = 512 * 1024
    /// Upper bound for upload-host responses (a URL or a small JSON document).
    public static let uploadResponseBytes = 8 * 1024

    /// Returns the complete body of `request` and its HTTP response when the body is at most
    /// `maxBytes` long. Throws `HTTPBodyLimitError.tooLarge` as soon as the declared
    /// `Content-Length` or the streamed body exceeds the limit.
    public static func data(
        for request: URLRequest,
        session: URLSession,
        maxBytes: Int
    ) async throws -> (Data, HTTPURLResponse) {
        try await data(for: request, configuration: session.configuration, maxBytes: maxBytes)
    }

    /// A private delegate enforces the transfer limit and optional per-request redirect policy.
    /// URLSession copies the configuration, including any injected URLProtocol stubs.
    static func data(
        for request: URLRequest,
        configuration: URLSessionConfiguration,
        maxBytes: Int,
        allowRedirect: (@Sendable (URL?) -> Bool)? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        guard maxBytes >= 0 else { throw HTTPBodyLimitError.tooLarge }
        let collector = BoundedCollector(maxBytes: maxBytes, allowRedirect: allowRedirect)
        let boundedSession = URLSession(configuration: configuration, delegate: collector, delegateQueue: nil)
        defer { boundedSession.finishTasksAndInvalidate() }
        return try await withTaskCancellationHandler {
            try await collector.run(request: request, session: boundedSession)
        } onCancel: {
            collector.cancel()
        }
    }
}

/// Collects one response body while enforcing `maxBytes` during download.
private final class BoundedCollector: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let maxBytes: Int
    private let lock = NSLock()
    private var data = Data()
    private var response: HTTPURLResponse?
    private var task: URLSessionDataTask?
    private var continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>?
    private var finished = false
    private var cancelled = false

    private let allowRedirect: (@Sendable (URL?) -> Bool)?

    init(maxBytes: Int, allowRedirect: (@Sendable (URL?) -> Bool)?) {
        self.maxBytes = maxBytes
        self.allowRedirect = allowRedirect
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(allowRedirect?(request.url) == false ? nil : request)
    }

    func run(request: URLRequest, session: URLSession) async throws -> (Data, HTTPURLResponse) {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>) in
            let task = session.dataTask(with: request)
            lock.lock()
            self.continuation = continuation
            self.task = task
            let shouldCancel = cancelled
            lock.unlock()
            if shouldCancel {
                task.cancel()
                finish(.failure(CancellationError()))
            } else {
                task.resume()
            }
        }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let task = self.task
        lock.unlock()
        task?.cancel()
    }

    // MARK: URLSessionDataDelegate (delivered on the session's serial delegate queue)

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            finish(.failure(HTTPBodyLimitError.notHTTP))
            completionHandler(.cancel)
            return
        }
        lock.lock()
        self.response = http
        lock.unlock()
        if http.expectedContentLength > Int64(maxBytes) {
            finish(.failure(HTTPBodyLimitError.tooLarge))
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        let exceeds = data.count > maxBytes - self.data.count
        if !exceeds { self.data.append(data) }
        lock.unlock()
        if exceeds {
            finish(.failure(HTTPBodyLimitError.tooLarge))
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled {
                finish(.failure(CancellationError()))
            } else {
                finish(.failure(error))
            }
            return
        }
        lock.lock()
        let response = self.response
        let data = self.data
        lock.unlock()
        if let response {
            finish(.success((data, response)))
        } else {
            finish(.failure(HTTPBodyLimitError.notHTTP))
        }
    }

    private func finish(_ result: Result<(Data, HTTPURLResponse), Error>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let continuation = self.continuation
        self.continuation = nil
        task = nil
        lock.unlock()
        continuation?.resume(with: result)
    }
}
