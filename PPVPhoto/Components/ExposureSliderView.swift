import SwiftUI
import UIKit

/// Thanh kéo chỉnh độ sáng (Exposure Bias -2.0 ... +2.0 EV) viết thuần UIKit (UIControl / UIView)
/// để nhận cảm ứng kéo và chạm 100% mượt mà, không bị tranh chấp gesture với AVCaptureVideoPreviewLayer.
struct ExposureSliderView: UIViewRepresentable {
    let initialBias: Float
    let onBiasChanged: (Float, Bool) -> Void

    func makeUIView(context: Context) -> ExposureSliderUIView {
        let view = ExposureSliderUIView(initialBias: initialBias)
        view.onBiasChanged = onBiasChanged
        return view
    }

    func updateUIView(_ uiView: ExposureSliderUIView, context: Context) {
        uiView.onBiasChanged = onBiasChanged
        if !uiView.isInteracting {
            uiView.setBiasExternal(initialBias)
        }
    }
}

final class ExposureSliderUIView: UIView {
    var onBiasChanged: ((Float, Bool) -> Void)?
    private(set) var isInteracting: Bool = false

    private let minBias: Float = -2.5
    private let maxBias: Float = 2.5
    private var currentBias: Float = 0.0

    private let controlWidth: CGFloat = 44
    private let controlHeight: CGFloat = 186
    private let trackHeight: CGFloat = 108
    private let trackWidth: CGFloat = 3.5

    private let pillBg = UIView()
    private let valueLabel = UILabel()
    private let plusIcon = UIImageView()
    private let minusIcon = UIImageView()
    private let trackContainer = UIView()
    private let trackBg = UIView()
    private let centerTick = UIView()
    private let trackFill = UIView()
    private let thumbView = UIView()

    private var fadeWorkItem: DispatchWorkItem?
    private let selectionFeedback = UISelectionFeedbackGenerator()
    private var wasNearZero: Bool = true

    override var intrinsicContentSize: CGSize {
        CGSize(width: controlWidth, height: controlHeight)
    }

    init(initialBias: Float) {
        self.currentBias = min(max(initialBias, -2.5), 2.5)
        self.wasNearZero = abs(self.currentBias) < 0.05
        super.init(frame: CGRect(x: 0, y: 0, width: controlWidth, height: controlHeight))
        setupViews()
        setupGestures()
        updateVisuals(animated: false)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setBiasExternal(_ bias: Float) {
        let clamped = min(max(bias, minBias), maxBias)
        guard abs(clamped - currentBias) >= 0.02 else { return }
        currentBias = clamped
        updateVisuals(animated: false)
    }

    private func setupViews() {
        backgroundColor = .clear
        isUserInteractionEnabled = true
        alpha = 0.48

        // Nền viên thuốc mờ nhẹ
        pillBg.backgroundColor = UIColor.black.withAlphaComponent(0.28)
        pillBg.layer.cornerRadius = 15
        pillBg.isUserInteractionEnabled = false
        addSubview(pillBg)

        // Nhãn EV cố định vị trí trên đầu (chỉ ẩn/hiện alpha, không bao giờ làm nhảy layout)
        valueLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold)
        valueLabel.textColor = UIColor(hex: 0xFACC15)
        valueLabel.backgroundColor = UIColor.black.withAlphaComponent(0.65)
        valueLabel.textAlignment = .center
        valueLabel.layer.cornerRadius = 7
        valueLabel.layer.masksToBounds = true
        valueLabel.alpha = 0
        addSubview(valueLabel)

        // Icon mặt trời trên (+)
        let sunCfg = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        plusIcon.image = UIImage(systemName: "sun.max.fill", withConfiguration: sunCfg)
        plusIcon.tintColor = .white
        plusIcon.contentMode = .center
        plusIcon.isUserInteractionEnabled = true
        addSubview(plusIcon)

        // Khung chứa thanh kéo
        trackContainer.backgroundColor = .clear
        trackContainer.isUserInteractionEnabled = true
        addSubview(trackContainer)

        trackBg.backgroundColor = UIColor.white.withAlphaComponent(0.32)
        trackBg.layer.cornerRadius = trackWidth / 2
        trackBg.isUserInteractionEnabled = false
        trackContainer.addSubview(trackBg)

        centerTick.backgroundColor = UIColor.white.withAlphaComponent(0.75)
        centerTick.layer.cornerRadius = 0.75
        centerTick.isUserInteractionEnabled = false
        trackContainer.addSubview(centerTick)

        trackFill.backgroundColor = UIColor(hex: 0xFACC15)
        trackFill.layer.cornerRadius = trackWidth / 2
        trackFill.isUserInteractionEnabled = false
        trackContainer.addSubview(trackFill)

        thumbView.backgroundColor = .white
        thumbView.layer.cornerRadius = 6.5
        thumbView.layer.shadowColor = UIColor.black.cgColor
        thumbView.layer.shadowOpacity = 0.45
        thumbView.layer.shadowRadius = 2.5
        thumbView.layer.shadowOffset = CGSize(width: 0, height: 1)
        thumbView.isUserInteractionEnabled = false
        trackContainer.addSubview(thumbView)

        // Icon mặt trời nhỏ dưới (-)
        let minCfg = UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        minusIcon.image = UIImage(systemName: "sun.min.fill", withConfiguration: minCfg)
        minusIcon.tintColor = UIColor.white.withAlphaComponent(0.8)
        minusIcon.contentMode = .center
        minusIcon.isUserInteractionEnabled = true
        addSubview(minusIcon)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let pillW: CGFloat = 30
        pillBg.frame = CGRect(x: (w - pillW) / 2, y: 20, width: pillW, height: bounds.height - 20)
        valueLabel.frame = CGRect(x: (w - 36) / 2, y: 0, width: 36, height: 16)
        plusIcon.frame = CGRect(x: 0, y: 22, width: w, height: 24)
        trackContainer.frame = CGRect(x: 0, y: 48, width: w, height: trackHeight)
        minusIcon.frame = CGRect(x: 0, y: 48 + trackHeight + 2, width: w, height: 22)

        trackBg.frame = CGRect(x: (w - trackWidth) / 2, y: 0, width: trackWidth, height: trackHeight)
        centerTick.frame = CGRect(x: (w - 9) / 2, y: trackHeight / 2 - 0.75, width: 9, height: 1.5)
        updateVisuals(animated: false)
    }

    private func setupGestures() {
        // Nhận chạm & kéo tức thì (0ms delay, 0pt threshold) — vừa chạm nhảy mức vừa kéo mượt 60/120fps,
        // đồng thời khoá không cho bất kỳ gesture cha nào của UIHostingView cướp cảm ứng.
        let touchDrag = UILongPressGestureRecognizer(target: self, action: #selector(handleTouchDrag(_:)))
        touchDrag.minimumPressDuration = 0
        touchDrag.allowableMovement = 10_000
        touchDrag.cancelsTouchesInView = false
        trackContainer.addGestureRecognizer(touchDrag)

        // Chạm mặt trời trên để tăng sáng +0.3, chạm đúp để reset về 0.0
        let doubleTapReset = UITapGestureRecognizer(target: self, action: #selector(handleResetTap))
        doubleTapReset.numberOfTapsRequired = 2
        plusIcon.addGestureRecognizer(doubleTapReset)

        let plusTap = UITapGestureRecognizer(target: self, action: #selector(handlePlusTap))
        plusTap.numberOfTapsRequired = 1
        plusTap.require(toFail: doubleTapReset)
        plusIcon.addGestureRecognizer(plusTap)

        // Chạm mặt trời dưới để giảm sáng -0.3
        let minusTap = UITapGestureRecognizer(target: self, action: #selector(handleMinusTap))
        minusIcon.addGestureRecognizer(minusTap)
    }

    @objc private func handleTouchDrag(_ gesture: UILongPressGestureRecognizer) {
        let loc = gesture.location(in: trackContainer)
        switch gesture.state {
        case .began:
            isInteracting = true
            selectionFeedback.prepare()
            setHighlightedState(true)
            applyTrackY(loc.y, persist: false)
        case .changed:
            applyTrackY(loc.y, persist: false)
        case .ended, .cancelled, .failed:
            applyTrackY(loc.y, persist: true)
            isInteracting = false
            scheduleFadeOut()
        default:
            break
        }
    }

    @objc private func handlePlusTap() {
        setHighlightedState(true)
        setBiasInternal(currentBias + 0.3, persist: true, animated: true)
        scheduleFadeOut()
    }

    @objc private func handleMinusTap() {
        setHighlightedState(true)
        setBiasInternal(currentBias - 0.3, persist: true, animated: true)
        scheduleFadeOut()
    }

    @objc private func handleResetTap() {
        setHighlightedState(true)
        selectionFeedback.selectionChanged()
        setBiasInternal(0.0, persist: true, animated: true)
        scheduleFadeOut()
    }

    private func applyTrackY(_ y: CGFloat, persist: Bool) {
        let clampedY = min(max(y, 0), trackHeight)
        let frac = Float(1.0 - (clampedY / trackHeight))
        let raw = minBias + frac * (maxBias - minBias)
        var stepped = (raw * 20).rounded() / 20 // bước 0.05 EV siêu mượt
        if abs(stepped) < 0.06 {
            stepped = 0.0 // tự hút nhẹ về 0.0 ở vạch giữa
        }
        setBiasInternal(stepped, persist: persist, animated: false)
    }

    private func setBiasInternal(_ newBias: Float, persist: Bool, animated: Bool) {
        let clamped = min(max(newBias, minBias), maxBias)
        let isNearZero = abs(clamped) < 0.03
        if isNearZero && !wasNearZero {
            selectionFeedback.selectionChanged()
        }
        wasNearZero = isNearZero

        currentBias = clamped
        updateVisuals(animated: animated)
        onBiasChanged?(clamped, persist)
    }

    private func setHighlightedState(_ active: Bool) {
        fadeWorkItem?.cancel()
        UIView.animate(withDuration: 0.14) {
            self.alpha = active ? 0.98 : 0.48
            self.pillBg.backgroundColor = UIColor.black.withAlphaComponent(active ? 0.46 : 0.28)
            self.valueLabel.alpha = (active || abs(self.currentBias) >= 0.05) ? 1.0 : 0.0
        }
    }

    private func scheduleFadeOut() {
        fadeWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.isInteracting else { return }
            UIView.animate(withDuration: 0.25) {
                self.alpha = 0.48
                self.pillBg.backgroundColor = UIColor.black.withAlphaComponent(0.28)
                self.valueLabel.alpha = abs(self.currentBias) >= 0.05 ? 0.85 : 0.0
            }
        }
        fadeWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: item)
    }

    private func updateVisuals(animated: Bool) {
        let w = bounds.width > 0 ? bounds.width : controlWidth
        let span = maxBias - minBias
        let norm = CGFloat((currentBias - minBias) / span)
        let fillH = max(2, trackHeight * norm)
        let thumbSize: CGFloat = isInteracting ? 15 : 13
        let thumbCenterY = trackHeight * (1.0 - norm)

        valueLabel.text = String(format: "%+.1f", currentBias)
        if abs(currentBias) >= 0.05 || isInteracting {
            valueLabel.alpha = isInteracting ? 1.0 : 0.85
            plusIcon.tintColor = UIColor(hex: 0xFACC15)
        } else {
            valueLabel.alpha = 0.0
            plusIcon.tintColor = .white
        }

        let applyFrames = {
            self.trackFill.frame = CGRect(
                x: (w - self.trackWidth) / 2,
                y: self.trackHeight - fillH,
                width: self.trackWidth,
                height: fillH
            )
            self.thumbView.frame = CGRect(
                x: (w - thumbSize) / 2,
                y: thumbCenterY - thumbSize / 2,
                width: thumbSize,
                height: thumbSize
            )
            self.thumbView.layer.cornerRadius = thumbSize / 2
        }

        if animated {
            UIView.animate(withDuration: 0.14, animations: applyFrames)
        } else {
            applyFrames()
        }
    }
}
