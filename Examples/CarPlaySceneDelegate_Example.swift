import UIKit
import CarPlay
import CarPlayImages

// MARK: - 1. CarPlay Scene Delegate (Entry Point)

final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {

    var interfaceController: CPInterfaceController?
    private let prefetcher = ImagePrefetcher()

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController
    ) {
        self.interfaceController = interfaceController

        let listTemplate = buildMusicListTemplate()
        interfaceController.setRootTemplate(listTemplate, animated: true, completion: nil)
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didDisconnectInterfaceController interfaceController: CPInterfaceController
    ) {
        self.interfaceController = nil
        prefetcher.stop()
    }

    // MARK: - Build Templates

    private func buildMusicListTemplate() -> CPListTemplate {
        let songs: [(title: String, imageURL: String)] = [
            ("Blinding Lights", "https://picsum.photos/id/10/90/90"),
            ("Starboy", "https://picsum.photos/id/20/90/90"),
            ("Save Your Tears", "https://picsum.photos/id/30/90/90"),
            ("After Hours", "https://picsum.photos/id/40/90/90"),
            ("Die For You", "https://picsum.photos/id/50/90/90"),
        ]

        // Prefetch all images ahead of time
        let urls = songs.compactMap { URL(string: $0.imageURL) }
        prefetcher.prefetch(urls)

        let items: [CPListItem] = songs.map { song in
            let item = CPListItem(text: song.title, detailText: "Now Playing")
            let url = URL(string: song.imageURL)

            // One-line image loading with placeholder
            item.cpImage_setImage(
                with: url,
                placeholder: UIImage(systemName: "music.note")
            )

            return item
        }

        let section = CPListSection(items: items)
        return CPListTemplate(title: "Music", sections: [section])
    }
}

// MARK: - 2. Using CarPlayImageManager Directly

final class RadioStationController {

    private var downloadTask: ImageDownloadTask?

    func loadStationArtwork(for imageView: UIImageView, url: URL) {

        // Cancel any in-flight request
        downloadTask?.cancel()

        // Retrieve image: checks memory -> disk -> network automatically
        downloadTask = CarPlayImageManager.shared.retrieveImage(with: url) { result in
            switch result {
            case .success(let value):
                imageView.image = value.image

                switch value.cacheType {
                case .memory:
                    print("Loaded from memory cache (instant)")
                case .disk:
                    print("Loaded from disk cache")
                case .none:
                    print("Downloaded from network and cached")
                }

            case .failure(let error):
                if error.isTaskCancelled {
                    // User scrolled away, ignore
                    return
                }
                print("Failed to load image: \(error.localizedDescription)")
                imageView.image = UIImage(systemName: "photo")
            }
        }
    }

    func loadWithForceRefresh(for imageView: UIImageView, url: URL) {
        // Skip cache, always download fresh
        CarPlayImageManager.shared.retrieveImage(
            with: url,
            forceRefresh: true
        ) { result in
            if case .success(let value) = result {
                imageView.image = value.image
            }
        }
    }

    func loadWithCustomCacheKey(for imageView: UIImageView, url: URL) {
        // Use a custom cache key instead of the URL string
        CarPlayImageManager.shared.retrieveImage(
            with: url,
            cacheKey: "station-artwork-rock-101"
        ) { result in
            if case .success(let value) = result {
                imageView.image = value.image
            }
        }
    }
}

// MARK: - 3. CPListItem Extension Usage in a List Builder

final class PodcastListBuilder {

    func buildPodcastList(podcasts: [(name: String, artworkURL: URL)]) -> [CPListItem] {
        return podcasts.map { podcast in
            let item = CPListItem(text: podcast.name, detailText: "Podcast")

            // Simple: just URL and placeholder
            item.cpImage_setImage(
                with: podcast.artworkURL,
                placeholder: UIImage(systemName: "mic.fill")
            )

            return item
        }
    }

    func buildPodcastListWithCompletion(
        podcasts: [(name: String, artworkURL: URL)]
    ) -> [CPListItem] {
        return podcasts.map { podcast in
            let item = CPListItem(text: podcast.name, detailText: "Podcast")

            // With completion to know when image loaded
            item.cpImage_setImage(
                with: podcast.artworkURL,
                placeholder: UIImage(systemName: "mic.fill")
            ) { result in
                switch result {
                case .success(let value):
                    print("\(podcast.name) artwork loaded from \(value.cacheType)")
                case .failure(let error):
                    print("\(podcast.name) artwork failed: \(error)")
                }
            }

            return item
        }
    }

    func buildWithForceRefresh(url: URL) -> CPListItem {
        let item = CPListItem(text: "Live Radio", detailText: "On Air Now")

        // Force refresh bypasses cache (useful for live/dynamic artwork)
        item.cpImage_setImage(
            with: url,
            placeholder: UIImage(systemName: "radio"),
            forceRefresh: true
        )

        return item
    }
}

// MARK: - 4. Cache Management

final class CacheManagementExample {

    let cache = CarPlayImageManager.shared.cache

    func checkCacheStatus(for url: URL) {
        let key = url.absoluteString

        switch cache.imageCachedType(forKey: key) {
        case .memory:
            print("Image is in memory cache")
        case .disk:
            print("Image is on disk only")
        case .none:
            print("Image is not cached")
        }
    }

    func removeSpecificImage(url: URL) {
        let key = url.absoluteString

        // Remove from both memory and disk
        cache.removeImage(forKey: key) {
            print("Image removed from cache")
        }

        // Remove only from memory (keep disk copy)
        cache.removeImage(forKey: key, fromDisk: false)
    }

    func clearAllCaches() {
        // Clear everything
        cache.clearAll {
            print("All caches cleared")
        }

        // Or clear individually
        cache.clearMemoryCache()
        cache.clearDiskCache {
            print("Disk cache cleared")
        }
    }

    func getDiskUsage() {
        cache.calculateDiskStorageSize { result in
            switch result {
            case .success(let bytes):
                let megabytes = Double(bytes) / (1024 * 1024)
                print("Disk cache size: \(String(format: "%.2f", megabytes)) MB")
            case .failure(let error):
                print("Error calculating size: \(error)")
            }
        }
    }
}

// MARK: - 5. Prefetching

final class PrefetchExample {

    private let prefetcher = ImagePrefetcher()

    func prefetchUpcomingImages() {
        let urls = [
            "https://example.com/album1.jpg",
            "https://example.com/album2.jpg",
            "https://example.com/album3.jpg",
            "https://example.com/album4.jpg",
        ].compactMap { URL(string: $0) }

        // Prefetch up to 4 images concurrently (default)
        prefetcher.prefetch(urls)
    }

    func prefetchWithCustomConcurrency() {
        let urls = (1...20).compactMap { URL(string: "https://picsum.photos/id/\($0)/90/90") }

        // Limit to 2 concurrent downloads (e.g. on slow networks)
        prefetcher.maxConcurrentPrefetches = 2
        prefetcher.prefetch(urls)
    }

    func stopPrefetching() {
        // Cancel all in-flight prefetch downloads
        prefetcher.stop()
    }
}

// MARK: - 6. Custom Configuration

final class CustomConfigExample {

    func setupCustomManager() -> CarPlayImageManager {
        // Custom downloader with longer timeout
        let downloader = ImageDownloader(name: "custom")
        downloader.downloadTimeout = 30

        // Custom cache with smaller limits for constrained environments
        let memoryCache = MemoryCache(config: .init(
            totalCostLimit: 10 * 1024 * 1024,    // 10 MB memory limit
            countLimit: 50,                        // max 50 images in memory
            expiration: .seconds(120),             // 2 minute memory expiry
            cleanInterval: 60                      // sweep every 60 seconds
        ))

        let diskCache = DiskCache(
            name: "custom",
            config: .init(
                sizeLimit: 25 * 1024 * 1024,      // 25 MB disk limit
                expiration: .days(3)               // 3 day disk expiry
            )
        )

        let cache = ImageCache(memoryCache: memoryCache, diskCache: diskCache)

        return CarPlayImageManager(downloader: downloader, cache: cache)
    }

    func useCustomManager() {
        let customManager = setupCustomManager()

        // Pass custom manager to CPListItem
        let item = CPListItem(text: "Custom", detailText: "Config")
        item.cpImage_setImage(
            with: URL(string: "https://picsum.photos/90/90"),
            manager: customManager
        )

        // Or use it directly
        customManager.retrieveImage(
            with: URL(string: "https://picsum.photos/90/90")!
        ) { result in
            // handle result
        }
    }
}

// MARK: - 7. Direct Downloader Usage (No Caching)

final class DirectDownloadExample {

    private var task: ImageDownloadTask?

    func downloadWithoutCaching(url: URL) {
        task = ImageDownloader.default.downloadImage(with: url) { result in
            switch result {
            case .success(let downloadResult):
                let image = downloadResult.image
                let data = downloadResult.data
                print("Downloaded \(data.count) bytes from \(downloadResult.url)")
                // Use image directly without caching
                _ = image

            case .failure(let error):
                print("Download failed: \(error)")
            }
        }
    }

    func cancelDownload() {
        task?.cancel()
    }
}

// MARK: - 8. Direct Cache Usage (Store Local Images)

final class DirectCacheExample {

    func storeLocalImage() {
        guard let image = UIImage(systemName: "car.fill") else { return }

        // Store in both memory and disk
        ImageCache.default.store(image, forKey: "my-car-icon")

        // Store in memory only (no disk write)
        ImageCache.default.store(image, forKey: "temp-icon", toDisk: false)

        // Store with custom disk expiration
        ImageCache.default.store(
            image,
            forKey: "short-lived-icon",
            diskExpiration: .seconds(3600) // expires in 1 hour
        )
    }

    func retrieveLocalImage() {
        // Synchronous memory-only check (safe to call on main thread)
        if let image = ImageCache.default.retrieveImageInMemory(forKey: "my-car-icon") {
            print("Got image from memory: \(image)")
        }

        // Async retrieval (memory + disk)
        ImageCache.default.retrieveImage(forKey: "my-car-icon") { result in
            switch result {
            case .success(let cacheResult):
                if let image = cacheResult.image {
                    print("Found in \(cacheResult.cacheType): \(image)")
                } else {
                    print("Not in cache")
                }
            case .failure(let error):
                print("Cache error: \(error)")
            }
        }
    }
}
