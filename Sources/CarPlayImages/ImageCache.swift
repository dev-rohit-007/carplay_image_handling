import UIKit

public final class ImageCache: @unchecked Sendable {

    public static let `default` = ImageCache(name: "default")

    public let memoryCache: MemoryCache
    public let diskCache: DiskCache
    private let ioQueue: DispatchQueue

    public init(name: String) {
        precondition(!name.isEmpty, "[CarPlayImages] Cache name must not be empty.")

        let totalMemory = ProcessInfo.processInfo.physicalMemory
        let memoryLimit = min(totalMemory / 8, UInt64(30 * 1024 * 1024))

        self.memoryCache = MemoryCache(config: .init(
            totalCostLimit: Int(memoryLimit),
            expiration: .seconds(300),
            cleanInterval: 120
        ))

        self.diskCache = DiskCache(
            name: name,
            config: .init(
                sizeLimit: 50 * 1024 * 1024,
                expiration: .days(7)
            )
        )

        let ioQueueName = "com.carplayimages.ImageCache.io.\(UUID().uuidString)"
        self.ioQueue = DispatchQueue(label: ioQueueName)

        setupNotifications()
    }

    public init(memoryCache: MemoryCache, diskCache: DiskCache) {
        self.memoryCache = memoryCache
        self.diskCache = diskCache
        let ioQueueName = "com.carplayimages.ImageCache.io.\(UUID().uuidString)"
        self.ioQueue = DispatchQueue(label: ioQueueName)
        setupNotifications()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Store

    public func store(
        _ image: UIImage,
        data: Data? = nil,
        forKey key: String,
        toDisk: Bool = true,
        diskExpiration: StorageExpiration? = nil,
        completion: (@Sendable () -> Void)? = nil
    ) {
        memoryCache.store(image, forKey: key)

        guard toDisk else {
            completion?()
            return
        }

        ioQueue.async { [weak self] in
            guard let self else { return }

            let imageData: Data?
            if let data {
                imageData = data
            } else {
                imageData = image.pngData() ?? image.jpegData(compressionQuality: 0.9)
            }

            guard let diskData = imageData else {
                completion?()
                return
            }

            try? self.diskCache.store(diskData, forKey: key, expiration: diskExpiration)
            completion?()
        }
    }

    // MARK: - Retrieve

    public func retrieveImage(
        forKey key: String,
        callbackQueue: DispatchQueue = .main,
        completion: @escaping @Sendable (Result<ImageCacheResult, CarPlayImageError>) -> Void
    ) {
        if let image = memoryCache.image(forKey: key) {
            callbackQueue.async { completion(.success(.memory(image))) }
            return
        }

        ioQueue.async { [weak self] in
            guard let self else {
                callbackQueue.async { completion(.success(.none)) }
                return
            }

            do {
                guard let data = try self.diskCache.data(forKey: key) else {
                    callbackQueue.async { completion(.success(.none)) }
                    return
                }

                guard let image = UIImage(data: data) else {
                    callbackQueue.async { completion(.success(.none)) }
                    return
                }

                self.memoryCache.store(image, forKey: key)
                callbackQueue.async { completion(.success(.disk(image))) }
            } catch let error as CarPlayImageError {
                callbackQueue.async { completion(.failure(error)) }
            } catch {
                callbackQueue.async {
                    completion(.failure(.cacheError(reason: .imageNotFound(key: key))))
                }
            }
        }
    }

    public func retrieveImageInMemory(forKey key: String) -> UIImage? {
        return memoryCache.image(forKey: key)
    }

    // MARK: - Check

    public func imageCachedType(forKey key: String) -> CacheType {
        if memoryCache.isCached(forKey: key) { return .memory }
        if diskCache.isCached(forKey: key) { return .disk }
        return .none
    }

    public func isCached(forKey key: String) -> Bool {
        return imageCachedType(forKey: key).cached
    }

    // MARK: - Remove

    public func removeImage(
        forKey key: String,
        fromMemory: Bool = true,
        fromDisk: Bool = true,
        completion: (@Sendable () -> Void)? = nil
    ) {
        if fromMemory {
            memoryCache.remove(forKey: key)
        }

        guard fromDisk else {
            completion?()
            return
        }

        ioQueue.async { [weak self] in
            try? self?.diskCache.remove(forKey: key)
            completion?()
        }
    }

    // MARK: - Clear

    public func clearMemoryCache() {
        memoryCache.removeAll()
    }

    public func clearDiskCache(completion: (@Sendable () -> Void)? = nil) {
        diskCache.removeAllAsync {
            if let completion {
                DispatchQueue.main.async { completion() }
            }
        }
    }

    public func clearAll(completion: (@Sendable () -> Void)? = nil) {
        clearMemoryCache()
        clearDiskCache(completion: completion)
    }

    public func cleanExpiredCache(completion: (@Sendable () -> Void)? = nil) {
        memoryCache.removeExpired()
        diskCache.removeExpiredAsync {
            if let completion {
                DispatchQueue.main.async { completion() }
            }
        }
    }

    public func calculateDiskStorageSize(
        completion: @escaping @Sendable (Result<UInt, CarPlayImageError>) -> Void
    ) {
        ioQueue.async { [weak self] in
            guard let self else {
                DispatchQueue.main.async { completion(.success(0)) }
                return
            }
            do {
                let size = try self.diskCache.totalSize()
                DispatchQueue.main.async { completion(.success(size)) }
            } catch {
                DispatchQueue.main.async {
                    completion(.failure(.cacheError(reason: .diskStorageNotReady)))
                }
            }
        }
    }

    // MARK: - Notifications

    private func setupNotifications() {
        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(handleMemoryWarning),
            name: UIApplication.didReceiveMemoryWarningNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(handleAppTermination),
            name: UIApplication.willTerminateNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(handleAppBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
    }

    @objc private func handleMemoryWarning() {
        clearMemoryCache()
    }

    @objc private func handleAppTermination() {
        cleanExpiredCache()
    }

    @objc private func handleAppBackground() {
        cleanExpiredCacheInBackground()
    }

    private func cleanExpiredCacheInBackground() {
        guard let application = UIApplication.value(
            forKeyPath: #keyPath(UIApplication.shared)
        ) as? UIApplication else {
            cleanExpiredCache()
            return
        }

        let taskHolder = BackgroundTaskHolder()

        let endTask: @Sendable () -> Void = { [weak application] in
            guard let taskID = taskHolder.take() else { return }
            application?.endBackgroundTask(taskID)
        }

        let taskID = application.beginBackgroundTask(
            withName: "CarPlayImages:cleanExpiredDiskCache",
            expirationHandler: endTask
        )
        taskHolder.set(taskID)

        cleanExpiredCache {
            endTask()
        }
    }
}

// MARK: - Background Task Holder

private final class BackgroundTaskHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var taskID: UIBackgroundTaskIdentifier = .invalid

    func set(_ id: UIBackgroundTaskIdentifier) {
        lock.lock()
        taskID = id
        lock.unlock()
    }

    func take() -> UIBackgroundTaskIdentifier? {
        lock.lock()
        defer { lock.unlock() }
        guard taskID != .invalid else { return nil }
        let id = taskID
        taskID = .invalid
        return id
    }
}

// MARK: - Cache Result

public enum ImageCacheResult: Sendable {
    case memory(UIImage)
    case disk(UIImage)
    case none

    public var image: UIImage? {
        switch self {
        case .memory(let image), .disk(let image):
            return image
        case .none:
            return nil
        }
    }

    public var cacheType: CacheType {
        switch self {
        case .memory: return .memory
        case .disk: return .disk
        case .none: return .none
        }
    }
}
