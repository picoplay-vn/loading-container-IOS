import AVFoundation
import Foundation
import Photos
import UIKit
import Vision

enum GallerySource: String, CaseIterable, Identifiable {
    case appAlbum
    case allPhotos

    var id: String { rawValue }

    var label: String {
        switch self {
        case .appAlbum: return "PPV-Photo"
        case .allPhotos: return "Tất cả ảnh"
        }
    }
}

/// Quản lý trực tiếp thư viện ảnh iOS: chuyển đổi giữa album "PPV-Photo" do app tạo và "Tất cả ảnh",
/// thumbnail cache bằng NSCache tự giải phóng RAM, fetch bất đồng bộ không chặn mở app, lưu nhanh & debounced sync.
@MainActor
final class GalleryStore: NSObject, ObservableObject {
    static let maxItems = 60
    static let allPhotosFetchLimit = 500
    static let photosAlbumName = "PPV-Photo"

    @Published private(set) var activeSource: GallerySource = .appAlbum
    @Published private(set) var items: [AlbumPhoto] = []
    @Published private(set) var appAlbumCount: Int = 0
    @Published private(set) var latestThumbnail: UIImage? = nil
    @Published private(set) var authorizationStatus: PHAuthorizationStatus
    @Published private(set) var metadataMap: [String: PhotoTagMetadata] = [:]

    private let fileManager = FileManager.default
    private let imageManager = PHCachingImageManager()
    private let counterDateKey = "ppv_img_counter_date_v1"
    private let counterNumKey = "ppv_img_counter_num_v1"
    private let metadataStorageKey = "ppv_asset_tag_metadata_v1"

    private let fetchQueue = DispatchQueue(label: "vn.picoplay.ppvphoto.gallery.fetch", qos: .userInitiated)
    private var revisionMap: [String: Int] = [:]
    private var cachedAlbumId: String? = nil
    private var refreshDebounceTask: Task<Void, Never>? = nil
    private var legacyIndexTask: Task<Void, Never>? = nil
    private var activeRefreshGeneration: Int = 0

    /// NSCache tự động giải phóng khi hệ điều hành thiếu RAM (tránh văng app khi duyệt nhiều ảnh).
    private let thumbnailCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 260
        cache.totalCostLimit = 40 * 1024 * 1024 // ~40MB
        return cache
    }()

    override init() {
        self.authorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        super.init()
        self.metadataMap = loadSavedMetadata()
        PHPhotoLibrary.shared().register(self)
        // Không gọi fetch đồng bộ ngay trên MainActor trong init() để mở app tức thì
        scheduleRefresh(delayNanoseconds: 0)
    }

    deinit {
        refreshDebounceTask?.cancel()
        legacyIndexTask?.cancel()
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
    }

    var hasPhotoAccess: Bool {
        authorizationStatus == .authorized || authorizationStatus == .limited
    }

    // MARK: - Optimistic Instant UI Update after Rapid Shutter

    func updateOptimisticThumbnail(_ thumbnail: UIImage) {
        latestThumbnail = thumbnail
        appAlbumCount += 1
    }

    // MARK: - Album Fetch & Sync (Async Off-Main-Thread)

    func requestAuthorizationAndRefresh() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        authorizationStatus = status
        refreshAlbum()
    }

    func setSource(_ source: GallerySource) {
        guard activeSource != source else { return }
        activeSource = source
        refreshAlbum()
    }

    func refreshAlbum() {
        scheduleRefresh(delayNanoseconds: 0)
    }

    private func scheduleRefresh(delayNanoseconds: UInt64) {
        refreshDebounceTask?.cancel()
        refreshDebounceTask = Task { [weak self] in
            if delayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: delayNanoseconds)
            }
            guard !Task.isCancelled, let self else { return }
            await self.performAsyncRefresh()
        }
    }

    private func performAsyncRefresh() async {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        authorizationStatus = status

        guard status == .authorized || status == .limited else {
            items = []
            appAlbumCount = 0
            latestThumbnail = nil
            return
        }

        activeRefreshGeneration += 1
        let gen = activeRefreshGeneration
        let source = activeSource
        let revisions = revisionMap
        let knownAlbumId = cachedAlbumId

        let result: (albumId: String?, appAssets: [AlbumPhoto], displayItems: [AlbumPhoto]) = await withCheckedContinuation { continuation in
            fetchQueue.async {
                let album = Self.findAlbum(named: Self.photosAlbumName, cachedId: knownAlbumId)
                let appAssets = Self.fetchAssets(in: album, revisions: revisions)
                let displayItems: [AlbumPhoto]
                switch source {
                case .appAlbum:
                    displayItems = appAssets
                case .allPhotos:
                    displayItems = Self.fetchAllAssets(revisions: revisions)
                }
                continuation.resume(returning: (album?.localIdentifier, appAssets, displayItems))
            }
        }

        guard gen == activeRefreshGeneration else { return }
        cachedAlbumId = result.albumId
        appAlbumCount = result.appAssets.count
        items = result.displayItems
        updateLatestThumbnail(firstAppPhoto: result.appAssets.first)
    }

    nonisolated private static func findAlbum(named title: String, cachedId: String?) -> PHAssetCollection? {
        if let cachedId,
           let cached = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [cachedId], options: nil).firstObject {
            return cached
        }
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "title = %@", title)
        return PHAssetCollection.fetchAssetCollections(
            with: .album,
            subtype: .any,
            options: fetchOptions
        ).firstObject
    }

    nonisolated private static func fetchAssets(in album: PHAssetCollection?, revisions: [String: Int]) -> [AlbumPhoto] {
        guard let album else { return [] }
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(
            format: "mediaType == %d || mediaType == %d",
            PHAssetMediaType.image.rawValue,
            PHAssetMediaType.video.rawValue
        )
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]

        let result = PHAsset.fetchAssets(in: album, options: fetchOptions)
        var fetched: [AlbumPhoto] = []
        fetched.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in
            let rev = revisions[asset.localIdentifier] ?? 0
            fetched.append(AlbumPhoto(asset: asset, revision: rev))
        }
        return fetched
    }

    nonisolated private static func fetchAllAssets(revisions: [String: Int]) -> [AlbumPhoto] {
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(
            format: "mediaType == %d || mediaType == %d",
            PHAssetMediaType.image.rawValue,
            PHAssetMediaType.video.rawValue
        )
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        fetchOptions.fetchLimit = allPhotosFetchLimit

        let result = PHAsset.fetchAssets(with: fetchOptions)
        var fetched: [AlbumPhoto] = []
        fetched.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in
            let rev = revisions[asset.localIdentifier] ?? 0
            fetched.append(AlbumPhoto(asset: asset, revision: rev))
        }
        return fetched
    }

    private func fetchOrCreateAlbum(named title: String) async -> PHAssetCollection? {
        let knownId = cachedAlbumId
        if let existing = await withCheckedContinuation({ continuation in
            fetchQueue.async {
                continuation.resume(returning: Self.findAlbum(named: title, cachedId: knownId))
            }
        }) {
            cachedAlbumId = existing.localIdentifier
            return existing
        }

        var createdLocalId: String?
        let created: Bool = await withCheckedContinuation { continuation in
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                createdLocalId = request.placeholderForCreatedAssetCollection.localIdentifier
            }) { success, _ in
                continuation.resume(returning: success)
            }
        }

        guard created, let localId = createdLocalId else { return nil }
        cachedAlbumId = localId
        return PHAssetCollection.fetchAssetCollections(
            withLocalIdentifiers: [localId],
            options: nil
        ).firstObject
    }

    // MARK: - Thumbnails & Full Image

    private func cacheKey(for photo: AlbumPhoto, targetSize: CGSize) -> NSString {
        let modTs = Int(photo.asset.modificationDate?.timeIntervalSince1970 ?? 0)
        return "\(photo.id)_\(photo.revision)_\(modTs)_\(Int(targetSize.width))x\(Int(targetSize.height))" as NSString
    }

    func cachedThumbnail(for photo: AlbumPhoto, targetSize: CGSize) -> UIImage? {
        thumbnailCache.object(forKey: cacheKey(for: photo, targetSize: targetSize))
    }

    @discardableResult
    func requestThumbnail(
        for photo: AlbumPhoto,
        targetSize: CGSize,
        completion: @escaping (UIImage?) -> Void
    ) -> PHImageRequestID? {
        let key = cacheKey(for: photo, targetSize: targetSize)
        if let cached = thumbnailCache.object(forKey: key) {
            completion(cached)
            return nil
        }

        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        options.version = .current

        return imageManager.requestImage(
            for: photo.asset,
            targetSize: targetSize,
            contentMode: .aspectFill,
            options: options
        ) { [weak self] image, info in
            guard let image else { return }
            let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
            Task { @MainActor [weak self] in
                if let self, !isDegraded {
                    self.thumbnailCache.setObject(image, forKey: key, cost: cost)
                }
                completion(image)
            }
        }
    }

    func cancelImageRequest(_ requestID: PHImageRequestID) {
        imageManager.cancelImageRequest(requestID)
    }

    func loadFullImage(for asset: PHAsset) async -> UIImage? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.version = .current
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true

            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                guard let data, let image = UIImage(data: data) else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: image.normalizedUp())
            }
        }
    }

    func loadPlayerItem(for asset: PHAsset) async -> AVPlayerItem? {
        guard asset.mediaType == .video else { return nil }
        return await withCheckedContinuation { continuation in
            let options = PHVideoRequestOptions()
            options.version = .current
            options.deliveryMode = .automatic
            options.isNetworkAccessAllowed = true

            PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { playerItem, _ in
                continuation.resume(returning: playerItem)
            }
        }
    }

    private func updateLatestThumbnail(firstAppPhoto: AlbumPhoto?) {
        guard let first = firstAppPhoto else {
            latestThumbnail = nil
            return
        }

        let targetSize = CGSize(width: 132, height: 132)
        if let cached = cachedThumbnail(for: first, targetSize: targetSize) {
            latestThumbnail = cached
            return
        }

        let expectedId = first.id
        requestThumbnail(for: first, targetSize: targetSize) { [weak self] image in
            guard let self, let image else { return }
            if self.activeSource == .appAlbum, let currentFirst = self.items.first, currentFirst.id != expectedId {
                return
            }
            self.latestThumbnail = image
        }
    }

    // MARK: - Save, Overwrite & Delete in PPV-Photo Album

    func saveToPhotosLibrary(jpegDataList: [Data], metadata: PhotoTagMetadata? = nil) async -> Bool {
        guard !jpegDataList.isEmpty else { return false }
        let currentStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        let status: PHAuthorizationStatus
        if currentStatus == .authorized || currentStatus == .limited {
            status = currentStatus
        } else {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        authorizationStatus = status
        guard status == .authorized || status == .limited else { return false }

        let album = await fetchOrCreateAlbum(named: Self.photosAlbumName)

        var createdIds: [String] = []
        let ok: Bool = await withCheckedContinuation { continuation in
            PHPhotoLibrary.shared().performChanges({
                var placeholders: [PHObjectPlaceholder] = []
                placeholders.reserveCapacity(jpegDataList.count)
                for data in jpegDataList {
                    let req = PHAssetCreationRequest.forAsset()
                    req.addResource(with: .photo, data: data, options: nil)
                    if let placeholder = req.placeholderForCreatedAsset {
                        placeholders.append(placeholder)
                        createdIds.append(placeholder.localIdentifier)
                    }
                }
                if let album, !placeholders.isEmpty,
                   let albumChangeReq = PHAssetCollectionChangeRequest(for: album) {
                    albumChangeReq.addAssets(placeholders as NSArray)
                }
            }) { success, _ in
                continuation.resume(returning: success)
            }
        }

        if ok {
            if let metadata, !createdIds.isEmpty {
                recordMetadata(metadata, for: createdIds)
            }
            // Debounce refresh để chụp liên tiếp nhiều tấm không kích hoạt fetch thừa liên tục
            scheduleRefresh(delayNanoseconds: 180_000_000)
        }
        return ok
    }

    /// Lưu video đã quay vào đúng album "PPV-Photo" do app tạo.
    func saveVideoToPhotosLibrary(videoURL: URL, metadata: PhotoTagMetadata? = nil) async -> Bool {
        let currentStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        let status: PHAuthorizationStatus
        if currentStatus == .authorized || currentStatus == .limited {
            status = currentStatus
        } else {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        authorizationStatus = status
        guard status == .authorized || status == .limited else { return false }

        let album = await fetchOrCreateAlbum(named: Self.photosAlbumName)

        var createdId: String? = nil
        let ok: Bool = await withCheckedContinuation { continuation in
            PHPhotoLibrary.shared().performChanges({
                let req = PHAssetCreationRequest.forAsset()
                req.addResource(with: .video, fileURL: videoURL, options: nil)
                if let placeholder = req.placeholderForCreatedAsset {
                    createdId = placeholder.localIdentifier
                    if let album,
                       let albumChangeReq = PHAssetCollectionChangeRequest(for: album) {
                        albumChangeReq.addAssets([placeholder] as NSArray)
                    }
                }
            }) { success, _ in
                continuation.resume(returning: success)
            }
        }

        if ok {
            if let metadata, let createdId {
                recordMetadata(metadata, for: [createdId])
            }
            scheduleRefresh(delayNanoseconds: 180_000_000)
        }
        return ok
    }

    func deleteAssets(_ targetPhotos: [AlbumPhoto]) async -> Bool {
        guard !targetPhotos.isEmpty else { return false }
        let assets = targetPhotos.map(\.asset)
        let deletedIds = targetPhotos.map(\.id)
        let ok: Bool = await withCheckedContinuation { continuation in
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.deleteAssets(assets as NSArray)
            }) { success, _ in
                continuation.resume(returning: success)
            }
        }
        if ok {
            removeMetadata(for: deletedIds)
            thumbnailCache.removeAllObjects()
            refreshAlbum()
        }
        return ok
    }

    // MARK: - Tag Metadata Index, Filtering & Search

    func metadata(for photo: AlbumPhoto) -> PhotoTagMetadata? {
        metadataMap[photo.id]
    }

    func distinctValues(for category: GalleryFilterCategory, in photos: [AlbumPhoto]) -> [String] {
        guard category != .all else { return [] }
        var seen: Set<String> = []
        var values: [String] = []

        for photo in photos {
            guard let meta = metadataMap[photo.id] else { continue }
            let rawValue: String
            switch category {
            case .all:
                rawValue = ""
            case .container:
                rawValue = meta.containerDisplay
            case .item:
                rawValue = meta.item
            case .project:
                rawValue = meta.project
            }
            let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let normKey = Self.normalizeSearchText(trimmed)
            if seen.insert(normKey).inserted {
                values.append(trimmed)
            }
        }
        return values
    }

    func matches(
        photo: AlbumPhoto,
        category: GalleryFilterCategory,
        selectedValue: String?,
        query: String
    ) -> Bool {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasQuery = !trimmedQuery.isEmpty

        if category == .all && !hasQuery {
            return true
        }

        guard let meta = metadataMap[photo.id], !meta.isEmpty else {
            return false
        }

        // 1. Lọc theo nhóm (Container / Item / Dự án) & giá trị chọn nhanh
        let normSelected = selectedValue.map(Self.normalizeSearchText)
        switch category {
        case .all:
            break
        case .container:
            guard meta.hasContainer else { return false }
            if let normSelected, !normSelected.isEmpty {
                let normContainer = Self.normalizeSearchText(meta.containerNo)
                let normSeal = Self.normalizeSearchText(meta.sealNo)
                guard normContainer == normSelected || normSeal == normSelected else { return false }
            }
        case .item:
            guard meta.hasItem else { return false }
            if let normSelected, !normSelected.isEmpty {
                guard Self.normalizeSearchText(meta.item) == normSelected else { return false }
            }
        case .project:
            guard meta.hasProject else { return false }
            if let normSelected, !normSelected.isEmpty {
                guard Self.normalizeSearchText(meta.project) == normSelected else { return false }
            }
        }

        // 2. Tìm kiếm theo từ khoá (không phân biệt hoa thường & dấu tiếng Việt)
        if hasQuery {
            let normQuery = Self.normalizeSearchText(trimmedQuery)
            let haystack: [String]
            switch category {
            case .all:
                haystack = [meta.containerNo, meta.sealNo, meta.item, meta.project, meta.shipment, meta.package]
            case .container:
                haystack = [meta.containerNo, meta.sealNo]
            case .item:
                haystack = [meta.item]
            case .project:
                haystack = [meta.project]
            }
            let matched = haystack.contains { field in
                !field.isEmpty && Self.normalizeSearchText(field).contains(normQuery)
            }
            if !matched { return false }
        }

        return true
    }

    /// Tự động đọc chữ watermark ở mép dưới cho các ảnh cũ đã chụp trước khi cập nhật
    /// (chạy nền 1 lần duy nhất rồi lưu cache mãi mãi, không ảnh hưởng tốc độ chụp hay cuộn).
    func indexMissingAlbumMetadataIfNeeded() {
        guard activeSource == .appAlbum, hasPhotoAccess else { return }
        let unindexed = items.filter { !$0.isVideo && metadataMap[$0.id] == nil }
        guard !unindexed.isEmpty else { return }

        legacyIndexTask?.cancel()
        let batch = Array(unindexed.prefix(60))
        legacyIndexTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            var newlyIndexed: [String: PhotoTagMetadata] = [:]

            for photo in batch {
                if Task.isCancelled { return }
                let parsed = await Self.extractWatermarkMetadata(from: photo.asset)
                newlyIndexed[photo.id] = parsed
                // Cập nhật dần từng nhóm nhỏ để kết quả lọc hiện ngay
                if newlyIndexed.count >= 6 {
                    let chunk = newlyIndexed
                    newlyIndexed.removeAll(keepingCapacity: true)
                    await MainActor.run {
                        self.mergeIndexedMetadata(chunk)
                    }
                }
            }

            if !newlyIndexed.isEmpty, !Task.isCancelled {
                let remaining = newlyIndexed
                await MainActor.run {
                    self.mergeIndexedMetadata(remaining)
                }
            }
        }
    }

    private func recordMetadata(_ metadata: PhotoTagMetadata, for assetIds: [String]) {
        for id in assetIds {
            metadataMap[id] = metadata
        }
        persistMetadata()
    }

    private func mergeIndexedMetadata(_ entries: [String: PhotoTagMetadata]) {
        var changed = false
        for (id, meta) in entries where metadataMap[id] == nil {
            metadataMap[id] = meta
            changed = true
        }
        if changed {
            persistMetadata()
        }
    }

    private func removeMetadata(for assetIds: [String]) {
        var changed = false
        for id in assetIds {
            if metadataMap.removeValue(forKey: id) != nil {
                changed = true
            }
        }
        if changed {
            persistMetadata()
        }
    }

    private func loadSavedMetadata() -> [String: PhotoTagMetadata] {
        guard let data = UserDefaults.standard.data(forKey: metadataStorageKey),
              let decoded = try? JSONDecoder().decode([String: PhotoTagMetadata].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func persistMetadata() {
        if let data = try? JSONEncoder().encode(metadataMap) {
            UserDefaults.standard.set(data, forKey: metadataStorageKey)
        }
    }

    private static func normalizeSearchText(_ text: String) -> String {
        text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
    }

    nonisolated private static func extractWatermarkMetadata(from asset: PHAsset) async -> PhotoTagMetadata {
        let image: UIImage? = await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.version = .current
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = false

            let lock = NSLock()
            var hasResumed = false

            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: 960, height: 960),
                contentMode: .aspectFit,
                options: options
            ) { img, info in
                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if isDegraded { return }
                lock.lock()
                let shouldResume = !hasResumed
                hasResumed = true
                lock.unlock()
                if shouldResume {
                    continuation.resume(returning: img)
                }
            }
        }

        guard let cgImg = image?.normalizedUp().cgImage else {
            return PhotoTagMetadata()
        }

        // Chỉ quét dải 26% đáy ảnh nơi đóng dấu chữ Watermark -> siêu nhanh & chính xác
        let stripH = max(1, Int(Double(cgImg.height) * 0.28))
        let cropRect = CGRect(x: 0, y: cgImg.height - stripH, width: cgImg.width, height: stripH)
        let targetCG = cgImg.cropping(to: cropRect) ?? cgImg

        let lines: [String] = await Task.detached(priority: .utility) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .fast
            request.usesLanguageCorrection = false
            let handler = VNImageRequestHandler(cgImage: targetCG, options: [:])
            do {
                try handler.perform([request])
                let obs = request.results ?? []
                return obs.compactMap { $0.topCandidates(1).first?.string }
            } catch {
                return []
            }
        }.value

        return parseWatermarkLines(lines)
    }

    nonisolated private static func parseWatermarkLines(_ lines: [String]) -> PhotoTagMetadata {
        var meta = PhotoTagMetadata()

        func extractAfterColon(_ line: String, prefixes: [String]) -> String? {
            let lower = line.lowercased()
            for prefix in prefixes {
                if let range = lower.range(of: prefix) {
                    var rest = String(line[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if rest.hasPrefix(":") {
                        rest = String(rest.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    // Cắt phần nhãn tiếp theo nếu OCR gộp 2 cột cùng dòng
                    let stopMarkers = ["project :", "project:", "container no", "cont no", "seal no", "shipment", "package", "time :", "time:", "item :", "item:"]
                    let restLower = rest.lowercased()
                    for marker in stopMarkers {
                        if let stopRange = restLower.range(of: marker) {
                            rest = String(rest[..<stopRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                            break
                        }
                    }
                    if !rest.isEmpty { return rest }
                }
            }
            return nil
        }

        for line in lines {
            if meta.containerNo.isEmpty, let val = extractAfterColon(line, prefixes: ["container no", "cont no", "container"]) {
                meta.containerNo = val
            }
            if meta.sealNo.isEmpty, let val = extractAfterColon(line, prefixes: ["seal no", "seal"]) {
                meta.sealNo = val
            }
            if meta.item.isEmpty, let val = extractAfterColon(line, prefixes: ["item"]) {
                meta.item = val
            }
            if meta.project.isEmpty, let val = extractAfterColon(line, prefixes: ["project"]) {
                meta.project = val
            }
            if meta.shipment.isEmpty, let val = extractAfterColon(line, prefixes: ["shipment"]) {
                meta.shipment = val
            }
            if meta.package.isEmpty, let val = extractAfterColon(line, prefixes: ["package"]) {
                meta.package = val
            }
        }

        return meta
    }

    /// Lưu đè ảnh đã chỉnh sửa trực tiếp lên ảnh gốc (`PHAsset`) trong album PPV-Photo.
    func overwriteAsset(_ photo: AlbumPhoto, with editedImage: UIImage) async -> Bool {
        let normalized = editedImage.normalizedUp()
        guard let jpegData = normalized.jpegData(compressionQuality: 0.95) else {
            return false
        }

        let input: PHContentEditingInput? = await withCheckedContinuation { continuation in
            let options = PHContentEditingInputRequestOptions()
            options.isNetworkAccessAllowed = true
            options.canHandleAdjustmentData = { _ in true }
            photo.asset.requestContentEditingInput(with: options) { editingInput, _ in
                continuation.resume(returning: editingInput)
            }
        }

        guard let input else { return false }

        let output = PHContentEditingOutput(contentEditingInput: input)
        do {
            try jpegData.write(to: output.renderedContentURL, options: .atomic)
        } catch {
            return false
        }

        let payload = Data("ppv_markup_\(Int(Date().timeIntervalSince1970))".utf8)
        output.adjustmentData = PHAdjustmentData(
            formatIdentifier: "vn.picoplay.ppvphoto.markup",
            formatVersion: "1.0",
            data: payload
        )

        let ok: Bool = await withCheckedContinuation { continuation in
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetChangeRequest(for: photo.asset)
                request.contentEditingOutput = output
            }) { success, _ in
                continuation.resume(returning: success)
            }
        }

        if ok {
            revisionMap[photo.id, default: 0] += 1
            thumbnailCache.removeAllObjects()
            refreshAlbum()
        }
        return ok
    }

    // MARK: - Share Helpers

    func prepareShareURLs(for targetPhotos: [AlbumPhoto]) async -> [URL] {
        let tmpDir = fileManager.temporaryDirectory.appendingPathComponent("PPVShare", isDirectory: true)
        try? fileManager.removeItem(at: tmpDir)
        try? fileManager.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        var urls: [URL] = []
        for item in targetPhotos {
            if item.isVideo {
                let ext = videoFileExtension(for: item.asset)
                let fileName = makeFileName(for: item.creationDate, prefix: "vid", ext: ext)
                let dest = tmpDir.appendingPathComponent(fileName)
                if await exportVideoAsset(item.asset, to: dest) {
                    urls.append(dest)
                }
            } else if let image = await loadFullImage(for: item.asset),
                      let data = image.jpegData(compressionQuality: 0.95) {
                let fileName = makeFileName(for: item.creationDate, prefix: "img", ext: "jpg")
                let dest = tmpDir.appendingPathComponent(fileName)
                if (try? data.write(to: dest, options: .atomic)) != nil {
                    urls.append(dest)
                }
            }
        }
        return urls
    }

    private func videoFileExtension(for asset: PHAsset) -> String {
        let resources = PHAssetResource.assetResources(for: asset)
        if let res = resources.first(where: { $0.type == .video || $0.type == .fullSizeVideo }) {
            let ext = (res.originalFilename as NSString).pathExtension.lowercased()
            if !ext.isEmpty { return ext }
        }
        return "mp4"
    }

    private func exportVideoAsset(_ asset: PHAsset, to destURL: URL) async -> Bool {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = resources.first(where: { $0.type == .fullSizeVideo })
                ?? resources.first(where: { $0.type == .video }) else {
            return false
        }
        try? fileManager.removeItem(at: destURL)
        return await withCheckedContinuation { continuation in
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = true
            PHAssetResourceManager.default().writeData(for: resource, toFile: destURL, options: options) { error in
                continuation.resume(returning: error == nil)
            }
        }
    }

    func prepareShareURLs(from jpegDataList: [Data]) -> [URL] {
        let now = Date()
        return writeShareFiles(jpegDataList.map { ($0, now) })
    }

    private func writeShareFiles(_ items: [(Data, Date)]) -> [URL] {
        let tmpDir = fileManager.temporaryDirectory.appendingPathComponent("PPVShare", isDirectory: true)
        try? fileManager.removeItem(at: tmpDir)
        try? fileManager.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        var urls: [URL] = []
        for (data, date) in items {
            let fileName = makeFileName(for: date, prefix: "img", ext: "jpg")
            let dest = tmpDir.appendingPathComponent(fileName)
            if (try? data.write(to: dest, options: .atomic)) != nil {
                urls.append(dest)
            }
        }
        return urls
    }

    private func makeFileName(for date: Date, prefix: String = "img", ext: String = "jpg") -> String {
        let cal = Calendar.current
        let mm = String(format: "%02d", cal.component(.month, from: date))
        let dd = String(format: "%02d", cal.component(.day, from: date))
        let yy = String(format: "%02d", cal.component(.year, from: date) % 100)
        let n = nextImageNumber(for: date)
        return "\(prefix)_\(n)_\(mm)_\(dd)_\(yy).\(ext)"
    }

    private func nextImageNumber(for date: Date) -> Int {
        let cal = Calendar.current
        let todayKey = String(
            format: "%04d-%02d-%02d",
            cal.component(.year, from: date),
            cal.component(.month, from: date),
            cal.component(.day, from: date)
        )
        let defaults = UserDefaults.standard
        var n = 0
        if defaults.string(forKey: counterDateKey) == todayKey {
            n = defaults.integer(forKey: counterNumKey)
        }
        n += 1
        defaults.set(todayKey, forKey: counterDateKey)
        defaults.set(n, forKey: counterNumKey)
        return n
    }
}

extension GalleryStore: PHPhotoLibraryChangeObserver {
    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor [weak self] in
            self?.scheduleRefresh(delayNanoseconds: 180_000_000)
        }
    }
}
