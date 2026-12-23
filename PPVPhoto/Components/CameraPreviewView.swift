import AVFoundation
import SwiftUI
import UIKit

/// UIViewRepresentable hiển thị trực tiếp AVCaptureVideoPreviewLayer qua GPU (60fps zero-copy)
/// Hỗ trợ chạm để lấy nét và tự cập nhật hướng xoay video.
struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession
    let orientation: AVCaptureVideoOrientation
    let onTapFocus: (CGPoint) -> Void

    func makeUIView(context: Context) -> PreviewContainerView {
        let view = PreviewContainerView()
        view.backgroundColor = .black
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        view.onTapFocus = onTapFocus
        return view
    }

    func updateUIView(_ uiView: PreviewContainerView, context: Context) {
        uiView.onTapFocus = onTapFocus
        if let connection = uiView.previewLayer.connection,
           connection.isVideoOrientationSupported,
           connection.videoOrientation != orientation {
            connection.videoOrientation = orientation
        }
    }

    final class PreviewContainerView: UIView, UIGestureRecognizerDelegate {
        var onTapFocus: ((CGPoint) -> Void)?

        override class var layerClass: AnyClass {
            AVCaptureVideoPreviewLayer.self
        }

        var previewLayer: AVCaptureVideoPreviewLayer {
            layer as! AVCaptureVideoPreviewLayer
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            tap.cancelsTouchesInView = false
            tap.delegate = self
            addGestureRecognizer(tap)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            let point = touch.location(in: self)
            // Tránh vùng thanh kéo độ sáng bên cạnh phải (64pt) và hàng nút phía trên (54pt)
            if point.x > bounds.width - 64 { return false }
            if point.y < 54 { return false }
            return true
        }

        @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
            let point = gesture.location(in: self)
            let devicePoint = previewLayer.captureDevicePointConverted(fromLayerPoint: point)
            onTapFocus?(devicePoint)
        }
    }
}
