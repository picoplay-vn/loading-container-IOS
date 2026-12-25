import AVFoundation
import SwiftUI
import UIKit

/// UIViewRepresentable hiển thị trực tiếp AVCaptureVideoPreviewLayer qua GPU (60fps zero-copy).
/// Hỗ trợ chạm để lấy nét và chụm/tách 2 ngón (pinch-to-zoom) mượt mà.
struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession
    let orientation: AVCaptureVideoOrientation
    let currentZoom: CGFloat
    let onTapFocus: (CGPoint) -> Void
    let onZoomChanged: (CGFloat) -> Void

    func makeUIView(context: Context) -> PreviewContainerView {
        let view = PreviewContainerView()
        view.backgroundColor = .black
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        view.currentZoom = currentZoom
        view.onTapFocus = onTapFocus
        view.onZoomChanged = onZoomChanged
        return view
    }

    func updateUIView(_ uiView: PreviewContainerView, context: Context) {
        uiView.currentZoom = currentZoom
        uiView.onTapFocus = onTapFocus
        uiView.onZoomChanged = onZoomChanged
        if let connection = uiView.previewLayer.connection,
           connection.isVideoOrientationSupported,
           connection.videoOrientation != orientation {
            connection.videoOrientation = orientation
        }
    }

    final class PreviewContainerView: UIView, UIGestureRecognizerDelegate {
        var currentZoom: CGFloat = 1.0
        var onTapFocus: ((CGPoint) -> Void)?
        var onZoomChanged: ((CGFloat) -> Void)?

        private var pinchStartZoom: CGFloat = 1.0
        private var tapGesture: UITapGestureRecognizer!
        private var pinchGesture: UIPinchGestureRecognizer!

        override class var layerClass: AnyClass {
            AVCaptureVideoPreviewLayer.self
        }

        var previewLayer: AVCaptureVideoPreviewLayer {
            layer as! AVCaptureVideoPreviewLayer
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            tapGesture = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            tapGesture.cancelsTouchesInView = false
            tapGesture.delegate = self
            addGestureRecognizer(tapGesture)

            pinchGesture = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
            pinchGesture.cancelsTouchesInView = false
            pinchGesture.delegate = self
            addGestureRecognizer(pinchGesture)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            // Pinch 2 ngón hoạt động trên toàn bộ khung ngắm
            if gestureRecognizer === pinchGesture {
                return true
            }
            // Tap lấy nét tránh hàng nút góc trên (54pt) và vùng thanh zoom cong phía dưới (82pt)
            let point = touch.location(in: self)
            if point.y < 54 { return false }
            if point.y > bounds.height - 82 { return false }
            return true
        }

        @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
            let point = gesture.location(in: self)
            let devicePoint = previewLayer.captureDevicePointConverted(fromLayerPoint: point)
            onTapFocus?(devicePoint)
        }

        @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            switch gesture.state {
            case .began:
                pinchStartZoom = currentZoom
            case .changed:
                let target = pinchStartZoom * gesture.scale
                onZoomChanged?(target)
            default:
                break
            }
        }
    }
}
