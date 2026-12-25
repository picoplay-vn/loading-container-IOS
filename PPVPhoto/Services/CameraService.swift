import AVFoundation
import SwiftUI
import UIKit

enum CameraStatus: Equatable {
    case loading
    case ready
    case permissionDenied
    case unavailable

    var message: String? {
        switch self {
        case .loading:
            return "Đang bật camera…"
        case .ready:
            return nil
        case .permissionDenied:
            return "Không truy cập được camera. Vui lòng cho phép quyền camera trong Cài đặt."
        case .unavailable:
            return "Không tìm thấy camera khả dụng trên thiết bị."
        }
    }
}

final class CameraService: NSObject, ObservableObject, @unchecked Sendable {
    let session = AVCaptureSession()

    private static let flashKey = "ppv_flash_enabled_v1"
    private static let exposureKey = "ppv_exposure_bias_v1"
    private static let lensKey = "ppv_camera_lens_v1"
    private static let kelvinKey = "ppv_kelvin_wb_v1"

    static let minKelvin: Float = 2500
    static let maxKelvin: Float = 8500
    static let maxDisplayZoomCap: CGFloat = 8.0

    @Published var status: CameraStatus = .loading
    @Published var isFlashEnabled: Bool {
        didSet { UserDefaults.standard.set(isFlashEnabled, forKey: Self.flashKey) }
    }
    @Published private(set) var exposureBias: Float
    @Published private(set) var displayZoom: CGFloat = 1.0
    @Published private(set) var minDisplayZoom: CGFloat = 1.0
    @Published private(set) var maxDisplayZoom: CGFloat = 5.0
    /// `nil` = Auto White Balance; giá trị (2500...8500) = chỉnh nhiệt độ màu theo Kelvin.
    @Published private(set) var colorTemperatureKelvin: Float? = nil
    /// `true` khi thiết bị dùng virtual multi-camera không hỗ trợ khoá WB gains phần cứng (dùng CoreImage an toàn).
    @Published private(set) var usesSoftwareKelvin: Bool = false

    private let sessionQueue = DispatchQueue(label: "vn.picoplay.ppvphoto.camera.session")
    private let photoOutput = AVCapturePhotoOutput()
    private var currentInput: AVCaptureDeviceInput?
    private var availableDevices: [AVCaptureDevice] = []
    private var currentDeviceIndex: Int = 0
    private var usesVirtualMultiCam: Bool = false
    private var base1xZoomFactor: CGFloat = 1.0
    private var videoOrientation: AVCaptureVideoOrientation = .portrait

    private var photoContinuation: CheckedContinuation<UIImage?, Never>?
    private var isConfigured = false

    override init() {
        self.isFlashEnabled = UserDefaults.standard.bool(forKey: Self.flashKey)
        let savedExposure = UserDefaults.standard.object(forKey: Self.exposureKey) as? Float ?? 0.0
        self.exposureBias = min(max(savedExposure, -2.5), 2.5)
        if let savedK = UserDefaults.standard.object(forKey: Self.kelvinKey) as? Float {
            self.colorTemperatureKelvin = min(max(savedK, Self.minKelvin), Self.maxKelvin)
        } else {
            self.colorTemperatureKelvin = nil
        }
        super.init()
    }

    func start() {
        let auth = AVCaptureDevice.authorizationStatus(for: .video)
        switch auth {
        case .authorized:
            configureAndRun()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self else { return }
                if granted {
                    self.configureAndRun()
                } else {
                    DispatchQueue.main.async {
                        self.status = .permissionDenied
                    }
                }
            }
        default:
            DispatchQueue.main.async {
                self.status = .permissionDenied
            }
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    func updateOrientation(_ orientation: AVCaptureVideoOrientation) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.videoOrientation = orientation
            if let connection = self.photoOutput.connection(with: .video),
               connection.isVideoOrientationSupported {
                connection.videoOrientation = orientation
            }
        }
    }

    // MARK: - Quick Lens Switch (1x <-> 0.5x)

    func switchCamera(completion: @escaping (String?) -> Void) {
        sessionQueue.async { [weak self] in
            guard let self else { return }

            // Trên máy hỗ trợ virtual multi-camera (có sẵn 0.5x + 1x): chuyển mượt giữa 1x và 0.5x không chớp đen
            if self.usesVirtualMultiCam, let device = self.currentInput?.device, self.minDisplayZoom <= 0.55 {
                let targetDisplay: CGFloat = (self.displayZoom < 0.75) ? 1.0 : self.minDisplayZoom
                let targetRaw = self.rawZoomFactor(forDisplayZoom: targetDisplay, device: device)
                do {
                    try device.lockForConfiguration()
                    device.cancelVideoZoomRamp()
                    device.videoZoomFactor = targetRaw
                    device.unlockForConfiguration()
                } catch {
                    // Ignore lock error
                }
                let isUltra = targetDisplay < 0.75
                UserDefaults.standard.set(isUltra ? "ultraWide" : "wide", forKey: Self.lensKey)
                let label = isUltra ? "Camera góc rộng (0.5x)" : "Camera 1x"
                DispatchQueue.main.async {
                    self.displayZoom = targetDisplay
                    completion(label)
                }
                return
            }

            // Fallback: máy có 2 camera vật lý riêng biệt
            if self.availableDevices.isEmpty {
                self.discoverDiscreteDevices()
            }
            guard self.availableDevices.count >= 2 else {
                DispatchQueue.main.async { completion(nil) }
                return
            }

            let nextIndex = (self.currentDeviceIndex + 1) % self.availableDevices.count
            let nextDevice = self.availableDevices[nextIndex]

            do {
                let newInput = try AVCaptureDeviceInput(device: nextDevice)
                self.session.beginConfiguration()
                if let existing = self.currentInput {
                    self.session.removeInput(existing)
                }
                if self.session.canAddInput(newInput) {
                    self.session.addInput(newInput)
                    self.currentInput = newInput
                    self.currentDeviceIndex = nextIndex
                    self.base1xZoomFactor = 1.0
                    self.configureContinuousModes(for: nextDevice)
                    self.savePreferredLens(for: nextDevice)
                } else if let existing = self.currentInput, self.session.canAddInput(existing) {
                    self.session.addInput(existing)
                }
                if let connection = self.photoOutput.connection(with: .video),
                   connection.isVideoOrientationSupported {
                    connection.videoOrientation = self.videoOrientation
                }
                self.session.commitConfiguration()

                let isUltra = nextDevice.deviceType == .builtInUltraWideCamera
                let newMin: CGFloat = isUltra ? 0.5 : 1.0
                let newMax = min(nextDevice.activeFormat.videoMaxZoomFactor * newMin, Self.maxDisplayZoomCap)
                let label = self.friendlyLabel(for: nextDevice)
                DispatchQueue.main.async {
                    self.minDisplayZoom = newMin
                    self.maxDisplayZoom = max(newMin, newMax)
                    self.displayZoom = newMin
                    completion(label)
                }
            } catch {
                DispatchQueue.main.async { completion(nil) }
            }
        }
    }

    // MARK: - Smooth Zoom (Curved Dial + 2-Finger Pinch)

    func setDisplayZoom(_ targetDisplay: CGFloat) {
        let clampedDisplay = min(max(targetDisplay, minDisplayZoom), maxDisplayZoom)
        if abs(clampedDisplay - displayZoom) < 0.005 { return }
        if Thread.isMainThread {
            self.displayZoom = clampedDisplay
        } else {
            DispatchQueue.main.async {
                self.displayZoom = clampedDisplay
            }
        }

        sessionQueue.async { [weak self] in
            guard let self, let device = self.currentInput?.device else { return }
            let rawFactor = self.rawZoomFactor(forDisplayZoom: clampedDisplay, device: device)
            do {
                try device.lockForConfiguration()
                device.cancelVideoZoomRamp()
                device.videoZoomFactor = rawFactor
                device.unlockForConfiguration()
            } catch {
                // Ignore lock failure
            }
        }
    }

    private func rawZoomFactor(forDisplayZoom display: CGFloat, device: AVCaptureDevice) -> CGFloat {
        let desiredRaw: CGFloat
        if usesVirtualMultiCam {
            desiredRaw = display * base1xZoomFactor
        } else if device.deviceType == .builtInUltraWideCamera {
            desiredRaw = display / 0.5
        } else {
            desiredRaw = display
        }
        let minRaw = device.minAvailableVideoZoomFactor
        let maxRaw = min(device.maxAvailableVideoZoomFactor, device.activeFormat.videoMaxZoomFactor)
        return min(max(desiredRaw, minRaw), maxRaw)
    }

    // MARK: - Exposure Bias (EV)

    func setExposureBias(_ bias: Float, persist: Bool) {
        let clampedInput = min(max(bias, -2.5), 2.5)
        let changed = abs(clampedInput - exposureBias) >= 0.02
        if Thread.isMainThread {
            self.exposureBias = clampedInput
        } else {
            DispatchQueue.main.async {
                self.exposureBias = clampedInput
            }
        }
        if persist {
            UserDefaults.standard.set(clampedInput, forKey: Self.exposureKey)
        }
        guard changed || persist else { return }
        applyExposureBias(clampedInput)
    }

    func applyExposureBias(_ bias: Float) {
        sessionQueue.async { [weak self] in
            guard let device = self?.currentInput?.device else { return }
            let clamped = min(max(bias, device.minExposureTargetBias), device.maxExposureTargetBias)
            do {
                try device.lockForConfiguration()
                if device.isExposureModeSupported(.continuousAutoExposure) && device.exposureMode != .continuousAutoExposure {
                    device.exposureMode = .continuousAutoExposure
                }
                device.setExposureTargetBias(clamped, completionHandler: nil)
                device.unlockForConfiguration()
            } catch {
                // Ignore lock failure
            }
        }
    }

    // MARK: - Color Temperature (Kelvin White Balance)

    func setColorTemperature(_ kelvin: Float?, persist: Bool) {
        let normalized: Float? = kelvin.map { min(max($0, Self.minKelvin), Self.maxKelvin) }
        if Thread.isMainThread {
            self.colorTemperatureKelvin = normalized
        } else {
            DispatchQueue.main.async {
                self.colorTemperatureKelvin = normalized
            }
        }
        if persist {
            if let normalized {
                UserDefaults.standard.set(normalized, forKey: Self.kelvinKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.kelvinKey)
            }
        }
        applyColorTemperature(normalized)
    }

    private func applyColorTemperature(_ kelvin: Float?) {
        sessionQueue.async { [weak self] in
            guard let self, let device = self.currentInput?.device else { return }
            let supportsCustomGains =
                device.isLockingWhiteBalanceWithCustomDeviceGainsSupported &&
                device.isWhiteBalanceModeSupported(.locked) &&
                device.maxWhiteBalanceGain > 1.01

            DispatchQueue.main.async {
                self.usesSoftwareKelvin = !supportsCustomGains
            }

            do {
                try device.lockForConfiguration()
                if let kelvin, supportsCustomGains {
                    let tempAndTint = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(
                        temperature: kelvin,
                        tint: 0
                    )
                    let rawGains = device.deviceWhiteBalanceGains(for: tempAndTint)
                    if let safeGains = Self.safeWhiteBalanceGains(rawGains, for: device) {
                        device.setWhiteBalanceModeLocked(with: safeGains, completionHandler: nil)
                    } else if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                        device.whiteBalanceMode = .continuousAutoWhiteBalance
                    }
                } else if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                    device.whiteBalanceMode = .continuousAutoWhiteBalance
                }
                device.unlockForConfiguration()
            } catch {
                // Ignore lock failure
            }
        }
    }

    private static func safeWhiteBalanceGains(
        _ gains: AVCaptureDevice.WhiteBalanceGains,
        for device: AVCaptureDevice
    ) -> AVCaptureDevice.WhiteBalanceGains? {
        guard gains.redGain.isFinite, gains.greenGain.isFinite, gains.blueGain.isFinite else {
            return nil
        }
        let maxGain = device.maxWhiteBalanceGain - 0.01
        guard maxGain >= 1.0 else { return nil }
        return AVCaptureDevice.WhiteBalanceGains(
            redGain: min(max(gains.redGain, 1.0), maxGain),
            greenGain: min(max(gains.greenGain, 1.0), maxGain),
            blueGain: min(max(gains.blueGain, 1.0), maxGain)
        )
    }

    // MARK: - Focus & Capture

    func focus(at devicePoint: CGPoint) {
        sessionQueue.async { [weak self] in
            guard let device = self?.currentInput?.device else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported && device.isFocusModeSupported(.continuousAutoFocus) {
                    device.focusPointOfInterest = devicePoint
                    device.focusMode = .continuousAutoFocus
                }
                if device.isExposurePointOfInterestSupported && device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposurePointOfInterest = devicePoint
                    device.exposureMode = .continuousAutoExposure
                }
                device.unlockForConfiguration()
            } catch {
                // Ignore lock failure
            }
        }
    }

    func capturePhoto() async -> UIImage? {
        await withCheckedContinuation { continuation in
            sessionQueue.async { [weak self] in
                guard let self, self.session.isRunning else {
                    continuation.resume(returning: nil)
                    return
                }
                if self.photoContinuation != nil {
                    continuation.resume(returning: nil)
                    return
                }
                self.photoContinuation = continuation

                if let connection = self.photoOutput.connection(with: .video) {
                    if connection.isVideoOrientationSupported {
                        connection.videoOrientation = self.videoOrientation
                    }
                    if connection.isVideoMirroringSupported {
                        connection.isVideoMirrored = (self.currentInput?.device.position == .front)
                    }
                }

                let settings = AVCapturePhotoSettings()
                if self.isFlashEnabled && self.photoOutput.supportedFlashModes.contains(.on) {
                    settings.flashMode = .on
                } else {
                    settings.flashMode = .off
                }
                self.photoOutput.capturePhoto(with: settings, delegate: self)
            }
        }
    }

    // MARK: - Private Setup

    private func discoverPreferredBackCamera() -> AVCaptureDevice? {
        // Ưu tiên virtual multi-camera để zoom mượt liên tục 0.5x <-> 1x <-> 5x+
        let virtualTypes: [AVCaptureDevice.DeviceType] = [
            .builtInTripleCamera,
            .builtInDualWideCamera
        ]
        let virtualDiscovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: virtualTypes,
            mediaType: .video,
            position: .back
        )
        if let multiCam = virtualDiscovery.devices.first {
            self.usesVirtualMultiCam = true
            let switchFactors = multiCam.virtualDeviceSwitchOverVideoZoomFactors
            if let firstSwitch = switchFactors.first {
                self.base1xZoomFactor = max(1.0, CGFloat(truncating: firstSwitch))
            } else {
                self.base1xZoomFactor = 2.0
            }
            return multiCam
        }

        // Fallback về camera vật lý
        self.usesVirtualMultiCam = false
        self.base1xZoomFactor = 1.0
        self.discoverDiscreteDevices()
        let preferredIdx = self.preferredInitialDeviceIndex()
        guard self.availableDevices.indices.contains(preferredIdx) else { return nil }
        self.currentDeviceIndex = preferredIdx
        return self.availableDevices[preferredIdx]
    }

    private func discoverDiscreteDevices() {
        let types: [AVCaptureDevice.DeviceType] = [
            .builtInWideAngleCamera,
            .builtInUltraWideCamera
        ]
        let backDiscovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: types,
            mediaType: .video,
            position: .back
        )
        self.availableDevices = backDiscovery.devices
    }

    private func configureAndRun() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.isConfigured {
                guard let initialDevice = self.discoverPreferredBackCamera() else {
                    DispatchQueue.main.async { self.status = .unavailable }
                    return
                }

                do {
                    let input = try AVCaptureDeviceInput(device: initialDevice)
                    self.session.beginConfiguration()
                    self.session.sessionPreset = .photo

                    if self.session.canAddInput(input) {
                        self.session.addInput(input)
                        self.currentInput = input
                        self.configureContinuousModes(for: initialDevice)
                    }

                    if self.session.canAddOutput(self.photoOutput) {
                        self.session.addOutput(self.photoOutput)
                    }

                    if let connection = self.photoOutput.connection(with: .video),
                       connection.isVideoOrientationSupported {
                        connection.videoOrientation = self.videoOrientation
                    }

                    self.session.commitConfiguration()

                    // Thiết lập giới hạn zoom và ống kính ban đầu (1x hoặc 0.5x đã lưu)
                    let minDisp: CGFloat
                    let maxDisp: CGFloat
                    let startDisp: CGFloat

                    if self.usesVirtualMultiCam {
                        minDisp = initialDevice.minAvailableVideoZoomFactor / self.base1xZoomFactor
                        let rawMax = min(initialDevice.maxAvailableVideoZoomFactor, initialDevice.activeFormat.videoMaxZoomFactor)
                        maxDisp = min(rawMax / self.base1xZoomFactor, Self.maxDisplayZoomCap)
                        let savedLens = UserDefaults.standard.string(forKey: Self.lensKey)
                        startDisp = (savedLens == "ultraWide" && minDisp <= 0.55) ? minDisp : 1.0
                    } else if initialDevice.deviceType == .builtInUltraWideCamera {
                        minDisp = 0.5
                        let rawMax = min(initialDevice.maxAvailableVideoZoomFactor, initialDevice.activeFormat.videoMaxZoomFactor)
                        maxDisp = min(rawMax * 0.5, Self.maxDisplayZoomCap)
                        startDisp = 0.5
                    } else {
                        minDisp = 1.0
                        let rawMax = min(initialDevice.maxAvailableVideoZoomFactor, initialDevice.activeFormat.videoMaxZoomFactor)
                        maxDisp = min(rawMax, Self.maxDisplayZoomCap)
                        startDisp = 1.0
                    }

                    let rawStart = self.rawZoomFactor(forDisplayZoom: startDisp, device: initialDevice)
                    try? initialDevice.lockForConfiguration()
                    initialDevice.videoZoomFactor = rawStart
                    initialDevice.unlockForConfiguration()

                    DispatchQueue.main.async {
                        self.minDisplayZoom = minDisp
                        self.maxDisplayZoom = max(minDisp, maxDisp)
                        self.displayZoom = startDisp
                    }

                    self.isConfigured = true
                } catch {
                    DispatchQueue.main.async { self.status = .unavailable }
                    return
                }
            }

            if !self.session.isRunning {
                self.session.startRunning()
            }

            DispatchQueue.main.async {
                self.status = .ready
            }
        }
    }

    private func configureContinuousModes(for device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            let clampedBias = min(max(exposureBias, device.minExposureTargetBias), device.maxExposureTargetBias)
            device.setExposureTargetBias(clampedBias, completionHandler: nil)

            let supportsCustomGains =
                device.isLockingWhiteBalanceWithCustomDeviceGainsSupported &&
                device.isWhiteBalanceModeSupported(.locked) &&
                device.maxWhiteBalanceGain > 1.01

            DispatchQueue.main.async {
                self.usesSoftwareKelvin = !supportsCustomGains
            }

            if let kelvin = colorTemperatureKelvin, supportsCustomGains {
                let tempAndTint = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(
                    temperature: kelvin,
                    tint: 0
                )
                let rawGains = device.deviceWhiteBalanceGains(for: tempAndTint)
                if let safeGains = Self.safeWhiteBalanceGains(rawGains, for: device) {
                    device.setWhiteBalanceModeLocked(with: safeGains, completionHandler: nil)
                }
            } else if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }
            device.unlockForConfiguration()
        } catch {
            // Keep defaults
        }
    }

    private func preferredInitialDeviceIndex() -> Int {
        let saved = UserDefaults.standard.string(forKey: Self.lensKey)
        if saved == "ultraWide",
           let idx = availableDevices.firstIndex(where: { $0.deviceType == .builtInUltraWideCamera }) {
            return idx
        }
        return 0
    }

    private func savePreferredLens(for device: AVCaptureDevice) {
        let value = device.deviceType == .builtInUltraWideCamera ? "ultraWide" : "wide"
        UserDefaults.standard.set(value, forKey: Self.lensKey)
    }

    private func friendlyLabel(for device: AVCaptureDevice) -> String {
        if device.deviceType == .builtInUltraWideCamera {
            return "Camera góc rộng (0.5x)"
        }
        return "Camera 1x"
    }
}

extension CameraService: AVCapturePhotoCaptureDelegate {
    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        let image: UIImage?
        if error == nil, let data = photo.fileDataRepresentation() {
            image = UIImage(data: data)
        } else {
            image = nil
        }

        sessionQueue.async { [weak self] in
            guard let self else { return }
            let cont = self.photoContinuation
            self.photoContinuation = nil
            cont?.resume(returning: image)
        }
    }
}
