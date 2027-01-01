import AVFoundation
import Foundation
import UIKit

enum CameraStatus: Equatable {
    case loading
    case ready
    case permissionDenied
    case unavailable

    var message: String? {
        switch self {
        case .loading: return "Đang khởi động camera..."
        case .ready: return nil
        case .permissionDenied: return "Vui lòng cấp quyền Camera trong Cài đặt để chụp ảnh"
        case .unavailable: return "Không tìm thấy camera trên thiết bị"
        }
    }
}

final class CameraService: NSObject, ObservableObject {
    static let minKelvin: Float = 2500
    static let maxKelvin: Float = 8500

    private static let exposureBiasKey = "ppv_exposure_bias_v1"
    private static let kelvinKey = "ppv_kelvin_v1"

    let session = AVCaptureSession()

    @Published private(set) var status: CameraStatus = .loading
    @Published var isFlashEnabled: Bool = false
    @Published private(set) var displayZoom: CGFloat = 1.0
    @Published private(set) var minDisplayZoom: CGFloat = 1.0
    @Published private(set) var maxDisplayZoom: CGFloat = 5.0
    @Published private(set) var exposureBias: Float = 0.0
    @Published private(set) var colorTemperatureKelvin: Float? = nil
    @Published private(set) var usesSoftwareKelvin: Bool = false
    @Published private(set) var isRecording: Bool = false

    private let sessionQueue = DispatchQueue(label: "vn.picoplay.ppvphoto.camera.session", qos: .userInteractive)
    private let photoOutput = AVCapturePhotoOutput()
    private let movieOutput = AVCaptureMovieFileOutput()

    private var currentInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var currentDevice: AVCaptureDevice?
    private var isConfigured: Bool = false
    private var hasUltraWide: Bool = false
    private var videoOrientation: AVCaptureVideoOrientation = .portrait

    /// Hỗ trợ chụp liên tiếp nhiều tấm cùng lúc: mỗi lệnh chụp có uniqueID riêng, không bao giờ huỷ/rớt ảnh trước.
    private var photoContinuations: [Int64: CheckedContinuation<Data?, Never>] = [:]
    private let continuationsLock = NSLock()
    private var videoRecordingCompletion: ((URL?) -> Void)?

    override init() {
        super.init()
        let savedBias = UserDefaults.standard.float(forKey: Self.exposureBiasKey)
        self.exposureBias = min(max(savedBias, -2.5), 2.5)
        if UserDefaults.standard.object(forKey: Self.kelvinKey) != nil {
            let savedK = UserDefaults.standard.float(forKey: Self.kelvinKey)
            if savedK >= Self.minKelvin && savedK <= Self.maxKelvin {
                self.colorTemperatureKelvin = savedK
            }
        }
        // Khởi động sớm camera ngay khi init nếu đã có quyền để mở app nhanh nhất
        if AVCaptureDevice.authorizationStatus(for: .video) == .authorized {
            configureAndStart()
        }
    }

    // MARK: - Session Lifecycle

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndStart()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self else { return }
                if granted {
                    self.configureAndStart()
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
            if self.movieOutput.isRecording {
                self.movieOutput.stopRecording()
            }
            self.setTorchLocked(false)
            guard self.session.isRunning else { return }
            self.session.stopRunning()
        }
    }

    private func configureAndStart() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.isConfigured {
                self.configureSession()
            }
            guard self.isConfigured else { return }
            if !self.session.isRunning {
                self.session.startRunning()
            }
            DispatchQueue.main.async {
                if self.status != .ready {
                    self.status = .ready
                }
            }
        }
    }

    private func configureSession() {
        session.beginConfiguration()
        session.sessionPreset = .photo

        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera],
            mediaType: .video,
            position: .back
        )
        guard let device = discovery.devices.first ?? AVCaptureDevice.default(for: .video) else {
            session.commitConfiguration()
            DispatchQueue.main.async {
                self.status = .unavailable
            }
            return
        }

        do {
            let input = try AVCaptureDeviceInput(device: device)
            if session.canAddInput(input) {
                session.addInput(input)
                currentInput = input
                currentDevice = device
            }
        } catch {
            session.commitConfiguration()
            DispatchQueue.main.async {
                self.status = .unavailable
            }
            return
        }

        if session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
            photoOutput.isHighResolutionCaptureEnabled = true
            // Ưu tiên tốc độ phản hồi chụp nhanh liên tiếp mà vẫn giữ độ nét cao
            photoOutput.maxPhotoQualityPrioritization = .balanced
        }

        if session.canAddOutput(movieOutput) {
            session.addOutput(movieOutput)
        }

        session.commitConfiguration()
        isConfigured = true

        configureDeviceCapabilities(for: device)
        applyStoredExposureAndKelvin(to: device)
    }

    private func configureDeviceCapabilities(for device: AVCaptureDevice) {
        let virtualHasUltraWide =
            device.deviceType == .builtInTripleCamera ||
            device.deviceType == .builtInDualWideCamera
        let separateUltraWide = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) != nil
        hasUltraWide = virtualHasUltraWide || separateUltraWide

        let minZoom: CGFloat = hasUltraWide ? 0.5 : 1.0
        let maxZoom: CGFloat = min(5.0, max(2.0, device.activeFormat.videoMaxZoomFactor))
        let supportsHardwareWB = device.isLockingWhiteBalanceWithCustomDeviceGainsSupported

        if virtualHasUltraWide {
            let baseFactor = device.virtualDeviceSwitchOverVideoZoomFactors.first?.doubleValue ?? 2.0
            try? device.lockForConfiguration()
            device.videoZoomFactor = CGFloat(baseFactor)
            device.unlockForConfiguration()
        }

        DispatchQueue.main.async {
            self.minDisplayZoom = minZoom
            self.maxDisplayZoom = maxZoom
            self.displayZoom = 1.0
            self.usesSoftwareKelvin = !supportsHardwareWB
        }
    }

    private func applyStoredExposureAndKelvin(to device: AVCaptureDevice) {
        applyExposure(exposureBias, to: device)
        applyKelvin(colorTemperatureKelvin, to: device)
    }

    // MARK: - Orientation

    func updateOrientation(_ orientation: AVCaptureVideoOrientation) {
        sessionQueue.async { [weak self] in
            self?.videoOrientation = orientation
        }
    }

    // MARK: - Focus

    func focus(at devicePoint: CGPoint) {
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported {
                    device.focusPointOfInterest = devicePoint
                    if device.isFocusModeSupported(.autoFocus) {
                        device.focusMode = .autoFocus
                    } else if device.isFocusModeSupported(.continuousAutoFocus) {
                        device.focusMode = .continuousAutoFocus
                    }
                }
                if device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = devicePoint
                    if device.isExposureModeSupported(.continuousAutoExposure) {
                        device.exposureMode = .continuousAutoExposure
                    }
                }
                device.unlockForConfiguration()
            } catch {
                // Ignore transient configuration lock error
            }
        }
    }

    // MARK: - Zoom & Lens Switching

    func setDisplayZoom(_ zoom: CGFloat) {
        let clamped = min(max(zoom, minDisplayZoom), maxDisplayZoom)
        if abs(displayZoom - clamped) >= 0.005 {
            DispatchQueue.main.async {
                self.displayZoom = clamped
            }
        }

        sessionQueue.async { [weak self] in
            guard let self, let device = self.currentDevice else { return }
            let virtualHasUltraWide =
                device.deviceType == .builtInTripleCamera ||
                device.deviceType == .builtInDualWideCamera

            if virtualHasUltraWide {
                let switchFactor = CGFloat(device.virtualDeviceSwitchOverVideoZoomFactors.first?.doubleValue ?? 2.0)
                let hardwareZoom = max(
                    device.minAvailableVideoZoomFactor,
                    min(clamped * switchFactor, device.activeFormat.videoMaxZoomFactor)
                )
                try? device.lockForConfiguration()
                device.videoZoomFactor = hardwareZoom
                device.unlockForConfiguration()
            } else {
                let hardwareZoom = max(
                    device.minAvailableVideoZoomFactor,
                    min(max(1.0, clamped), device.activeFormat.videoMaxZoomFactor)
                )
                try? device.lockForConfiguration()
                device.videoZoomFactor = hardwareZoom
                device.unlockForConfiguration()
            }
        }
    }

    func switchCamera(completion: @escaping (String?) -> Void) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard self.hasUltraWide else {
                DispatchQueue.main.async { completion(nil) }
                return
            }

            let targetZoom: CGFloat = self.displayZoom < 0.75 ? 1.0 : 0.5
            let label = targetZoom < 0.75 ? "Ống kính góc rộng 0.5x" : "Ống kính tiêu chuẩn 1x"

            if let device = self.currentDevice,
               (device.deviceType == .builtInTripleCamera || device.deviceType == .builtInDualWideCamera) {
                self.setDisplayZoom(targetZoom)
                DispatchQueue.main.async { completion(label) }
                return
            }

            let desiredType: AVCaptureDevice.DeviceType = targetZoom < 0.75
                ? .builtInUltraWideCamera
                : .builtInWideAngleCamera

            guard let newDevice = AVCaptureDevice.default(desiredType, for: .video, position: .back),
                  let newInput = try? AVCaptureDeviceInput(device: newDevice) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }

            self.session.beginConfiguration()
            if let oldInput = self.currentInput {
                self.session.removeInput(oldInput)
            }
            if self.session.canAddInput(newInput) {
                self.session.addInput(newInput)
                self.currentInput = newInput
                self.currentDevice = newDevice
            }
            self.session.commitConfiguration()

            self.applyStoredExposureAndKelvin(to: newDevice)
            DispatchQueue.main.async {
                self.displayZoom = targetZoom
                completion(label)
            }
        }
    }

    // MARK: - Exposure Bias & White Balance (Kelvin)

    func setExposureBias(_ bias: Float, persist: Bool) {
        let clamped = min(max(bias, -2.5), 2.5)
        DispatchQueue.main.async {
            self.exposureBias = clamped
        }
        if persist {
            UserDefaults.standard.set(clamped, forKey: Self.exposureBiasKey)
        }
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else { return }
            self?.applyExposure(clamped, to: device)
        }
    }

    private func applyExposure(_ bias: Float, to device: AVCaptureDevice) {
        let clamped = min(max(bias, device.minExposureTargetBias), device.maxExposureTargetBias)
        do {
            try device.lockForConfiguration()
            device.setExposureTargetBias(clamped, completionHandler: nil)
            device.unlockForConfiguration()
        } catch {
            // Ignore
        }
    }

    func setColorTemperature(_ kelvin: Float?, persist: Bool) {
        let clamped = kelvin.map { min(max($0, Self.minKelvin), Self.maxKelvin) }
        DispatchQueue.main.async {
            self.colorTemperatureKelvin = clamped
        }
        if persist {
            if let clamped {
                UserDefaults.standard.set(clamped, forKey: Self.kelvinKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.kelvinKey)
            }
        }
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else { return }
            self?.applyKelvin(clamped, to: device)
        }
    }

    private func applyKelvin(_ kelvin: Float?, to device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            if let kelvin {
                if device.isLockingWhiteBalanceWithCustomDeviceGainsSupported {
                    let tempAndTint = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(
                        temperature: kelvin,
                        tint: 0
                    )
                    var gains = device.deviceWhiteBalanceGains(for: tempAndTint)
                    let maxGain = device.maxWhiteBalanceGain
                    gains.redGain = min(max(gains.redGain, 1.0), maxGain)
                    gains.greenGain = min(max(gains.greenGain, 1.0), maxGain)
                    gains.blueGain = min(max(gains.blueGain, 1.0), maxGain)
                    device.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
                }
            } else if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }
            device.unlockForConfiguration()
        } catch {
            // Ignore
        }
    }

    // MARK: - Rapid-Fire Photo Capture (trả về Data gốc, hỗ trợ bấm chụp liên tiếp không rớt tấm)

    func capturePhotoData() async -> Data? {
        await withCheckedContinuation { continuation in
            sessionQueue.async { [weak self] in
                guard let self, self.session.isRunning else {
                    continuation.resume(returning: nil)
                    return
                }

                if let connection = self.photoOutput.connection(with: .video),
                   connection.isVideoOrientationSupported {
                    connection.videoOrientation = self.videoOrientation
                }

                let settings = AVCapturePhotoSettings()
                settings.photoQualityPrioritization = .balanced
                if let device = self.currentDevice, device.hasFlash {
                    settings.flashMode = self.isFlashEnabled ? .on : .off
                } else {
                    settings.flashMode = .off
                }

                let reqId = settings.uniqueID
                self.continuationsLock.lock()
                self.photoContinuations[reqId] = continuation
                self.continuationsLock.unlock()

                self.photoOutput.capturePhoto(with: settings, delegate: self)
            }
        }
    }

    func capturePhoto() async -> UIImage? {
        guard let data = await capturePhotoData() else { return nil }
        return UIImage(data: data)
    }

    // MARK: - Video Recording (AVCaptureMovieFileOutput + Audio + Torch)

    /// Chỉ xin quyền micro và gắn audio input khi người dùng chuyển sang chế độ quay video để không làm chậm lúc mở app.
    func prepareAudioForVideo() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            attachAudioInputIfNeeded()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                if granted {
                    self?.attachAudioInputIfNeeded()
                }
            }
        default:
            break
        }
    }

    private func attachAudioInputIfNeeded() {
        sessionQueue.async { [weak self] in
            guard let self, self.isConfigured, self.audioInput == nil else { return }
            guard let mic = AVCaptureDevice.default(for: .audio),
                  let input = try? AVCaptureDeviceInput(device: mic) else {
                return
            }
            self.session.beginConfiguration()
            if self.session.canAddInput(input) {
                self.session.addInput(input)
                self.audioInput = input
            }
            self.session.commitConfiguration()
        }
    }

    func updateTorchIfRecording() {
        let enabled = isFlashEnabled
        sessionQueue.async { [weak self] in
            guard let self, self.movieOutput.isRecording else { return }
            self.setTorchLocked(enabled)
        }
    }

    private func setTorchLocked(_ enabled: Bool) {
        guard let device = currentDevice, device.hasTorch else { return }
        do {
            try device.lockForConfiguration()
            if enabled && device.isTorchModeSupported(.on) {
                device.torchMode = .on
            } else if device.isTorchModeSupported(.off) {
                device.torchMode = .off
            }
            device.unlockForConfiguration()
        } catch {
            // Ignore transient torch lock error
        }
    }

    func startVideoRecording(onFinished: @escaping (URL?) -> Void) {
        let useTorch = isFlashEnabled
        prepareAudioForVideo()

        sessionQueue.async { [weak self] in
            guard let self, self.session.isRunning, !self.movieOutput.isRecording else {
                DispatchQueue.main.async { onFinished(nil) }
                return
            }

            if let connection = self.movieOutput.connection(with: .video) {
                if connection.isVideoOrientationSupported {
                    connection.videoOrientation = self.videoOrientation
                }
                if connection.isVideoStabilizationSupported {
                    connection.preferredVideoStabilizationMode = .auto
                }
            }

            if useTorch {
                self.setTorchLocked(true)
            }

            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("ppv_raw_\(UUID().uuidString).mov")
            try? FileManager.default.removeItem(at: tempURL)

            self.continuationsLock.lock()
            self.videoRecordingCompletion = onFinished
            self.continuationsLock.unlock()
            self.movieOutput.startRecording(to: tempURL, recordingDelegate: self)
        }
    }

    func stopVideoRecording() {
        sessionQueue.async { [weak self] in
            guard let self, self.movieOutput.isRecording else { return }
            self.movieOutput.stopRecording()
        }
    }
}

extension CameraService: AVCapturePhotoCaptureDelegate {
    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        let reqId = photo.resolvedSettings.uniqueID
        continuationsLock.lock()
        let cont = photoContinuations.removeValue(forKey: reqId)
        continuationsLock.unlock()

        guard error == nil, let data = photo.fileDataRepresentation() else {
            cont?.resume(returning: nil)
            return
        }
        cont?.resume(returning: data)
    }
}

extension CameraService: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(
        _ output: AVCaptureFileOutput,
        didStartRecordingTo fileURL: URL,
        from connections: [AVCaptureConnection]
    ) {
        DispatchQueue.main.async {
            self.isRecording = true
        }
    }

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        sessionQueue.async { [weak self] in
            self?.setTorchLocked(false)
        }

        let finishedOK: Bool
        if let nsErr = error as NSError? {
            finishedOK = (nsErr.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) ?? false
        } else {
            finishedOK = true
        }

        continuationsLock.lock()
        let completion = videoRecordingCompletion
        videoRecordingCompletion = nil
        continuationsLock.unlock()

        DispatchQueue.main.async {
            self.isRecording = false
            completion?(finishedOK ? outputFileURL : nil)
        }
    }
}
