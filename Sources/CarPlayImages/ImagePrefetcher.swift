import UIKit

public final class ImagePrefetcher: @unchecked Sendable {

    private let manager: CarPlayImageManager
    private let lock = NSLock()
    private var activeTasks: [URL: ImageDownloadTask] = [:]
    private var _isStopped = false

    public var maxConcurrentPrefetches: Int {
        get { propertyQueue.sync { _maxConcurrent } }
        set { propertyQueue.sync { _maxConcurrent = newValue } }
    }

    private var _maxConcurrent: Int = 4
    private let propertyQueue = DispatchQueue(label: "com.carplayimages.ImagePrefetcher.property")

    public init(manager: CarPlayImageManager = .shared) {
        self.manager = manager
    }

    public func prefetch(_ urls: [URL]) {
        lock.lock()
        _isStopped = false
        lock.unlock()

        let queue = DispatchQueue(
            label: "com.carplayimages.ImagePrefetcher.dispatch",
            attributes: .concurrent
        )
        let semaphore = DispatchSemaphore(value: maxConcurrentPrefetches)

        for url in urls {
            queue.async { [weak self] in
                guard let self else { return }

                self.lock.lock()
                if self._isStopped {
                    self.lock.unlock()
                    return
                }
                self.lock.unlock()

                semaphore.wait()
                defer { semaphore.signal() }

                if self.manager.cache.isCached(forKey: url.absoluteString) { return }

                let dispatchGroup = DispatchGroup()
                dispatchGroup.enter()

                let task = self.manager.retrieveImage(
                    with: url,
                    callbackQueue: .global(qos: .utility)
                ) { _ in
                    dispatchGroup.leave()
                }

                self.lock.lock()
                if let task {
                    self.activeTasks[url] = task
                }
                self.lock.unlock()

                dispatchGroup.wait()

                self.lock.lock()
                self.activeTasks.removeValue(forKey: url)
                self.lock.unlock()
            }
        }
    }

    public func stop() {
        lock.lock()
        _isStopped = true
        let tasks = activeTasks
        activeTasks.removeAll()
        lock.unlock()

        for (_, task) in tasks {
            task.cancel()
        }
    }
}
