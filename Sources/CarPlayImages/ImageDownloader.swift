import UIKit

public final class ImageDownloader: @unchecked Sendable {

    public static let `default` = ImageDownloader(name: "default")

    public var downloadTimeout: TimeInterval {
        get { propertyQueue.sync { _downloadTimeout } }
        set { propertyQueue.sync { _downloadTimeout = newValue } }
    }

    public var trustedHosts: Set<String> {
        get { propertyQueue.sync { _trustedHosts } }
        set { propertyQueue.sync { _trustedHosts = newValue } }
    }

    private var _downloadTimeout: TimeInterval = 15.0
    private var _trustedHosts = Set<String>()
    private let propertyQueue = DispatchQueue(label: "com.carplayimages.ImageDownloader.property")

    private let session: URLSession
    private let sessionDelegate: DownloaderSessionDelegate
    private let name: String
    private let lock = NSLock()
    private var activeTasks: [URL: ActiveDownload] = [:]

    public init(name: String) {
        precondition(!name.isEmpty, "[CarPlayImages] Downloader name must not be empty.")
        self.name = name
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 6
        self.sessionDelegate = DownloaderSessionDelegate()
        self.session = URLSession(
            configuration: config,
            delegate: sessionDelegate,
            delegateQueue: nil
        )
    }

    deinit {
        session.invalidateAndCancel()
    }

    // MARK: - Download

    @discardableResult
    public func downloadImage(
        with url: URL,
        timeout: TimeInterval? = nil,
        callbackQueue: DispatchQueue = .main,
        completion: @escaping @Sendable (Result<ImageDownloadResult, CarPlayImageError>) -> Void
    ) -> ImageDownloadTask {
        let downloadTask = ImageDownloadTask()

        let request = URLRequest(
            url: url,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: timeout ?? downloadTimeout
        )

        lock.lock()
        if let active = activeTasks[url] {
            let token = active.addCallback(queue: callbackQueue, completion: completion)
            downloadTask.configure(sessionTask: active.dataTask, cancelToken: token, url: url, downloader: self)
            lock.unlock()
            return downloadTask
        }

        let dataTask = session.dataTask(with: request)
        let active = ActiveDownload(dataTask: dataTask)
        let token = active.addCallback(queue: callbackQueue, completion: completion)
        activeTasks[url] = active
        lock.unlock()

        downloadTask.configure(sessionTask: dataTask, cancelToken: token, url: url, downloader: self)

        sessionDelegate.register(url: url) { [weak self] result in
            self?.handleDownloadCompletion(url: url, result: result)
        }

        dataTask.resume()
        return downloadTask
    }

    // MARK: - Cancel

    public func cancelAll() {
        lock.lock()
        let tasks = activeTasks
        activeTasks.removeAll()
        lock.unlock()

        for (url, active) in tasks {
            active.dataTask.cancel()
            let callbacks = active.removeAllCallbacks()
            let error = CarPlayImageError.networkError(reason: .taskCancelled)
            for cb in callbacks {
                cb.queue.async { cb.completion(.failure(error)) }
            }
            sessionDelegate.unregister(url: url)
        }
    }

    public func cancel(url: URL) {
        lock.lock()
        guard let active = activeTasks.removeValue(forKey: url) else {
            lock.unlock()
            return
        }
        lock.unlock()

        active.dataTask.cancel()
        let callbacks = active.removeAllCallbacks()
        let error = CarPlayImageError.networkError(reason: .taskCancelled)
        for cb in callbacks {
            cb.queue.async { cb.completion(.failure(error)) }
        }
        sessionDelegate.unregister(url: url)
    }

    func cancelToken(_ token: UUID, for url: URL) {
        lock.lock()
        guard let active = activeTasks[url] else {
            lock.unlock()
            return
        }

        let removed = active.removeCallback(token: token)
        if active.callbackCount == 0 {
            activeTasks.removeValue(forKey: url)
            lock.unlock()
            active.dataTask.cancel()
            sessionDelegate.unregister(url: url)
        } else {
            lock.unlock()
        }

        if let removed {
            let error = CarPlayImageError.networkError(reason: .taskCancelled)
            removed.queue.async { removed.completion(.failure(error)) }
        }
    }

    // MARK: - Private

    private func handleDownloadCompletion(url: URL, result: Result<(Data, URLResponse), any Error>) {
        lock.lock()
        guard let active = activeTasks.removeValue(forKey: url) else {
            lock.unlock()
            return
        }
        lock.unlock()

        sessionDelegate.unregister(url: url)
        let callbacks = active.removeAllCallbacks()

        switch result {
        case .success(let (data, response)):
            let downloadResult = validateAndDecode(data: data, response: response, url: url)
            for cb in callbacks {
                cb.queue.async { cb.completion(downloadResult) }
            }

        case .failure(let error):
            let mapped: CarPlayImageError
            if (error as NSError).code == NSURLErrorCancelled {
                mapped = .networkError(reason: .taskCancelled)
            } else {
                mapped = .networkError(reason: .urlSessionError(underlyingError: error))
            }
            for cb in callbacks {
                cb.queue.async { cb.completion(.failure(mapped)) }
            }
        }
    }

    private func validateAndDecode(
        data: Data,
        response: URLResponse,
        url: URL
    ) -> Result<ImageDownloadResult, CarPlayImageError> {
        if let httpResponse = response as? HTTPURLResponse {
            guard (200..<400).contains(httpResponse.statusCode) else {
                return .failure(.networkError(
                    reason: .invalidHTTPStatusCode(code: httpResponse.statusCode)
                ))
            }
        }

        guard !data.isEmpty else {
            return .failure(.networkError(reason: .dataIsEmpty(url: url)))
        }

        guard let image = UIImage(data: data) else {
            return .failure(.networkError(reason: .cannotDecodeImage(data: data)))
        }

        return .success(ImageDownloadResult(image: image, url: url, data: data))
    }
}

// MARK: - Download Result

public struct ImageDownloadResult: Sendable {
    public let image: UIImage
    public let url: URL
    public let data: Data
}

// MARK: - Download Task

public final class ImageDownloadTask: @unchecked Sendable {

    private let lock = NSLock()
    private var sessionTask: URLSessionDataTask?
    private var cancelToken: UUID?
    private var url: URL?
    private weak var downloader: ImageDownloader?

    init() {}

    func configure(
        sessionTask: URLSessionDataTask,
        cancelToken: UUID,
        url: URL,
        downloader: ImageDownloader
    ) {
        lock.lock()
        self.sessionTask = sessionTask
        self.cancelToken = cancelToken
        self.url = url
        self.downloader = downloader
        lock.unlock()
    }

    public func cancel() {
        lock.lock()
        guard let token = cancelToken, let url = url, let downloader = downloader else {
            lock.unlock()
            return
        }
        cancelToken = nil
        lock.unlock()

        downloader.cancelToken(token, for: url)
    }
}

// MARK: - Active Download (coalesces duplicate URL requests)

private final class ActiveDownload {
    let dataTask: URLSessionDataTask
    private var callbacks: [UUID: DownloadCallback] = [:]
    private let lock = NSLock()

    var callbackCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return callbacks.count
    }

    init(dataTask: URLSessionDataTask) {
        self.dataTask = dataTask
    }

    @discardableResult
    func addCallback(
        queue: DispatchQueue,
        completion: @escaping @Sendable (Result<ImageDownloadResult, CarPlayImageError>) -> Void
    ) -> UUID {
        let token = UUID()
        let cb = DownloadCallback(queue: queue, completion: completion)
        lock.lock()
        callbacks[token] = cb
        lock.unlock()
        return token
    }

    func removeCallback(token: UUID) -> DownloadCallback? {
        lock.lock()
        let cb = callbacks.removeValue(forKey: token)
        lock.unlock()
        return cb
    }

    func removeAllCallbacks() -> [DownloadCallback] {
        lock.lock()
        let all = Array(callbacks.values)
        callbacks.removeAll()
        lock.unlock()
        return all
    }
}

struct DownloadCallback {
    let queue: DispatchQueue
    let completion: @Sendable (Result<ImageDownloadResult, CarPlayImageError>) -> Void
}

// MARK: - Session Delegate

private final class DownloaderSessionDelegate: NSObject, URLSessionDataDelegate {

    private var completionHandlers: [URL: @Sendable (Result<(Data, URLResponse), any Error>) -> Void] = [:]
    private var receivedData: [URL: Data] = [:]
    private let lock = NSLock()

    func register(
        url: URL,
        completion: @escaping @Sendable (Result<(Data, URLResponse), any Error>) -> Void
    ) {
        lock.lock()
        completionHandlers[url] = completion
        receivedData[url] = Data()
        lock.unlock()
    }

    func unregister(url: URL) {
        lock.lock()
        completionHandlers.removeValue(forKey: url)
        receivedData.removeValue(forKey: url)
        lock.unlock()
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive data: Data
    ) {
        guard let url = dataTask.originalRequest?.url else { return }
        lock.lock()
        receivedData[url]?.append(data)
        lock.unlock()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: (any Error)?
    ) {
        guard let url = task.originalRequest?.url else { return }

        lock.lock()
        let handler = completionHandlers[url]
        let data = receivedData[url]
        lock.unlock()

        guard let handler else { return }

        if let error {
            handler(.failure(error))
        } else if let data, let response = task.response {
            handler(.success((data, response)))
        } else {
            let error = CarPlayImageError.networkError(
                reason: .invalidResponse(response: task.response)
            )
            handler(.failure(error))
        }
    }
}
