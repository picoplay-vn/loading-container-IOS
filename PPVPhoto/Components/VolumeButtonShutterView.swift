import AVFoundation
import AVKit
import MediaPlayer
import SwiftUI
import UIKit

/// Hỗ trợ chụp ảnh bằng nút tăng / giảm âm lượng vật lý trên iPhone:
/// - iOS 17.2+: dùng API chính thức `AVCaptureEventInteraction` (chặn tự động thanh âm lượng, không đổi âm lượng máy, hỗ trợ bấm liên tiếp cực nhanh).
/// - iOS 16.0 – 17.1: dùng `AVAudioSession.outputVolume` KVO + `MPVolumeView` ẩn để chặn HUD âm lượng và giữ nguyên mức âm lượng.
struct VolumeButtonShutterView: UIViewRepresentable {
    let isEnabled: Bool
    let onShutter: () -> Void

    func makeUIView(context: Context) -> VolumeShutterHostView {
        let view = VolumeShutterHostView()
        view.onTrigger = onShutter
        view.setShutterEnabled(isEnabled)
        return view
    }

    func updateUIView(_ uiView: VolumeShutterHostView, context: Context) {
        uiView.onTrigger = onShutter
        uiView.setShutterEnabled(isEnabled)
    }
}

final class VolumeShutterHostView: UIView {
    var onTrigger: (() -> Void)?

    private var isShutterEnabled: Bool = false

    // iOS 17.2+ official hardware shutter interaction
    private var captureInteraction: AnyObject?

    // iOS 16.0 - 17.1 fallback
    private var volumeView: MPVolumeView?
    private var volumeObservation: NSKeyValueObservation?
    private var baselineVolume: Float = 0.5
    private var isResettingVolume: Bool = false
    private var lastLegacyTriggerTime: TimeInterval = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        if #available(iOS 17.2, *) {
            setupCaptureEventInteraction()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Không bao giờ chặn thao tác chạm trên giao diện camera
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        nil
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            if #available(iOS 17.2, *) {
                if let interaction = captureInteraction as? AVCaptureEventInteraction {
                    interaction.isEnabled = false
                }
            } else {
                stopLegacyVolumeObserver()
            }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            applyEnabledState()
        }
    }

    func setShutterEnabled(_ enabled: Bool) {
        guard isShutterEnabled != enabled else { return }
        isShutterEnabled = enabled
        applyEnabledState()
    }

    private func applyEnabledState() {
        let active = isShutterEnabled && (window != nil)
        if #available(iOS 17.2, *) {
            if let interaction = captureInteraction as? AVCaptureEventInteraction {
                interaction.isEnabled = active
            }
        } else {
            if active {
                startLegacyVolumeObserver()
            } else {
                stopLegacyVolumeObserver()
            }
        }
    }

    // MARK: - iOS 17.2+ AVCaptureEventInteraction

    @available(iOS 17.2, *)
    private func setupCaptureEventInteraction() {
        let interaction = AVCaptureEventInteraction { [weak self] event in
            guard let self, self.isShutterEnabled else { return }
            if event.phase == .began {
                self.onTrigger?()
            }
        }
        interaction.isEnabled = isShutterEnabled
        addInteraction(interaction)
        captureInteraction = interaction
    }

    // MARK: - iOS 16.0 – 17.1 Fallback (MPVolumeView + AVAudioSession KVO)

    private func startLegacyVolumeObserver() {
        guard volumeObservation == nil else { return }

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.ambient, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            // Tiếp tục quan sát dù cấu hình audio session gặp lỗi tạm thời
        }

        let mv = MPVolumeView(frame: CGRect(x: -100, y: -100, width: 1, height: 1))
        mv.alpha = 0.01
        mv.isUserInteractionEnabled = false
        addSubview(mv)
        volumeView = mv

        let currentVol = session.outputVolume
        baselineVolume = min(max(currentVol, 0.1), 0.9)
        if abs(currentVol - baselineVolume) > 0.01 {
            resetLegacySlider(to: baselineVolume)
        }

        volumeObservation = session.observe(\.outputVolume, options: [.old, .new]) { [weak self] _, change in
            let oldVal = change.oldValue
            let newVal = change.newValue
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isShutterEnabled else { return }
                guard !self.isResettingVolume else { return }
                guard let oldVal, let newVal, abs(newVal - oldVal) > 0.0001 else { return }

                let now = CACurrentMediaTime()
                guard now - self.lastLegacyTriggerTime >= 0.1 else {
                    self.resetLegacySlider(to: self.baselineVolume)
                    return
                }
                self.lastLegacyTriggerTime = now

                self.onTrigger?()
                self.resetLegacySlider(to: self.baselineVolume)
            }
        }
    }

    private func stopLegacyVolumeObserver() {
        volumeObservation?.invalidate()
        volumeObservation = nil
        volumeView?.removeFromSuperview()
        volumeView = nil
        isResettingVolume = false
    }

    private func resetLegacySlider(to value: Float) {
        guard let slider = volumeView?.subviews.first(where: { $0 is UISlider }) as? UISlider else {
            return
        }
        isResettingVolume = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self, weak slider] in
            slider?.setValue(value, animated: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                self?.isResettingVolume = false
            }
        }
    }
}
