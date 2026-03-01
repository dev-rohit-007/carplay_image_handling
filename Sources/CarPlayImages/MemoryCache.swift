import UIKit

public final class MemoryCache: @unchecked Sendable {

    public struct Config {
        public var totalCostLimit: Int
        public var countLimit: Int
        public var expiration: StorageExpiration
        public var cleanInterval: TimeInterval

        public init(
            totalCostLimit: Int,
            countLimit: Int = .max,
            expiration: StorageExpiration = .seconds(300),
            cleanInterval: TimeInterval = 120
        ) {
            self.totalCostLimit = totalCostLimit
            self.countLimit = countLimit
            self.expiration = expiration
            self.cleanInterval = cleanInterval
        }
    }

    private let storage = NSCache<NSString, StorageObject>()
    private var keys = Set<String>()
    private let lock = NSLock()
    private var cleanTimer: Timer?

    public let config: Config

    public init(config: Config) {
        self.config = config
        storage.totalCostLimit = config.totalCostLimit
        storage.countLimit = config.countLimit
        scheduleCleanTimer()
    }

    deinit {
        cleanTimer?.invalidate()
    }

    // MARK: - Store

    public func store(_ image: UIImage, forKey key: String, expiration: StorageExpiration? = nil) {
        let expiration = expiration ?? config.expiration
        guard !expiration.isExpired else { return }

        let cost = imageCost(image)
        let object = StorageObject(image: image, expiration: expiration)

        lock.lock()
        storage.setObject(object, forKey: key as NSString, cost: cost)
        keys.insert(key)
        lock.unlock()
    }

    // MARK: - Retrieve

    public func image(forKey key: String, extendingExpiration: ExpirationExtending = .cacheTime) -> UIImage? {
        guard let object = storage.object(forKey: key as NSString) else { return nil }
        guard !object.isExpired else { return nil }
        object.extendExpiration(extendingExpiration)
        return object.image
    }

    // MARK: - Check

    public func isCached(forKey key: String) -> Bool {
        return image(forKey: key, extendingExpiration: .none) != nil
    }

    // MARK: - Remove

    public func remove(forKey key: String) {
        lock.lock()
        storage.removeObject(forKey: key as NSString)
        keys.remove(key)
        lock.unlock()
    }

    public func removeAll() {
        lock.lock()
        storage.removeAllObjects()
        keys.removeAll()
        lock.unlock()
    }

    public func removeExpired() {
        lock.lock()
        defer { lock.unlock() }

        for key in keys {
            let nsKey = key as NSString
            guard let object = storage.object(forKey: nsKey) else {
                keys.remove(key)
                continue
            }
            if object.isExpired {
                storage.removeObject(forKey: nsKey)
                keys.remove(key)
            }
        }
    }

    // MARK: - Private

    private func imageCost(_ image: UIImage) -> Int {
        guard let cgImage = image.cgImage else { return 0 }
        return cgImage.bytesPerRow * cgImage.height
    }

    private func scheduleCleanTimer() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.cleanTimer?.invalidate()
            self.cleanTimer = Timer.scheduledTimer(
                withTimeInterval: self.config.cleanInterval,
                repeats: true
            ) { [weak self] _ in
                self?.removeExpired()
            }
        }
    }
}

// MARK: - Storage Object

private final class StorageObject {
    var image: UIImage?
    let expiration: StorageExpiration
    private(set) var estimatedExpiration: Date

    init(image: UIImage, expiration: StorageExpiration) {
        self.image = image
        self.expiration = expiration
        self.estimatedExpiration = expiration.estimatedExpirationSinceNow
    }

    var isExpired: Bool {
        estimatedExpiration < Date()
    }

    func extendExpiration(_ extending: ExpirationExtending) {
        switch extending {
        case .none:
            break
        case .cacheTime:
            estimatedExpiration = expiration.estimatedExpirationSinceNow
        case .expirationTime(let newExpiration):
            estimatedExpiration = newExpiration.estimatedExpirationSinceNow
        }
    }
}
