import AVFoundation
import Combine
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
    @Published var selectedIds: Set<String> = []
    @Published var lightboxItem: GalleryItem? = nil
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
    private var cancellables: Set<AnyCancellable> = []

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
        startClockTimer()
        startOrientationMonitoring()
    }

    deinit {
        clockTimer?.invalidate()
        Task { @MainActor in
            UIDevice.current.endGeneratingDeviceOrientationNotifications()
        }
    }

    // MARK: - Clock

    private func startClockTimer() {
        clockTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let next = WatermarkEngine.currentTimeString()
                if next != self.timeString {
                    self.timeString = next
                }
            }
        }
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

    // MARK: - Orientation (chỉ xoay chữ + logo + hướng ảnh, giữ UI cố định dọc)

    private func startOrientationMonitoring() {
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.handleDeviceOrientationChange()
            }
            .store(in: &cancellables)
    }

    private func handleDeviceOrientationChange() {
        switch UIDevice.current.orientation {
        case .portrait:
            photoOrientation = .portrait
        case .landscapeLeft:
            photoOrientation = .landscapeLeft
        case .landscapeRight:
            photoOrientation = .landscapeRight
        default:
            break
        }
    }

    func toggleOrientation() {
        if photoOrientation.isLandscape {
            photoOrientation = .portrait
        } else {
            photoOrientation = .landscapeLeft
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

        let impact = UIImpactFeedbackGenerator(style: .medium)
        impact.impactOccurred()

        let currentFields = fields
        let currentTime = WatermarkEngine.currentTimeString()
        let targetAspect = photoOrientation.targetAspect

        Task {
            guard let rawImage = await cameraService.capturePhoto() else {
                showToast("Camera chưa sẵn sàng")
                return
            }

            let stamped = await Task.detached(priority: .userInitiated) {
                WatermarkEngine.stampCameraImage(
                    rawImage,
                    targetAspect: targetAspect,
                    fields: currentFields,
                    timeString: currentTime
                )
            }.value

            guard let result = stamped else {
                showToast("Không lưu được ảnh")
                return
            }

            galleryStore.addPhoto(jpegData: result.jpegData)
            let savedToAlbum = await galleryStore.saveToPhotosLibrary(jpegDataList: [result.jpegData])
            showToast(
                savedToAlbum ? "Đã lưu vào album PPV-Photo ✓" : "Đã lưu ảnh ✓",
                durationSeconds: 1.3
            )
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
        let currentFields = fields
        let currentTime = WatermarkEngine.currentTimeString()

        Task {
            defer { isProcessingUpload = false }

            if list.count == 1 {
                guard let data = try? await list[0].loadTransferable(type: Data.self),
                      let rawImage = UIImage(data: data) else {
                    showToast("Không mở được ảnh này")
                    return
                }
                let stamped = await Task.detached(priority: .userInitiated) {
                    WatermarkEngine.stampUploadedImage(rawImage, fields: currentFields, timeString: currentTime)
                }.value

                guard let result = stamped else {
                    showToast("Không mở được ảnh này")
                    return
                }
                pendingPreview = PendingPreview(jpegData: result.jpegData, image: result.image, savedItem: nil)
                return
            }

            var stampedItems: [UploadBatchItem] = []
            for (idx, item) in list.enumerated() {
                showToast("Đang xử lý ảnh \(idx + 1)/\(list.count)…", durationSeconds: 60)
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let rawImage = UIImage(data: data) else {
                    continue
                }
                let stamped = await Task.detached(priority: .userInitiated) {
                    WatermarkEngine.stampUploadedImage(rawImage, fields: currentFields, timeString: currentTime)
                }.value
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
        guard var preview = pendingPreview else { return }
        if preview.savedItem == nil {
            preview.savedItem = galleryStore.addPhoto(jpegData: preview.jpegData)
        }
        let jpeg = preview.jpegData
        pendingPreview = nil
        Task {
            let ok = await galleryStore.saveToPhotosLibrary(jpegDataList: [jpeg])
            showToast(ok ? "Đã lưu ảnh về máy ✓" : "Đã lưu vào Ảnh đã chụp ✓")
        }
    }

    func sharePendingPreview() {
        guard var preview = pendingPreview else { return }
        let item: GalleryItem
        if let existing = preview.savedItem {
            item = existing
        } else {
            let added = galleryStore.addPhoto(jpegData: preview.jpegData)
            preview.savedItem = added
            pendingPreview = preview
            item = added
        }
        presentShare(for: [item])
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
        let itemsToSave = uploadBatch
        let saved = itemsToSave.map { galleryStore.addPhoto(jpegData: $0.jpegData) }
        uploadBatch = []
        uploadViewerIndex = nil

        let jpegs = itemsToSave.map(\.jpegData)
        Task {
            _ = await galleryStore.saveToPhotosLibrary(jpegDataList: jpegs)
            showToast("Đã thêm \(saved.count) ảnh vào thư viện ✓")
        }
    }

    func shareUploadBatch() {
        guard !uploadBatch.isEmpty else { return }
        let saved = uploadBatch.map { galleryStore.addPhoto(jpegData: $0.jpegData) }
        uploadBatch = []
        uploadViewerIndex = nil
        presentShare(for: saved)
    }

    func discardUploadBatch() {
        uploadBatch = []
        uploadViewerIndex = nil
    }

    // MARK: - Gallery Actions

    func openGallery() {
        galleryStore.purgeOldPhotos()
        selectedIds = []
        galleryOpen = true
    }

    func toggleSelect(_ id: String) {
        if selectedIds.contains(id) {
            selectedIds.remove(id)
        } else {
            selectedIds.insert(id)
        }
    }

    func toggleSelectAll() {
        if !galleryStore.items.isEmpty && selectedIds.count == galleryStore.items.count {
            selectedIds = []
        } else {
            selectedIds = Set(galleryStore.items.map(\.id))
        }
    }

    func deleteGalleryItems(_ ids: Set<String>) {
        galleryStore.delete(ids: ids)
        selectedIds.subtract(ids)
        if let lb = lightboxItem, ids.contains(lb.id) {
            lightboxItem = nil
        }
    }

    func downloadGalleryItems(_ targetItems: [GalleryItem]) {
        guard !targetItems.isEmpty else { return }
        let jpegs = targetItems.compactMap { galleryStore.loadData(for: $0) }
        Task {
            let ok = await galleryStore.saveToPhotosLibrary(jpegDataList: jpegs)
            showToast(ok ? "Đã lưu ảnh về máy ✓" : "Vui lòng cho phép quyền Lưu ảnh trong Cài đặt")
        }
    }

    func presentShare(for targetItems: [GalleryItem]) {
        let urls = galleryStore.prepareShareURLs(for: targetItems)
        guard !urls.isEmpty else { return }
        shareURLs = urls
        isShareSheetPresented = true
    }
}
