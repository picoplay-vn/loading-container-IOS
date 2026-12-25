import Photos
import SwiftUI
import UIKit

/// Modal Thư viện đọc trực tiếp ảnh từ album "PPV-Photo" do app tạo trong iOS Photos.
/// Lưới 5 ô vuông / hàng, 3D Touch / Haptic Touch hiển thị menu hệ thống, chạm ảnh để chỉnh sửa và lưu đè.
struct GalleryModalView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var galleryStore: GalleryStore

    private struct DayGroup: Identifiable {
        let id: String
        let label: String
        let items: [AlbumPhoto]
    }

    private var dayGroups: [DayGroup] {
        let cal = Calendar.current
        let startToday = cal.startOfDay(for: Date())
        var order: [String] = []
        var dict: [String: (label: String, items: [AlbumPhoto])] = [:]

        for item in galleryStore.items {
            let d = item.creationDate
            let y = cal.component(.year, from: d)
            let m = cal.component(.month, from: d)
            let day = cal.component(.day, from: d)
            let key = "\(y)-\(m)-\(day)"
            if dict[key] == nil {
                let startTarget = cal.startOfDay(for: d)
                let diffDays = cal.dateComponents([.day], from: startTarget, to: startToday).day ?? 0
                let label: String
                if diffDays == 0 {
                    label = "Hôm nay"
                } else if diffDays == 1 {
                    label = "Hôm qua"
                } else {
                    label = String(format: "%02d/%02d", day, m)
                }
                order.append(key)
                dict[key] = (label: label, items: [])
            }
            dict[key]?.items.append(item)
        }

        return order.compactMap { key in
            guard let entry = dict[key] else { return nil }
            return DayGroup(id: key, label: entry.label, items: entry.items)
        }
    }

    private var selectedCount: Int {
        viewModel.selectedIds.count
    }

    private var allSelected: Bool {
        !galleryStore.items.isEmpty && selectedCount == galleryStore.items.count
    }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 5)

    var body: some View {
        ZStack {
            Color.black.opacity(0.68)
                .ignoresSafeArea()
                .onTapGesture { viewModel.closeGallery() }

            VStack(spacing: 0) {
                headerBar
                sourceSwitcherBar
                Divider().background(Color.white.opacity(0.08))
                galleryBody
                Divider().background(Color.white.opacity(0.08))
                footerBar
            }
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(hex: 0x141417, opacity: 0.98))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(Color.white.opacity(0.1), lineWidth: 1)
            )
            .padding(.horizontal, 10)
            .padding(.vertical, 22)

            // Editor overlay when tapping a photo
            if let editingPhoto = viewModel.editingPhoto {
                PhotoEditorModalView(
                    photo: editingPhoto,
                    galleryStore: galleryStore,
                    onClose: { viewModel.editingPhoto = nil },
                    onSaved: { success in
                        viewModel.editingPhoto = nil
                        viewModel.showToast(
                            success ? "Đã lưu đè vào ảnh gốc ✓" : "Không thể lưu chỉnh sửa"
                        )
                    }
                )
                .transition(.opacity)
                .zIndex(70)
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Ảnh đã chụp")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text("\(galleryStore.items.count)")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundColor(.white.opacity(0.85))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.12))
                        .clipShape(Capsule())
                }
                Text(
                    viewModel.isGallerySelectionMode
                        ? "Đã chọn \(selectedCount) / \(galleryStore.items.count) ảnh"
                        : (galleryStore.activeSource == .appAlbum ? "Album \(GalleryStore.photosAlbumName)" : "Tất cả ảnh trên máy")
                )
                .font(.system(size: 11.5))
                .foregroundColor(.white.opacity(0.55))
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            // Nút Chọn (cạnh nút Chọn tất cả)
            Button {
                viewModel.toggleGallerySelectionMode()
            } label: {
                Text(viewModel.isGallerySelectionMode ? "Huỷ" : "Chọn")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(viewModel.isGallerySelectionMode ? Color(hex: 0x38BDF8) : .white.opacity(0.92))
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(Color.white.opacity(viewModel.isGallerySelectionMode ? 0.16 : 0.08))
                    .clipShape(Capsule())
                    .fixedSize()
            }
            .buttonStyle(.plain)
            .disabled(galleryStore.items.isEmpty)
            .opacity(galleryStore.items.isEmpty ? 0.4 : 1)

            // Nút Chọn tất cả
            Button {
                viewModel.toggleSelectAll()
            } label: {
                Text(allSelected ? "Bỏ chọn" : "Chọn tất cả")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(allSelected ? Color(hex: 0x38BDF8) : .white.opacity(0.92))
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(Color.white.opacity(allSelected ? 0.16 : 0.08))
                    .clipShape(Capsule())
                    .fixedSize()
            }
            .buttonStyle(.plain)
            .disabled(galleryStore.items.isEmpty)
            .opacity(galleryStore.items.isEmpty ? 0.4 : 1)

            Button {
                viewModel.closeGallery()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 30, height: 30)
                    .background(Color.white.opacity(0.1))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private var sourceSwitcherBar: some View {
        HStack(spacing: 4) {
            ForEach(GallerySource.allCases) { source in
                let active = galleryStore.activeSource == source
                Button {
                    viewModel.switchGallerySource(source)
                } label: {
                    Text(source.label)
                        .font(.system(size: 12.5, weight: active ? .bold : .medium))
                        .foregroundColor(active ? .white : .white.opacity(0.58))
                        .frame(maxWidth: .infinity)
                        .frame(height: 32)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(active ? Color.white.opacity(0.14) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.white.opacity(0.06))
        )
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    // MARK: - Body

    private var galleryBody: some View {
        ScrollView {
            if !galleryStore.hasPhotoAccess {
                VStack(spacing: 12) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 34))
                        .foregroundColor(.white.opacity(0.35))
                    Text("Cần quyền truy cập Thư viện ảnh để xem album \(GalleryStore.photosAlbumName)")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(.white.opacity(0.68))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    Button {
                        if galleryStore.authorizationStatus == .notDetermined {
                            Task { await galleryStore.requestAuthorizationAndRefresh() }
                        } else if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Text(galleryStore.authorizationStatus == .notDetermined ? "Cho phép truy cập" : "Mở Cài đặt")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 18)
                            .frame(height: 38)
                            .background(Color.white)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 64)
            } else if galleryStore.items.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 34))
                        .foregroundColor(.white.opacity(0.28))
                    Text(
                        galleryStore.activeSource == .appAlbum
                            ? "Chưa có ảnh nào trong album \(GalleryStore.photosAlbumName)"
                            : "Chưa có ảnh nào trong thư viện"
                    )
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(.white.opacity(0.55))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 64)
            } else {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(dayGroups) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text(group.label)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(.white.opacity(0.9))
                                Text("\(group.items.count)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(.white.opacity(0.55))
                            }
                            .padding(.horizontal, 2)

                            LazyVGrid(columns: columns, spacing: 3) {
                                ForEach(group.items) { photo in
                                    AlbumPhotoCell(
                                        photo: photo,
                                        galleryStore: galleryStore,
                                        isSelectionMode: viewModel.isGallerySelectionMode,
                                        isSelected: viewModel.selectedIds.contains(photo.id),
                                        onTap: {
                                            if viewModel.isGallerySelectionMode {
                                                viewModel.toggleSelect(photo.id)
                                            } else {
                                                viewModel.editingPhoto = photo
                                            }
                                        },
                                        onEdit: {
                                            viewModel.editingPhoto = photo
                                        },
                                        onShare: {
                                            viewModel.presentShare(for: [photo])
                                        },
                                        onDelete: {
                                            viewModel.deleteGalleryItems([photo.id])
                                        }
                                    )
                                }
                            }
                        }
                    }
                }
                .padding(10)
            }
        }
    }

    // MARK: - Footer

    @ViewBuilder
    private var footerBar: some View {
        if viewModel.isGallerySelectionMode {
            HStack(spacing: 10) {
                Button {
                    viewModel.deleteGalleryItems(viewModel.selectedIds)
                } label: {
                    Label(
                        selectedCount > 0 ? "Xoá (\(selectedCount))" : "Xoá",
                        systemImage: "trash"
                    )
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .background(Color(hex: 0xDC2626))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(selectedCount == 0)
                .opacity(selectedCount == 0 ? 0.4 : 1)

                Button {
                    let chosen = galleryStore.items.filter { viewModel.selectedIds.contains($0.id) }
                    viewModel.presentShare(for: chosen)
                } label: {
                    Label(
                        selectedCount > 0 ? "Chia sẻ (\(selectedCount))" : "Chia sẻ",
                        systemImage: "square.and.arrow.up"
                    )
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .background(Color(hex: 0x2563EB))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(selectedCount == 0)
                .opacity(selectedCount == 0 ? 0.4 : 1)
            }
            .padding(12)
        } else {
            Text("Chạm ảnh để vẽ & chỉnh sửa · Giữ ảnh để tuỳ chọn")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(.white.opacity(0.48))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
        }
    }
}

// MARK: - Square 5-Column Photo Cell with Native 3D Touch / Haptic Touch

private struct AlbumPhotoCell: View {
    let photo: AlbumPhoto
    @ObservedObject var galleryStore: GalleryStore
    let isSelectionMode: Bool
    let isSelected: Bool
    let onTap: () -> Void
    let onEdit: () -> Void
    let onShare: () -> Void
    let onDelete: () -> Void

    @State private var thumbnail: UIImage? = nil
    @State private var requestID: PHImageRequestID? = nil

    private let thumbTargetSize = CGSize(width: 200, height: 200)

    private var cellReloadKey: String {
        let mod = Int(photo.asset.modificationDate?.timeIntervalSince1970 ?? 0)
        return "\(photo.id)_\(photo.revision)_\(mod)"
    }

    var body: some View {
        Color(hex: 0x1F1F24)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = thumbnail ?? galleryStore.cachedThumbnail(for: photo, targetSize: thumbTargetSize) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .overlay {
                if isSelectionMode && isSelected {
                    Color.black.opacity(0.24)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if isSelectionMode {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(isSelected ? Color(hex: 0x38BDF8) : .white.opacity(0.85))
                        .background(Circle().fill(Color.black.opacity(0.45)))
                        .padding(4)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(
                        isSelectionMode && isSelected ? Color(hex: 0x38BDF8) : Color.white.opacity(0.06),
                        lineWidth: isSelectionMode && isSelected ? 2 : 0.5
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .onTapGesture(perform: onTap)
            .contextMenu {
                Button {
                    onEdit()
                } label: {
                    Label("Chỉnh sửa ảnh", systemImage: "pencil.tip.crop.circle")
                }

                Button {
                    onShare()
                } label: {
                    Label("Chia sẻ", systemImage: "square.and.arrow.up")
                }

                Divider()

                Button(role: .destructive) {
                    onDelete()
                } label: {
                    Label("Xoá ảnh", systemImage: "trash")
                }
            } preview: {
                AlbumPhotoContextPreview(photo: photo, galleryStore: galleryStore, fallback: thumbnail)
            }
            .task(id: cellReloadKey) {
                if let cached = galleryStore.cachedThumbnail(for: photo, targetSize: thumbTargetSize) {
                    thumbnail = cached
                    return
                }
                requestID = galleryStore.requestThumbnail(for: photo, targetSize: thumbTargetSize) { img in
                    thumbnail = img
                }
            }
            .onDisappear {
                if let id = requestID {
                    galleryStore.cancelImageRequest(id)
                    requestID = nil
                }
            }
    }
}

private struct AlbumPhotoContextPreview: View {
    let photo: AlbumPhoto
    @ObservedObject var galleryStore: GalleryStore
    let fallback: UIImage?

    @State private var fullImage: UIImage? = nil

    var body: some View {
        Group {
            if let img = fullImage ?? fallback {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 320, maxHeight: 440)
            } else {
                Color(hex: 0x18181B)
                    .frame(width: 240, height: 320)
            }
        }
        .background(Color.black)
        .task {
            fullImage = await galleryStore.loadFullImage(for: photo.asset)
        }
    }
}
