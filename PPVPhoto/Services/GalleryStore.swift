import Foundation
import Photos
import UIKit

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

    private let fileManager = FileManager.default
    private let imageManager = PHCachingImageManager()
    private let counterDateKey = "ppv_img_counter_date_v1"
    private let counterNumKey = "ppv_img_counter_num_v1"

    private let fetchQueue = DispatchQueue(label: "vn.picoplay.ppvphoto.gallery.fetch", qos: .userInitiated)
    private var revisionMap: [String: Int] = [:]
    private var cachedAlbumId: String? = nil
    private var refreshDebounceTask: Task<Void, Never>? = nil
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
        PHPhotoLibrary.shared().register(self)
        // Không gọi fetch đồng bộ ngay trên MainActor trong init() để mở app tức thì
        scheduleRefresh(delayNanoseconds: 0)
    }

    deinit {
        refreshDebounceTask?.cancel()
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
        fetchOptions.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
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
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        fetchOptions.fetchLimit = allPhotosFetchLimit

        let result = PHAsset.fetchAssets(with: .image, options: fetchOptions)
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

    func saveToPhotosLibrary(jpegDataList: [Data]) async -> Bool {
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

        let ok: Bool = await withCheckedContinuation { continuation in
            PHPhotoLibrary.shared().performChanges({
                var placeholders: [PHObjectPlaceholder] = []
                placeholders.reserveCapacity(jpegDataList.count)
                for data in jpegDataList {
                    let req = PHAssetCreationRequest.forAsset()
                    req.addResource(with: .photo, data: data, options: nil)
                    if let placeholder = req.placeholderForCreatedAsset {
                        placeholders.append(placeholder)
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
            // Debounce refresh để chụp liên tiếp nhiều tấm không kích hoạt fetch thừa liên tục
            scheduleRefresh(delayNanoseconds: 180_000_000)
        }
        return ok
    }

    func deleteAssets(_ targetPhotos: [AlbumPhoto]) async -> Bool {
        guard !targetPhotos.isEmpty else { return false }
        let assets = targetPhotos.map(\.asset)
        let ok: Bool = await withCheckedContinuation { continuation in
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.deleteAssets(assets as NSArray)
            }) { success, _ in
                continuation.resume(returning: success)
            }
        }
        if ok {
            thumbnailCache.removeAllObjects()
            refreshAlbum()
        }
        return ok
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
        var dataList: [(Data, Date)] = []
        for photo in targetPhotos {
            if let image = await loadFullImage(for: photo.asset),
               let data = image.jpegData(compressionQuality: 0.95) {
                dataList.append((data, photo.creationDate))
            }
        }
        return writeShareFiles(dataList)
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
            let fileName = makeFileName(for: date)
            let dest = tmpDir.appendingPathComponent(fileName)
            if (try? data.write(to: dest, options: .atomic)) != nil {
                urls.append(dest)
            }
        }
        return urls
    }

    private func makeFileName(for date: Date) -> String {
        let cal = Calendar.current
        let mm = String(format: "%02d", cal.component(.month, from: date))
        let dd = String(format: "%02d", cal.component(.day, from: date))
        let yy = String(format: "%02d", cal.component(.year, from: date) % 100)
        let n = nextImageNumber(for: date)
        return "img_\(n)_\(mm)_\(dd)_\(yy).jpg"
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
