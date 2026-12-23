import Foundation
import UIKit
import Photos

/// Quản lý thư viện ảnh nội bộ (lưu tối đa 3 ngày, tối đa 60 ảnh, tự dọn ảnh quá hạn),
/// bộ đếm số thứ tự ảnh theo ngày, lưu vào Photos Library và xuất file chia sẻ.
@MainActor
final class GalleryStore: ObservableObject {
    static let maxItems = 60
    static let retentionDays = 3

    @Published private(set) var items: [GalleryItem] = []

    private let fileManager = FileManager.default
    private let counterDateKey = "ppv_img_counter_date_v1"
    private let counterNumKey = "ppv_img_counter_num_v1"

    private var galleryDir: URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("PPVGallery", isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private var indexFileURL: URL {
        galleryDir.appendingPathComponent("gallery_index.json")
    }

    init() {
        loadAndPurge()
    }

    func fileURL(for item: GalleryItem) -> URL {
        galleryDir.appendingPathComponent(item.fileName)
    }

    func loadImage(for item: GalleryItem) -> UIImage? {
        UIImage(contentsOfFile: fileURL(for: item).path)
    }

    func loadData(for item: GalleryItem) -> Data? {
        try? Data(contentsOf: fileURL(for: item))
    }

    func isWithinRetentionDays(_ timestamp: TimeInterval, now: Date = Date()) -> Bool {
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: now)
        guard let cutoff = cal.date(byAdding: .day, value: -(Self.retentionDays - 1), to: startOfToday) else {
            return true
        }
        return timestamp >= cutoff.timeIntervalSince1970
    }

    func loadAndPurge() {
        guard let data = try? Data(contentsOf: indexFileURL),
              let decoded = try? JSONDecoder().decode([GalleryItem].self, from: data) else {
            items = []
            return
        }

        let now = Date()
        var valid: [GalleryItem] = []
        var expired: [GalleryItem] = []

        for item in decoded {
            let exists = fileManager.fileExists(atPath: fileURL(for: item).path)
            if exists && isWithinRetentionDays(item.timestamp, now: now) {
                valid.append(item)
            } else {
                expired.append(item)
            }
        }

        valid.sort { $0.timestamp > $1.timestamp }
        let kept = Array(valid.prefix(Self.maxItems))
        let overflow = valid.count > Self.maxItems ? Array(valid.dropFirst(Self.maxItems)) : []

        for item in expired + overflow {
            try? fileManager.removeItem(at: fileURL(for: item))
        }

        items = kept
        persistIndex()
    }

    func purgeOldPhotos() {
        let now = Date()
        let expired = items.filter { !isWithinRetentionDays($0.timestamp, now: now) }
        guard !expired.isEmpty else { return }
        delete(ids: Set(expired.map(\.id)))
    }

    @discardableResult
    func addPhoto(jpegData: Data) -> GalleryItem {
        purgeOldPhotos()

        let now = Date()
        let ts = now.timeIntervalSince1970
        let id = "\(Int(ts * 1000))_\(UUID().uuidString.prefix(6))"
        let number = nextImageNumber(for: now)
        let fileName = "\(id).jpg"
        let item = GalleryItem(id: id, fileName: fileName, timestamp: ts, number: number)

        try? jpegData.write(to: fileURL(for: item), options: .atomic)

        var next = [item] + items
        if next.count > Self.maxItems {
            let dropped = Array(next.dropFirst(Self.maxItems))
            for d in dropped {
                try? fileManager.removeItem(at: fileURL(for: d))
            }
            next = Array(next.prefix(Self.maxItems))
        }
        items = next
        persistIndex()
        return item
    }

    func delete(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        let toDelete = items.filter { ids.contains($0.id) }
        for item in toDelete {
            try? fileManager.removeItem(at: fileURL(for: item))
        }
        items.removeAll { ids.contains($0.id) }
        persistIndex()
    }

    private func persistIndex() {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: indexFileURL, options: .atomic)
        }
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

    // MARK: - Save to iOS Photos Library ("PPV-Photo" album) & Share URLs

    static let photosAlbumName = "PPV-Photo"

    private func fetchOrCreateAlbum(named title: String) async -> PHAssetCollection? {
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "title = %@", title)
        if let existing = PHAssetCollection.fetchAssetCollections(
            with: .album,
            subtype: .any,
            options: fetchOptions
        ).firstObject {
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
        return PHAssetCollection.fetchAssetCollections(
            withLocalIdentifiers: [localId],
            options: nil
        ).firstObject
    }

    func saveToPhotosLibrary(jpegDataList: [Data]) async -> Bool {
        guard !jpegDataList.isEmpty else { return false }
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { return false }

        let album = await fetchOrCreateAlbum(named: Self.photosAlbumName)

        return await withCheckedContinuation { continuation in
            PHPhotoLibrary.shared().performChanges({
                var placeholders: [PHObjectPlaceholder] = []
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
    }

    func prepareShareURLs(for targetItems: [GalleryItem]) -> [URL] {
        let tmpDir = fileManager.temporaryDirectory.appendingPathComponent("PPVShare", isDirectory: true)
        try? fileManager.removeItem(at: tmpDir)
        try? fileManager.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        var urls: [URL] = []
        for item in targetItems {
            guard let data = loadData(for: item) else { continue }
            let dest = tmpDir.appendingPathComponent(item.downloadFileName)
            if (try? data.write(to: dest, options: .atomic)) != nil {
                urls.append(dest)
            }
        }
        return urls
    }
}
