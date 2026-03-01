import Foundation

public enum CarPlayImageError: LocalizedError, Sendable {

    public enum CacheReason: Sendable {
        case cannotCreateDirectory(path: String, underlyingError: any Error)
        case cannotCreateCacheFile(url: URL, underlyingError: any Error)
        case cannotLoadFromDisk(url: URL, underlyingError: any Error)
        case cannotSerializeImage
        case diskStorageNotReady
        case imageNotFound(key: String)
    }

    public enum NetworkReason: Sendable {
        case invalidURL(url: URL)
        case invalidResponse(response: URLResponse?)
        case invalidHTTPStatusCode(code: Int)
        case dataIsEmpty(url: URL)
        case cannotDecodeImage(data: Data)
        case taskCancelled
        case urlSessionError(underlyingError: any Error)
    }

    case cacheError(reason: CacheReason)
    case networkError(reason: NetworkReason)

    public var errorDescription: String? {
        switch self {
        case .cacheError(let reason):
            return reason.errorDescription
        case .networkError(let reason):
            return reason.errorDescription
        }
    }

    public var isTaskCancelled: Bool {
        guard case .networkError(let reason) = self else { return false }
        if case .taskCancelled = reason { return true }
        if case .urlSessionError(let error) = reason {
            return (error as NSError).code == NSURLErrorCancelled
        }
        return false
    }
}

extension CarPlayImageError.CacheReason {
    var errorDescription: String? {
        switch self {
        case .cannotCreateDirectory(let path, let error):
            return "Cannot create cache directory at \(path): \(error.localizedDescription)"
        case .cannotCreateCacheFile(let url, let error):
            return "Cannot write cache file at \(url): \(error.localizedDescription)"
        case .cannotLoadFromDisk(let url, let error):
            return "Cannot load data from disk at \(url): \(error.localizedDescription)"
        case .cannotSerializeImage:
            return "Cannot serialize image to data for disk caching."
        case .diskStorageNotReady:
            return "Disk storage is not ready."
        case .imageNotFound(let key):
            return "Image not found in cache for key: \(key)"
        }
    }
}

extension CarPlayImageError.NetworkReason {
    var errorDescription: String? {
        switch self {
        case .invalidURL(let url):
            return "Invalid URL: \(url)"
        case .invalidResponse(let response):
            return "Invalid response received: \(String(describing: response))"
        case .invalidHTTPStatusCode(let code):
            return "HTTP status code \(code) is not valid."
        case .dataIsEmpty(let url):
            return "Downloaded data is empty for URL: \(url)"
        case .cannotDecodeImage(let data):
            return "Cannot decode image from data of \(data.count) bytes."
        case .taskCancelled:
            return "The download task was cancelled."
        case .urlSessionError(let error):
            return "URLSession error: \(error.localizedDescription)"
        }
    }
}
