import UIKit

public final class CarPlayImageManager: @unchecked Sendable {

    public static let shared = CarPlayImageManager()

    public var cache: ImageCache {
        get { propertyQueue.sync { _cache } }
        set { propertyQueue.sync { _cache = newValue } }
    }

    public var downloader: ImageDownloader {
        get { propertyQueue.sync { _downloader } }
        set { propertyQueue.sync { _downloader = newValue } }
    }

    private var _cache: ImageCache
    private var _downloader: ImageDownloader
    private let propertyQueue = DispatchQueue(label: "com.carplayimages.CarPlayImageManager.property")

    public init(downloader: ImageDownloader = .default, cache: ImageCache = .default) {
        _downloader = downloader
        _cache = cache
    }

    // MARK: - Retrieve Image

    @discardableResult
    public func retrieveImage(
        with url: URL,
        forceRefresh: Bool = false,
        cacheKey: String? = nil,
        callbackQueue: DispatchQueue = .main,
        completion: @escaping @Sendable (Result<RetrieveImageResult, CarPlayImageError>) -> Void
    ) -> ImageDownloadTask? {
        let key = cacheKey ?? url.absoluteString
        let currentCache = cache
        let currentDownloader = downloader

        if !forceRefresh {
            if let memoryImage = currentCache.retrieveImageInMemory(forKey: key) {
                callbackQueue.async {
                    completion(.success(RetrieveImageResult(
                        image: memoryImage,
                        cacheType: .memory,
                        url: url
                    )))
                }
                return nil
            }

            currentCache.retrieveImage(forKey: key, callbackQueue: callbackQueue) {
                [weak self] result in
                switch result {
                case .success(let cacheResult):
                    if let image = cacheResult.image {
                        completion(.success(RetrieveImageResult(
                            image: image,
                            cacheType: cacheResult.cacheType,
                            url: url
                        )))
                    } else if let self {
                        self.downloadAndCache(
                            url: url,
                            key: key,
                            cache: currentCache,
                            downloader: currentDownloader,
                            callbackQueue: callbackQueue,
                            completion: completion
                        )
                    } else {
                        Self.downloadAndCacheStatic(
                            url: url,
                            key: key,
                            cache: currentCache,
                            downloader: currentDownloader,
                            callbackQueue: callbackQueue,
                            completion: completion
                        )
                    }
                case .failure:
                    if let self {
                        self.downloadAndCache(
                            url: url,
                            key: key,
                            cache: currentCache,
                            downloader: currentDownloader,
                            callbackQueue: callbackQueue,
                            completion: completion
                        )
                    } else {
                        Self.downloadAndCacheStatic(
                            url: url,
                            key: key,
                            cache: currentCache,
                            downloader: currentDownloader,
                            callbackQueue: callbackQueue,
                            completion: completion
                        )
                    }
                }
            }
            return nil
        }

        return downloadAndCache(
            url: url,
            key: key,
            cache: currentCache,
            downloader: currentDownloader,
            callbackQueue: callbackQueue,
            completion: completion
        )
    }

    // MARK: - Private

    @discardableResult
    private func downloadAndCache(
        url: URL,
        key: String,
        cache: ImageCache,
        downloader: ImageDownloader,
        callbackQueue: DispatchQueue,
        completion: @escaping @Sendable (Result<RetrieveImageResult, CarPlayImageError>) -> Void
    ) -> ImageDownloadTask? {
        return Self.downloadAndCacheStatic(
            url: url,
            key: key,
            cache: cache,
            downloader: downloader,
            callbackQueue: callbackQueue,
            completion: completion
        )
    }

    @discardableResult
    private static func downloadAndCacheStatic(
        url: URL,
        key: String,
        cache: ImageCache,
        downloader: ImageDownloader,
        callbackQueue: DispatchQueue,
        completion: @escaping @Sendable (Result<RetrieveImageResult, CarPlayImageError>) -> Void
    ) -> ImageDownloadTask? {
        return downloader.downloadImage(with: url, callbackQueue: callbackQueue) { result in
            switch result {
            case .success(let downloadResult):
                cache.store(
                    downloadResult.image,
                    data: downloadResult.data,
                    forKey: key
                )
                completion(.success(RetrieveImageResult(
                    image: downloadResult.image,
                    cacheType: .none,
                    url: url
                )))
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }
}

// MARK: - Result Type

public struct RetrieveImageResult: Sendable {
    public let image: UIImage
    public let cacheType: CacheType
    public let url: URL

    public init(image: UIImage, cacheType: CacheType, url: URL) {
        self.image = image
        self.cacheType = cacheType
        self.url = url
    }
}
