import SwiftUI
import UIKit

/// Thanh kéo chỉnh độ sáng (Exposure Bias -2.5 ... +2.5 EV) không nền xám mờ, viết thuần UIKit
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
    private let controlHeight: CGFloat = 178
    private let trackHeight: CGFloat = 112
    private let trackWidth: CGFloat = 3.0

    private let valueLabel = UILabel()
    private let plusIcon = UIImageView()
    private let minusIcon = UIImageView()
    private let trackContainer = UIView()
    private let trackBg = UIView()
    private let centerTick = UIView()
    private let trackFill = UIView()
    private let thumbView = UIView()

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

        // Nhãn EV trong suốt (không nền hộp xám), có bóng mảnh để dễ đọc trên mọi nền
        valueLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        valueLabel.textColor = UIColor(hex: 0xFACC15)
        valueLabel.backgroundColor = .clear
        valueLabel.textAlignment = .center
        valueLabel.layer.shadowColor = UIColor.black.cgColor
        valueLabel.layer.shadowOpacity = 0.85
        valueLabel.layer.shadowRadius = 2.5
        valueLabel.layer.shadowOffset = CGSize(width: 0, height: 1)
        addSubview(valueLabel)

        let sunCfg = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        plusIcon.image = UIImage(systemName: "sun.max.fill", withConfiguration: sunCfg)
        plusIcon.tintColor = .white
        plusIcon.contentMode = .center
        plusIcon.isUserInteractionEnabled = true
        plusIcon.layer.shadowColor = UIColor.black.cgColor
        plusIcon.layer.shadowOpacity = 0.7
        plusIcon.layer.shadowRadius = 2.5
        plusIcon.layer.shadowOffset = CGSize(width: 0, height: 1)
        addSubview(plusIcon)

        trackContainer.backgroundColor = .clear
        trackContainer.isUserInteractionEnabled = true
        addSubview(trackContainer)

        trackBg.backgroundColor = UIColor.white.withAlphaComponent(0.38)
        trackBg.layer.cornerRadius = trackWidth / 2
        trackBg.layer.shadowColor = UIColor.black.cgColor
        trackBg.layer.shadowOpacity = 0.6
        trackBg.layer.shadowRadius = 2
        trackBg.layer.shadowOffset = CGSize(width: 0, height: 1)
        trackBg.isUserInteractionEnabled = false
        trackContainer.addSubview(trackBg)

        centerTick.backgroundColor = UIColor.white.withAlphaComponent(0.85)
        centerTick.layer.cornerRadius = 0.75
        centerTick.isUserInteractionEnabled = false
        trackContainer.addSubview(centerTick)

        trackFill.backgroundColor = UIColor(hex: 0xFACC15)
        trackFill.layer.cornerRadius = trackWidth / 2
        trackFill.isUserInteractionEnabled = false
        trackContainer.addSubview(trackFill)

        thumbView.backgroundColor = .white
        thumbView.layer.cornerRadius = 7
        thumbView.layer.shadowColor = UIColor.black.cgColor
        thumbView.layer.shadowOpacity = 0.65
        thumbView.layer.shadowRadius = 3
        thumbView.layer.shadowOffset = CGSize(width: 0, height: 1)
        thumbView.isUserInteractionEnabled = false
        trackContainer.addSubview(thumbView)

        let minCfg = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        minusIcon.image = UIImage(systemName: "sun.min.fill", withConfiguration: minCfg)
        minusIcon.tintColor = UIColor.white.withAlphaComponent(0.85)
        minusIcon.contentMode = .center
        minusIcon.isUserInteractionEnabled = true
        minusIcon.layer.shadowColor = UIColor.black.cgColor
        minusIcon.layer.shadowOpacity = 0.7
        minusIcon.layer.shadowRadius = 2.5
        minusIcon.layer.shadowOffset = CGSize(width: 0, height: 1)
        addSubview(minusIcon)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        valueLabel.frame = CGRect(x: 0, y: 0, width: w, height: 16)
        plusIcon.frame = CGRect(x: 0, y: 18, width: w, height: 22)
        trackContainer.frame = CGRect(x: 0, y: 42, width: w, height: trackHeight)
        minusIcon.frame = CGRect(x: 0, y: 42 + trackHeight + 2, width: w, height: 22)

        trackBg.frame = CGRect(x: (w - trackWidth) / 2, y: 0, width: trackWidth, height: trackHeight)
        centerTick.frame = CGRect(x: (w - 9) / 2, y: trackHeight / 2 - 0.75, width: 9, height: 1.5)
        updateVisuals(animated: false)
    }

    private func setupGestures() {
        let touchDrag = UILongPressGestureRecognizer(target: self, action: #selector(handleTouchDrag(_:)))
        touchDrag.minimumPressDuration = 0
        touchDrag.allowableMovement = 10_000
        touchDrag.cancelsTouchesInView = false
        trackContainer.addGestureRecognizer(touchDrag)

        let doubleTapReset = UITapGestureRecognizer(target: self, action: #selector(handleResetTap))
        doubleTapReset.numberOfTapsRequired = 2
        plusIcon.addGestureRecognizer(doubleTapReset)

        let plusTap = UITapGestureRecognizer(target: self, action: #selector(handlePlusTap))
        plusTap.numberOfTapsRequired = 1
        plusTap.require(toFail: doubleTapReset)
        plusIcon.addGestureRecognizer(plusTap)

        let minusTap = UITapGestureRecognizer(target: self, action: #selector(handleMinusTap))
        minusIcon.addGestureRecognizer(minusTap)
    }

    @objc private func handleTouchDrag(_ gesture: UILongPressGestureRecognizer) {
        let loc = gesture.location(in: trackContainer)
        switch gesture.state {
        case .began:
            isInteracting = true
            selectionFeedback.prepare()
            applyTrackY(loc.y, persist: false)
        case .changed:
            applyTrackY(loc.y, persist: false)
        case .ended, .cancelled, .failed:
            applyTrackY(loc.y, persist: true)
            isInteracting = false
            updateVisuals(animated: true)
        default:
            break
        }
    }

    @objc private func handlePlusTap() {
        setBiasInternal(currentBias + 0.3, persist: true, animated: true)
    }

    @objc private func handleMinusTap() {
        setBiasInternal(currentBias - 0.3, persist: true, animated: true)
    }

    @objc private func handleResetTap() {
        selectionFeedback.selectionChanged()
        setBiasInternal(0.0, persist: true, animated: true)
    }

    private func applyTrackY(_ y: CGFloat, persist: Bool) {
        let clampedY = min(max(y, 0), trackHeight)
        let frac = Float(1.0 - (clampedY / trackHeight))
        let raw = minBias + frac * (maxBias - minBias)
        var stepped = (raw * 20).rounded() / 20
        if abs(stepped) < 0.06 {
            stepped = 0.0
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

    private func updateVisuals(animated: Bool) {
        let w = bounds.width > 0 ? bounds.width : controlWidth
        let span = maxBias - minBias
        let norm = CGFloat((currentBias - minBias) / span)
        let fillH = max(2, trackHeight * norm)
        let thumbSize: CGFloat = isInteracting ? 16 : 13
        let thumbCenterY = trackHeight * (1.0 - norm)

        valueLabel.text = String(format: "%+.1f", currentBias)
        plusIcon.tintColor = abs(currentBias) >= 0.05 ? UIColor(hex: 0xFACC15) : .white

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
