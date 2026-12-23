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

    @Published var status: CameraStatus = .loading
    @Published var currentCameraLabel: String = ""

    private let sessionQueue = DispatchQueue(label: "vn.picoplay.ppvphoto.camera.session")
    private let photoOutput = AVCapturePhotoOutput()
    private var currentInput: AVCaptureDeviceInput?
    private var availableDevices: [AVCaptureDevice] = []
    private var currentDeviceIndex: Int = 0
    private var videoOrientation: AVCaptureVideoOrientation = .portrait

    private var photoContinuation: CheckedContinuation<UIImage?, Never>?
    private var isConfigured = false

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
                settings.flashMode = .off
                self.photoOutput.capturePhoto(with: settings, delegate: self)
            }
        }
    }

    // MARK: - Private Setup

    private func discoverDevices() {
        var found: [AVCaptureDevice] = []
        let types: [AVCaptureDevice.DeviceType] = [
            .builtInWideAngleCamera,
            .builtInUltraWideCamera
        ]
        let backDiscovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: types,
            mediaType: .video,
            position: .back
        )
        found.append(contentsOf: backDiscovery.devices)

        let frontDiscovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera],
            mediaType: .video,
            position: .front
        )
        found.append(contentsOf: frontDiscovery.devices)
        self.availableDevices = found
    }

    private func configureAndRun() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.isConfigured {
                self.discoverDevices()
                guard let initialDevice = self.availableDevices.first else {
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
                        self.currentDeviceIndex = 0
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
            device.unlockForConfiguration()
        } catch {
            // Keep defaults
        }
    }

    private func friendlyLabel(for device: AVCaptureDevice) -> String {
        if device.position == .front {
            return "Camera trước"
        }
        if device.deviceType == .builtInUltraWideCamera {
            return "Camera sau (0.5x)"
        }
        return "Camera sau (1x)"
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
