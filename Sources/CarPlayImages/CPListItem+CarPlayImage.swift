#if canImport(CarPlay) && !targetEnvironment(macCatalyst)
import CarPlay
import UIKit
import ObjectiveC

@available(iOS 14.0, *)
extension CPListItem {

    private enum AssociatedKeys {
        nonisolated(unsafe) static var downloadTask: UInt8 = 0
        nonisolated(unsafe) static var imageURLKey: UInt8 = 0
    }

    private var cpImage_downloadTask: ImageDownloadTask? {
        get { objc_getAssociatedObject(self, &AssociatedKeys.downloadTask) as? ImageDownloadTask }
        set { objc_setAssociatedObject(self, &AssociatedKeys.downloadTask, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }

    private var cpImage_currentURL: URL? {
        get { objc_getAssociatedObject(self, &AssociatedKeys.imageURLKey) as? URL }
        set { objc_setAssociatedObject(self, &AssociatedKeys.imageURLKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }

    @MainActor
    @discardableResult
    public func cpImage_setImage(
        with url: URL?,
        placeholder: UIImage? = nil,
        forceRefresh: Bool = false,
        manager: CarPlayImageManager = .shared,
        completion: (@MainActor @Sendable (Result<RetrieveImageResult, CarPlayImageError>) -> Void)? = nil
    ) -> ImageDownloadTask? {
        cpImage_cancelImageLoad()

        guard let url else {
            setImage(placeholder)
            cpImage_currentURL = nil
            return nil
        }

        cpImage_currentURL = url

        if let placeholder {
            setImage(placeholder)
        }

        let task = manager.retrieveImage(with: url, forceRefresh: forceRefresh) {
            [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                guard self.cpImage_currentURL == url else { return }

                switch result {
                case .success(let value):
                    self.setImage(value.image)
                    completion?(.success(value))
                case .failure(let error):
                    if !error.isTaskCancelled {
                        completion?(.failure(error))
                    }
                }
            }
        }

        cpImage_downloadTask = task
        return task
    }

    @MainActor
    public func cpImage_cancelImageLoad() {
        cpImage_downloadTask?.cancel()
        cpImage_downloadTask = nil
    }
}
#endif
