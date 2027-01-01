import SwiftUI
import UIKit

/// Trình xem ảnh hỗ trợ zoom bằng 2 ngón tay (1x – 5x), kéo di chuyển bằng 1 ngón khi đang phóng to
/// và chạm đúp để phóng to / thu nhỏ mượt mà giống ứng dụng Ảnh mặc định của iOS.
struct ZoomableImageView: UIViewRepresentable {
    let image: UIImage
    var minZoom: CGFloat = 1.0
    var maxZoom: CGFloat = 5.0

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = ZoomScrollView()
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = minZoom
        scrollView.maximumZoomScale = maxZoom
        scrollView.bouncesZoom = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.backgroundColor = .clear
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.onLayout = { [weak coordinator = context.coordinator] in
            coordinator?.layoutImageIfNeeded()
        }

        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.backgroundColor = .clear
        imageView.isUserInteractionEnabled = true
        imageView.translatesAutoresizingMaskIntoConstraints = true
        scrollView.addSubview(imageView)

        context.coordinator.scrollView = scrollView
        context.coordinator.imageView = imageView
        context.coordinator.currentImage = image

        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDoubleTap(_:))
        )
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        let coordinator = context.coordinator
        if coordinator.currentImage !== image {
            coordinator.currentImage = image
            coordinator.imageView?.image = image
            scrollView.setZoomScale(minZoom, animated: false)
        }
        coordinator.layoutImageIfNeeded()
    }

    private final class ZoomScrollView: UIScrollView {
        var onLayout: (() -> Void)?

        override func layoutSubviews() {
            super.layoutSubviews()
            onLayout?()
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        private let parent: ZoomableImageView
        weak var scrollView: UIScrollView?
        weak var imageView: UIImageView?
        weak var currentImage: UIImage?
        private var lastBoundsSize: CGSize = .zero

        init(_ parent: ZoomableImageView) {
            self.parent = parent
        }

        func layoutImageIfNeeded() {
            guard let scrollView, let imageView else { return }
            let boundsSize = scrollView.bounds.size
            guard boundsSize.width > 1, boundsSize.height > 1 else { return }

            if lastBoundsSize != boundsSize {
                lastBoundsSize = boundsSize
                scrollView.setZoomScale(parent.minZoom, animated: false)
                imageView.frame = CGRect(origin: .zero, size: boundsSize)
                scrollView.contentSize = boundsSize
                centerImage()
            } else if scrollView.zoomScale <= parent.minZoom + 0.001 {
                imageView.frame = CGRect(origin: .zero, size: boundsSize)
                scrollView.contentSize = boundsSize
                centerImage()
            }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            centerImage()
        }

        private func centerImage() {
            guard let scrollView, let imageView else { return }
            let boundsSize = scrollView.bounds.size
            var frameToCenter = imageView.frame

            if frameToCenter.size.width < boundsSize.width {
                frameToCenter.origin.x = (boundsSize.width - frameToCenter.size.width) * 0.5
            } else {
                frameToCenter.origin.x = 0
            }

            if frameToCenter.size.height < boundsSize.height {
                frameToCenter.origin.y = (boundsSize.height - frameToCenter.size.height) * 0.5
            } else {
                frameToCenter.origin.y = 0
            }

            imageView.frame = frameToCenter
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView, let imageView else { return }
            if scrollView.zoomScale > parent.minZoom + 0.05 {
                scrollView.setZoomScale(parent.minZoom, animated: true)
            } else {
                let targetScale: CGFloat = min(2.6, parent.maxZoom)
                let tapPoint = gesture.location(in: imageView)
                let width = scrollView.bounds.width / targetScale
                let height = scrollView.bounds.height / targetScale
                let zoomRect = CGRect(
                    x: tapPoint.x - width / 2,
                    y: tapPoint.y - height / 2,
                    width: width,
                    height: height
                )
                scrollView.zoom(to: zoomRect, animated: true)
            }
        }
    }
}
