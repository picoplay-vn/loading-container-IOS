import AVFoundation
import SwiftUI
import UIKit

struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession
    let orientation: AVCaptureVideoOrientation
    let currentZoom: CGFloat
    let onTapFocus: (CGPoint) -> Void
    let onZoomChanged: (CGFloat) -> Void

    func makeUIView(context: Context) -> CameraPreviewUIView {
        let view = CameraPreviewUIView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        view.onTapFocus = onTapFocus
        view.onZoomChanged = onZoomChanged
        view.currentZoom = currentZoom
        view.updateOrientation(orientation)
        return view
    }

    func updateUIView(_ uiView: CameraPreviewUIView, context: Context) {
        if uiView.previewLayer.session !== session {
            uiView.previewLayer.session = session
        }
        uiView.onTapFocus = onTapFocus
        uiView.onZoomChanged = onZoomChanged
        uiView.currentZoom = currentZoom
        uiView.updateOrientation(orientation)
    }
}

final class CameraPreviewUIView: UIView {
    override class var layerClass: AnyClass {
        AVCaptureVideoPreviewLayer.self
    }

    var previewLayer: AVCaptureVideoPreviewLayer {
        layer as! AVCaptureVideoPreviewLayer
    }

    var onTapFocus: ((CGPoint) -> Void)?
    var onZoomChanged: ((CGFloat) -> Void)?
    var currentZoom: CGFloat = 1.0

    private var pinchStartZoom: CGFloat = 1.0
    private let focusIndicator = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        setupFocusIndicator()
        setupGestures()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateOrientation(_ orientation: AVCaptureVideoOrientation) {
        if let connection = previewLayer.connection, connection.isVideoOrientationSupported {
            if connection.videoOrientation != orientation {
                connection.videoOrientation = orientation
            }
        }
    }

    private func setupFocusIndicator() {
        focusIndicator.frame = CGRect(x: 0, y: 0, width: 64, height: 64)
        focusIndicator.layer.borderColor = UIColor(hex: 0xFACC15).cgColor
        focusIndicator.layer.borderWidth = 1.5
        focusIndicator.layer.cornerRadius = 6
        focusIndicator.alpha = 0
        focusIndicator.isUserInteractionEnabled = false
        addSubview(focusIndicator)
    }

    private func setupGestures() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        addGestureRecognizer(tap)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        addGestureRecognizer(pinch)
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: self)
        let devicePoint = previewLayer.captureDevicePointConverted(fromLayerPoint: point)
        onTapFocus?(devicePoint)
        animateFocusIndicator(at: point)
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            pinchStartZoom = currentZoom
        case .changed:
            let nextZoom = pinchStartZoom * gesture.scale
            onZoomChanged?(nextZoom)
        default:
            break
        }
    }

    private func animateFocusIndicator(at point: CGPoint) {
        focusIndicator.layer.removeAllAnimations()
        focusIndicator.center = point
        focusIndicator.transform = CGAffineTransform(scaleX: 1.35, y: 1.35)
        focusIndicator.alpha = 1.0

        UIView.animate(withDuration: 0.2, animations: {
            self.focusIndicator.transform = .identity
        }) { _ in
            UIView.animate(withDuration: 0.35, delay: 0.55, options: [], animations: {
                self.focusIndicator.alpha = 0
            }, completion: nil)
        }
    }
}
