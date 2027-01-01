import AVFoundation
import Combine
import CoreMotion
import PhotosUI
import SwiftUI
import UIKit

@MainActor
final class AppViewModel: ObservableObject {
    static let maxPresets = 5
    private static let fieldsKey = "ppv_fields_v2"
    private static let presetsKey = "ppv_presets_v1"
    private static let orientationKey = "ppv_photo_orientation_v1"

    let cameraService = CameraService()
    let galleryStore = GalleryStore()

    @Published var fields: OverlayFields {
        didSet { saveFields() }
    }
    @Published var presets: [SavedPreset] {
        didSet { savePresets() }
    }

    @Published var timeString: String = WatermarkEngine.currentTimeString()
    @Published var photoOrientation: PhotoOrientation {
        didSet {
            UserDefaults.standard.set(photoOrientation.rawValue, forKey: Self.orientationKey)
            cameraService.updateOrientation(photoOrientation.avCaptureOrientation)
        }
    }

    // Big Edit overlay
    @Published var activeField: FieldKey? = nil
    private var bigEditOrig: String = ""
    private var bigEditSecondaryOrig: String = ""

    // Modals
    @Published var presetModalOpen: Bool = false
    @Published var galleryOpen: Bool = false
    @Published var isGallerySelectionMode: Bool = false
    @Published var selectedIds: Set<String> = []
    @Published var editingPhoto: AlbumPhoto? = nil
    @Published var pendingPreview: PendingPreview? = nil

    // Batch Upload
    @Published var uploadBatch: [UploadBatchItem] = []
    @Published var uploadViewerIndex: Int? = nil
    @Published var isProcessingUpload: Bool = false

    // Share Sheet
    @Published var shareURLs: [URL] = []
    @Published var isShareSheetPresented: Bool = false

    // Toast
    @Published var toastMessage: String = ""
    @Published var toastVisible: Bool = false

    private var toastTask: Task<Void, Never>?
    private var clockTimer: Timer?
    private var lastMinuteBucket: Int = WatermarkEngine.currentMinuteBucket()
    private var cancellables: Set<AnyCancellable> = []
    private let shutterHaptic = UIImpactFeedbackGenerator(style: .medium)
    private let stampQueue = DispatchQueue(label: "vn.picoplay.ppvphoto.stamp", qos: .userInitiated)
    private let motionManager = CMMotionManager()
    private let motionQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "vn.picoplay.ppvphoto.motion"
        q.maxConcurrentOperationCount = 1
        return q
    }()

    init() {
        self.fields = Self.loadFields()
        self.presets = Self.loadPresets()
        let savedOrient = UserDefaults.standard.string(forKey: Self.orientationKey)
            .flatMap(PhotoOrientation.init(rawValue:)) ?? .portrait
        self.photoOrientation = savedOrient
        cameraService.updateOrientation(savedOrient.avCaptureOrientation)
        cameraService.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        galleryStore.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        shutterHaptic.prepare()
        startClockTimer()
        startOrientationMonitoring()
    }

    deinit {
        clockTimer?.invalidate()
        motionManager.stopAccelerometerUpdates()
    }

    // MARK: - Clock

    func syncClockIfNeeded() {
        let bucket = WatermarkEngine.currentMinuteBucket()
        guard bucket != lastMinuteBucket else { return }
        lastMinuteBucket = bucket
        let next = WatermarkEngine.currentTimeString()
        if next != timeString {
            timeString = next
        }
    }

    private func startClockTimer() {
        clockTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncClockIfNeeded()
            }
        }
        clockTimer?.tolerance = 0.25
    }

    // MARK: - Persistence

    private static func loadFields() -> OverlayFields {
        guard let data = UserDefaults.standard.data(forKey: fieldsKey),
              let decoded = try? JSONDecoder().decode(OverlayFields.self, from: data) else {
            return OverlayFields()
        }
        return decoded
    }

    private func saveFields() {
        if let data = try? JSONEncoder().encode(fields) {
            UserDefaults.standard.set(data, forKey: Self.fieldsKey)
        }
    }

    private static func loadPresets() -> [SavedPreset] {
        guard let data = UserDefaults.standard.data(forKey: presetsKey),
              let decoded = try? JSONDecoder().decode([SavedPreset].self, from: data) else {
            return []
        }
        return Array(decoded.prefix(maxPresets))
    }

    private func savePresets() {
        if let data = try? JSONEncoder().encode(presets) {
            UserDefaults.standard.set(data, forKey: Self.presetsKey)
        }
    }

    // MARK: - Toast

    func showToast(_ message: String, durationSeconds: Double = 1.8) {
        toastMessage = message
        withAnimation(.easeOut(duration: 0.2)) {
            toastVisible = true
        }
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(durationSeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeIn(duration: 0.2)) {
                    self?.toastVisible = false
                }
            }
        }
    }

    func hideToast() {
        toastTask?.cancel()
        withAnimation(.easeIn(duration: 0.15)) {
            toastVisible = false
        }
    }

    // MARK: - Orientation (dùng CoreMotion để tự xoay ảnh kể cả khi iOS bật Khoá xoay)

    func startOrientationMonitoring() {
        guard motionManager.isAccelerometerAvailable, !motionManager.isAccelerometerActive else { return }
        motionManager.accelerometerUpdateInterval = 0.2
        var lastDetected: PhotoOrientation? = photoOrientation
        motionManager.startAccelerometerUpdates(to: motionQueue) { [weak self] data, _ in
            guard let data else { return }
            let ax = data.acceleration.x
            let ay = data.acceleration.y
            let az = data.acceleration.z

            // Bỏ qua khi máy đặt gần như nằm ngang mặt bàn / hướng thẳng lên trời
            guard abs(az) < 0.82 else { return }

            let detected: PhotoOrientation?
            if ax <= -0.65 && abs(ay) < 0.45 {
                detected = .landscapeLeft
            } else if ax >= 0.65 && abs(ay) < 0.45 {
                detected = .landscapeRight
            } else if ay <= -0.65 && abs(ax) < 0.45 {
                detected = .portrait
            } else {
                detected = nil
            }

            guard let next = detected, next != lastDetected else { return }
            lastDetected = next
            Task { @MainActor [weak self] in
                guard let self, self.photoOrientation != next else { return }
                self.photoOrientation = next
            }
        }
    }

    func stopOrientationMonitoring() {
        if motionManager.isAccelerometerActive {
            motionManager.stopAccelerometerUpdates()
        }
    }

    // MARK: - Camera Actions

    func toggleFlash() {
        cameraService.isFlashEnabled.toggle()
        showToast(cameraService.isFlashEnabled ? "Flash: Bật ⚡" : "Flash: Tắt", durationSeconds: 1.2)
    }

    func switchCamera() {
        cameraService.switchCamera { [weak self] label in
            guard let self else { return }
            if let label {
                self.showToast(label)
            } else {
                self.showToast("Thiết bị không có camera góc rộng")
            }
        }
    }

    func capturePhoto() {
        guard cameraService.status == .ready else {
            showToast("Camera chưa sẵn sàng")
            return
        }

        shutterHaptic.impactOccurred()
        shutterHaptic.prepare()

        syncClockIfNeeded()
        let currentFields = fields
        let currentTime = timeString
        let targetAspect = photoOrientation.targetAspect
        let softwareKelvin: Float? = cameraService.usesSoftwareKelvin ? cameraService.colorTemperatureKelvin : nil
        let queue = stampQueue

        Task {
            guard let rawData = await cameraService.capturePhotoData() else {
                showToast("Camera chưa sẵn sàng")
                return
            }

            let stamped: (thumbnail: UIImage, jpegData: Data)? = await withCheckedContinuation { continuation in
                queue.async {
                    let result = WatermarkEngine.stampCameraData(
                        rawData,
                        targetAspect: targetAspect,
                        fields: currentFields,
                        timeString: currentTime,
                        softwareKelvin: softwareKelvin
                    )
                    continuation.resume(returning: result)
                }
            }

            guard let result = stamped else {
                showToast("Không lưu được ảnh")
                return
            }

            // Cập nhật ngay ảnh nhỏ góc trái sau khi chụp xong để phản hồi tức thì khi chụp liên tiếp
            galleryStore.updateOptimisticThumbnail(result.thumbnail)

            let savedToAlbum = await galleryStore.saveToPhotosLibrary(jpegDataList: [result.jpegData])
            if !savedToAlbum {
                galleryStore.refreshAlbum()
                showToast("Vui lòng cho phép quyền Lưu ảnh trong Cài đặt", durationSeconds: 1.8)
            }
        }
    }

    // MARK: - Fields & Mode

    func toggleMode() {
        activeField = nil
        withAnimation(.spring(response: 0.38, dampingFraction: 0.85)) {
            fields.mode = fields.mode.toggled
        }
    }

    func openBigEdit(for key: FieldKey) {
        bigEditOrig = fields[key]
        bigEditSecondaryOrig = key == .containerNo ? fields.sealNo : ""
        withAnimation(.easeOut(duration: 0.18)) {
            activeField = key
        }
    }

    func cancelBigEdit() {
        if let key = activeField {
            if key == .containerNo {
                fields.containerNo = bigEditOrig
                fields.sealNo = bigEditSecondaryOrig
            } else {
                fields[key] = bigEditOrig
            }
        }
        withAnimation(.easeIn(duration: 0.15)) {
            activeField = nil
        }
    }

    func confirmBigEdit() {
        withAnimation(.easeIn(duration: 0.15)) {
            activeField = nil
        }
    }

    func clearField(_ key: FieldKey) {
        if key == .containerNo {
            fields.containerNo = ""
            fields.sealNo = ""
        } else {
            fields[key] = ""
        }
    }

    // MARK: - Presets

    func savePreset(name: String) {
        guard presets.count < Self.maxPresets else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let preset = SavedPreset(
            id: "p_\(Int(Date().timeIntervalSince1970 * 1000))_\(UUID().uuidString.prefix(4))",
            name: trimmed,
            fields: fields
        )
        presets.append(preset)
        presetModalOpen = false
        showToast("Đã lưu cấu hình \"\(trimmed)\" ✓")
    }

    func loadPreset(_ preset: SavedPreset) {
        activeField = nil
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            fields = preset.fields
        }
        presetModalOpen = false
        showToast("Đã tải \"\(preset.name)\"")
    }

    func deletePreset(id: String) {
        presets.removeAll { $0.id == id }
        showToast("Đã xoá cấu hình")
    }

    // MARK: - Upload from Photos Library

    func handlePickedPhotos(_ pickerItems: [PhotosPickerItem]) {
        guard !pickerItems.isEmpty, !isProcessingUpload else { return }

        var list = pickerItems
        if list.count > GalleryStore.maxItems {
            showToast("Chỉ xử lý tối đa \(GalleryStore.maxItems) ảnh mỗi lần")
            list = Array(list.prefix(GalleryStore.maxItems))
        }

        isProcessingUpload = true
        syncClockIfNeeded()
        let currentFields = fields
        let currentTime = timeString
        let queue = stampQueue

        Task {
            defer { isProcessingUpload = false }

            if list.count == 1 {
                guard let data = try? await list[0].loadTransferable(type: Data.self) else {
                    showToast("Không mở được ảnh này")
                    return
                }
                let stamped: (image: UIImage, jpegData: Data)? = await withCheckedContinuation { continuation in
                    queue.async {
                        let result = WatermarkEngine.stampUploadedData(data, fields: currentFields, timeString: currentTime)
                        continuation.resume(returning: result)
                    }
                }

                guard let result = stamped else {
                    showToast("Không mở được ảnh này")
                    return
                }
                pendingPreview = PendingPreview(jpegData: result.jpegData, image: result.image, savedToAlbum: false)
                return
            }

            var stampedItems: [UploadBatchItem] = []
            stampedItems.reserveCapacity(list.count)
            for (idx, item) in list.enumerated() {
                showToast("Đang xử lý ảnh \(idx + 1)/\(list.count)…", durationSeconds: 60)
                guard let data = try? await item.loadTransferable(type: Data.self) else {
                    continue
                }
                let stamped: (image: UIImage, jpegData: Data)? = await withCheckedContinuation { continuation in
                    queue.async {
                        let result = WatermarkEngine.stampUploadedData(data, fields: currentFields, timeString: currentTime)
                        continuation.resume(returning: result)
                    }
                }
                if let result = stamped {
                    stampedItems.append(
                        UploadBatchItem(
                            id: "u_\(Int(Date().timeIntervalSince1970 * 1000))_\(idx)",
                            jpegData: result.jpegData,
                            image: result.image
                        )
                    )
                }
            }
            hideToast()

            if stampedItems.isEmpty {
                showToast("Không mở được ảnh này")
                return
            }
            if stampedItems.count < list.count {
                showToast("Một số ảnh không mở được")
            }
            uploadBatch = stampedItems
        }
    }

    // MARK: - Single Preview Modal Actions

    func savePendingPreview() {
        guard let preview = pendingPreview else { return }
        let jpeg = preview.jpegData
        let alreadySaved = preview.savedToAlbum
        pendingPreview = nil
        Task {
            if alreadySaved {
                showToast("Đã lưu vào album PPV-Photo ✓")
                return
            }
            let ok = await galleryStore.saveToPhotosLibrary(jpegDataList: [jpeg])
            showToast(ok ? "Đã lưu vào album PPV-Photo ✓" : "Vui lòng cho phép quyền Lưu ảnh trong Cài đặt")
        }
    }

    func sharePendingPreview() {
        guard var preview = pendingPreview else { return }
        let jpeg = preview.jpegData
        if !preview.savedToAlbum {
            preview.savedToAlbum = true
            pendingPreview = preview
            Task {
                _ = await galleryStore.saveToPhotosLibrary(jpegDataList: [jpeg])
            }
        }
        let urls = galleryStore.prepareShareURLs(from: [jpeg])
        guard !urls.isEmpty else { return }
        shareURLs = urls
        isShareSheetPresented = true
    }

    // MARK: - Batch Upload Review Actions

    func removeUploadBatchItem(at index: Int) {
        guard uploadBatch.indices.contains(index) else { return }
        uploadBatch.remove(at: index)
        if uploadBatch.isEmpty {
            uploadViewerIndex = nil
        } else if let current = uploadViewerIndex {
            uploadViewerIndex = min(current, uploadBatch.count - 1)
        }
    }

    func confirmUploadBatch() {
        guard !uploadBatch.isEmpty else { return }
        let jpegs = uploadBatch.map(\.jpegData)
        uploadBatch = []
        uploadViewerIndex = nil

        Task {
            let ok = await galleryStore.saveToPhotosLibrary(jpegDataList: jpegs)
            showToast(
                ok ? "Đã lưu \(jpegs.count) ảnh vào album PPV-Photo ✓" : "Vui lòng cho phép quyền Lưu ảnh trong Cài đặt"
            )
        }
    }

    func shareUploadBatch() {
        guard !uploadBatch.isEmpty else { return }
        let jpegs = uploadBatch.map(\.jpegData)
        uploadBatch = []
        uploadViewerIndex = nil

        Task {
            _ = await galleryStore.saveToPhotosLibrary(jpegDataList: jpegs)
        }
        let urls = galleryStore.prepareShareURLs(from: jpegs)
        guard !urls.isEmpty else { return }
        shareURLs = urls
        isShareSheetPresented = true
    }

    func discardUploadBatch() {
        uploadBatch = []
        uploadViewerIndex = nil
    }

    // MARK: - Gallery Actions

    func openGallery() {
        selectedIds = []
        isGallerySelectionMode = false
        editingPhoto = nil
        galleryOpen = true

        Task {
            if galleryStore.authorizationStatus == .notDetermined {
                await galleryStore.requestAuthorizationAndRefresh()
            } else {
                galleryStore.refreshAlbum()
            }
        }
    }

    func closeGallery() {
        selectedIds = []
        isGallerySelectionMode = false
        editingPhoto = nil
        galleryOpen = false
    }

    func switchGallerySource(_ source: GallerySource) {
        selectedIds = []
        galleryStore.setSource(source)
    }

    func toggleGallerySelectionMode() {
        if isGallerySelectionMode {
            isGallerySelectionMode = false
            selectedIds = []
        } else {
            isGallerySelectionMode = true
        }
    }

    func toggleSelect(_ id: String) {
        if selectedIds.contains(id) {
            selectedIds.remove(id)
        } else {
            selectedIds.insert(id)
        }
    }

    func toggleSelectAll() {
        guard !galleryStore.items.isEmpty else { return }
        if selectedIds.count == galleryStore.items.count {
            selectedIds = []
        } else {
            isGallerySelectionMode = true
            selectedIds = Set(galleryStore.items.map(\.id))
        }
    }

    func deleteGalleryItems(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        let targets = galleryStore.items.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return }

        Task {
            let ok = await galleryStore.deleteAssets(targets)
            if ok {
                selectedIds.subtract(ids)
                if let editing = editingPhoto, ids.contains(editing.id) {
                    editingPhoto = nil
                }
                if galleryStore.items.isEmpty {
                    isGallerySelectionMode = false
                }
                showToast("Đã xoá \(targets.count) ảnh")
            }
        }
    }

    func presentShare(for targetPhotos: [AlbumPhoto]) {
        guard !targetPhotos.isEmpty else { return }
        Task {
            let urls = await galleryStore.prepareShareURLs(for: targetPhotos)
            guard !urls.isEmpty else { return }
            shareURLs = urls
            isShareSheetPresented = true
        }
    }
}
