import Foundation

public final class DiskCache: @unchecked Sendable {

    public struct Config {
        public var sizeLimit: UInt
        public var expiration: StorageExpiration
        public var fileManager: FileManager

        public init(
            sizeLimit: UInt = 50 * 1024 * 1024,
            expiration: StorageExpiration = .days(7),
            fileManager: FileManager = .default
        ) {
            self.sizeLimit = sizeLimit
            self.expiration = expiration
            self.fileManager = fileManager
        }
    }

    public let directoryURL: URL
    public let config: Config
    private let ioQueue: DispatchQueue
    private var isReady: Bool

    public init(name: String, config: Config = Config()) {
        self.config = config

        let cachesURL = config.fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let directoryName = "com.carplayimages.cache.\(name)"
        self.directoryURL = cachesURL.appendingPathComponent(directoryName, isDirectory: true)
        self.ioQueue = DispatchQueue(label: "com.carplayimages.DiskCache.\(name)")

        var ready = true
        if !config.fileManager.fileExists(atPath: directoryURL.path) {
            do {
                try config.fileManager.createDirectory(
                    at: directoryURL,
                    withIntermediateDirectories: true,
                    attributes: nil
                )
            } catch {
                ready = false
            }
        }
        self.isReady = ready
    }

    // MARK: - Store

    public func store(_ data: Data, forKey key: String, expiration: StorageExpiration? = nil) throws {
        guard isReady else {
            throw CarPlayImageError.cacheError(reason: .diskStorageNotReady)
        }

        let expiration = expiration ?? config.expiration
        guard !expiration.isExpired else { return }

        let fileURL = cacheFileURL(forKey: key)
        do {
            try data.write(to: fileURL, options: .atomic)
        } catch {
            if isFolderMissing(error) {
                try recreateDirectory()
                try data.write(to: fileURL, options: .atomic)
            } else {
                throw CarPlayImageError.cacheError(
                    reason: .cannotCreateCacheFile(url: fileURL, underlyingError: error)
                )
            }
        }

        let now = Date()
        let attributes: [FileAttributeKey: Any] = [
            .creationDate: now,
            .modificationDate: expiration.estimatedExpirationSinceNow
        ]
        try? config.fileManager.setAttributes(attributes, ofItemAtPath: fileURL.path)
    }

    // MARK: - Retrieve

    public func data(forKey key: String, extendingExpiration: ExpirationExtending = .cacheTime) throws -> Data? {
        guard isReady else {
            throw CarPlayImageError.cacheError(reason: .diskStorageNotReady)
        }

        let fileURL = cacheFileURL(forKey: key)
        guard config.fileManager.fileExists(atPath: fileURL.path) else { return nil }

        let meta = try fileMeta(for: fileURL)
        if meta.isExpired { return nil }

        do {
            let data = try Data(contentsOf: fileURL)
            extendFileExpiration(meta: meta, extending: extendingExpiration)
            return data
        } catch {
            throw CarPlayImageError.cacheError(
                reason: .cannotLoadFromDisk(url: fileURL, underlyingError: error)
            )
        }
    }

    // MARK: - Check

    public func isCached(forKey key: String) -> Bool {
        let fileURL = cacheFileURL(forKey: key)
        guard config.fileManager.fileExists(atPath: fileURL.path) else { return false }
        guard let meta = try? fileMeta(for: fileURL) else { return false }
        return !meta.isExpired
    }

    // MARK: - Remove

    public func remove(forKey key: String) throws {
        let fileURL = cacheFileURL(forKey: key)
        guard config.fileManager.fileExists(atPath: fileURL.path) else { return }
        try config.fileManager.removeItem(at: fileURL)
    }

    public func removeAll() throws {
        try config.fileManager.removeItem(at: directoryURL)
        try recreateDirectory()
    }

    public func removeExpired() throws -> [URL] {
        let propertyKeys: [URLResourceKey] = [
            .isDirectoryKey,
            .contentModificationDateKey,
            .fileSizeKey,
            .creationDateKey
        ]

        guard let enumerator = config.fileManager.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: propertyKeys,
            options: .skipsHiddenFiles
        ) else {
            return []
        }

        guard let fileURLs = enumerator.allObjects as? [URL] else { return [] }

        let now = Date()
        var removedURLs: [URL] = []

        for fileURL in fileURLs {
            guard let meta = try? fileMeta(for: fileURL) else {
                try? config.fileManager.removeItem(at: fileURL)
                removedURLs.append(fileURL)
                continue
            }
            guard !meta.isDirectory else { continue }
            if meta.isExpired(referenceDate: now) {
                try? config.fileManager.removeItem(at: fileURL)
                removedURLs.append(fileURL)
            }
        }

        return removedURLs
    }

    public func removeSizeExceeded() throws -> [URL] {
        guard config.sizeLimit > 0 else { return [] }

        var totalSize = try self.totalSize()
        guard totalSize > config.sizeLimit else { return [] }

        let propertyKeys: [URLResourceKey] = [
            .isDirectoryKey,
            .creationDateKey,
            .fileSizeKey
        ]

        guard let enumerator = config.fileManager.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: propertyKeys,
            options: .skipsHiddenFiles
        ) else {
            return []
        }

        guard let fileURLs = enumerator.allObjects as? [URL] else { return [] }

        var metas: [FileMeta] = fileURLs.compactMap { url in
            try? fileMeta(for: url)
        }.filter { !$0.isDirectory }

        metas.sort { ($0.lastAccessDate ?? .distantPast) > ($1.lastAccessDate ?? .distantPast) }

        let target = config.sizeLimit / 2
        var removed: [URL] = []

        while totalSize > target, let oldest = metas.popLast() {
            let fileSize = UInt(max(oldest.fileSize, 0))
            totalSize = totalSize > fileSize ? totalSize - fileSize : 0
            try? config.fileManager.removeItem(at: oldest.url)
            removed.append(oldest.url)
        }

        return removed
    }

    public func totalSize() throws -> UInt {
        let propertyKeys: [URLResourceKey] = [.fileSizeKey]
        guard let enumerator = config.fileManager.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: propertyKeys,
            options: .skipsHiddenFiles
        ) else {
            return 0
        }

        guard let urls = enumerator.allObjects as? [URL] else { return 0 }

        return urls.reduce(0) { total, url in
            let size = (try? url.resourceValues(forKeys: Set(propertyKeys)))?.fileSize ?? 0
            return total + UInt(size)
        }
    }

    // MARK: - URL Generation

    public func cacheFileURL(forKey key: String) -> URL {
        let hashedKey = key.cpImage_sha256
        return directoryURL.appendingPathComponent(hashedKey, isDirectory: false)
    }

    // MARK: - Async Wrappers

    func storeAsync(
        _ data: Data,
        forKey key: String,
        expiration: StorageExpiration? = nil,
        completion: (@Sendable (Result<Void, CarPlayImageError>) -> Void)? = nil
    ) {
        ioQueue.async { [weak self] in
            guard let self else { return }
            do {
                try self.store(data, forKey: key, expiration: expiration)
                completion?(.success(()))
            } catch let error as CarPlayImageError {
                completion?(.failure(error))
            } catch {
                completion?(.failure(.cacheError(
                    reason: .cannotCreateCacheFile(
                        url: self.cacheFileURL(forKey: key),
                        underlyingError: error
                    )
                )))
            }
        }
    }

    func dataAsync(
        forKey key: String,
        extendingExpiration: ExpirationExtending = .cacheTime,
        completion: @escaping @Sendable (Result<Data?, CarPlayImageError>) -> Void
    ) {
        ioQueue.async { [weak self] in
            guard let self else {
                completion(.success(nil))
                return
            }
            do {
                let data = try self.data(forKey: key, extendingExpiration: extendingExpiration)
                completion(.success(data))
            } catch let error as CarPlayImageError {
                completion(.failure(error))
            } catch {
                completion(.failure(.cacheError(
                    reason: .cannotLoadFromDisk(
                        url: self.cacheFileURL(forKey: key),
                        underlyingError: error
                    )
                )))
            }
        }
    }

    func removeExpiredAsync(completion: (@Sendable () -> Void)? = nil) {
        ioQueue.async { [weak self] in
            _ = try? self?.removeExpired()
            _ = try? self?.removeSizeExceeded()
            completion?()
        }
    }

    func removeAllAsync(completion: (@Sendable () -> Void)? = nil) {
        ioQueue.async { [weak self] in
            try? self?.removeAll()
            completion?()
        }
    }

    // MARK: - Private Helpers

    private func recreateDirectory() throws {
        try config.fileManager.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: nil
        )
        isReady = true
    }

    private func isFolderMissing(_ error: Error) -> Bool {
        let nsError = error as NSError
        guard nsError.domain == NSCocoaErrorDomain, nsError.code == 4 else { return false }
        guard let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError else { return false }
        return underlying.domain == NSPOSIXErrorDomain && underlying.code == 2
    }

    private func fileMeta(for fileURL: URL) throws -> FileMeta {
        let keys: Set<URLResourceKey> = [
            .contentModificationDateKey,
            .creationDateKey,
            .isDirectoryKey,
            .fileSizeKey
        ]
        let values = try fileURL.resourceValues(forKeys: keys)
        return FileMeta(
            url: fileURL,
            lastAccessDate: values.creationDate,
            estimatedExpirationDate: values.contentModificationDate,
            isDirectory: values.isDirectory ?? false,
            fileSize: values.fileSize ?? 0
        )
    }

    private func extendFileExpiration(meta: FileMeta, extending: ExpirationExtending) {
        ioQueue.async { [weak self] in
            guard let self else { return }
            let attributes: [FileAttributeKey: Any]
            switch extending {
            case .none:
                return
            case .cacheTime:
                guard let lastAccess = meta.lastAccessDate,
                      let lastExpiration = meta.estimatedExpirationDate else { return }
                let duration = lastExpiration.timeIntervalSince(lastAccess)
                let newExpiration = StorageExpiration.seconds(duration)
                attributes = [
                    .creationDate: Date(),
                    .modificationDate: newExpiration.estimatedExpirationSinceNow
                ]
            case .expirationTime(let expiration):
                attributes = [
                    .creationDate: Date(),
                    .modificationDate: expiration.estimatedExpirationSinceNow
                ]
            }
            try? self.config.fileManager.setAttributes(attributes, ofItemAtPath: meta.url.path)
        }
    }
}

// MARK: - File Metadata

private struct FileMeta {
    let url: URL
    let lastAccessDate: Date?
    let estimatedExpirationDate: Date?
    let isDirectory: Bool
    let fileSize: Int

    var isExpired: Bool {
        isExpired(referenceDate: Date())
    }

    func isExpired(referenceDate: Date) -> Bool {
        guard let expiration = estimatedExpirationDate else { return true }
        return expiration < referenceDate
    }
}
