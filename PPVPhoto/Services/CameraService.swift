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

    @Published var status: CameraStatus = .loading
    @Published var currentCameraLabel: String = "Camera 1x"
    @Published var isFlashEnabled: Bool {
        didSet { UserDefaults.standard.set(isFlashEnabled, forKey: Self.flashKey) }
    }
    private(set) var exposureBias: Float

    private let sessionQueue = DispatchQueue(label: "vn.picoplay.ppvphoto.camera.session")
    private let photoOutput = AVCapturePhotoOutput()
    private var currentInput: AVCaptureDeviceInput?
    private var availableDevices: [AVCaptureDevice] = []
    private var currentDeviceIndex: Int = 0
    private var videoOrientation: AVCaptureVideoOrientation = .portrait

    private var photoContinuation: CheckedContinuation<UIImage?, Never>?
    private var isConfigured = false

    override init() {
        self.isFlashEnabled = UserDefaults.standard.bool(forKey: Self.flashKey)
        let savedExposure = UserDefaults.standard.object(forKey: Self.exposureKey) as? Float ?? 0.0
        self.exposureBias = min(max(savedExposure, -2.5), 2.5)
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

    func switchCamera(completion: @escaping (String?) -> Void) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.availableDevices.isEmpty {
                self.discoverDevices()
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

                let label = self.friendlyLabel(for: nextDevice)
                DispatchQueue.main.async {
                    self.currentCameraLabel = label
                    completion(label)
                }
            } catch {
                DispatchQueue.main.async { completion(nil) }
            }
        }
    }

    func setExposureBias(_ bias: Float, persist: Bool) {
        let clampedInput = min(max(bias, -2.5), 2.5)
        let changed = abs(clampedInput - exposureBias) >= 0.02
        exposureBias = clampedInput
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

    private func discoverDevices() {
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
                self.discoverDevices()
                let preferredIdx = self.preferredInitialDeviceIndex()
                guard self.availableDevices.indices.contains(preferredIdx) else {
                    DispatchQueue.main.async { self.status = .unavailable }
                    return
                }
                let initialDevice = self.availableDevices[preferredIdx]

                do {
                    let input = try AVCaptureDeviceInput(device: initialDevice)
                    self.session.beginConfiguration()
                    self.session.sessionPreset = .photo

                    if self.session.canAddInput(input) {
                        self.session.addInput(input)
                        self.currentInput = input
                        self.currentDeviceIndex = preferredIdx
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
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }
            let clampedBias = min(max(exposureBias, device.minExposureTargetBias), device.maxExposureTargetBias)
            device.setExposureTargetBias(clampedBias, completionHandler: nil)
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
