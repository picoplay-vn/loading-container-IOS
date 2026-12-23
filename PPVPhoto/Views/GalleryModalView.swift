import SwiftUI

/// Modal Thư viện "Ảnh đã chụp" (lưu tối đa 3 ngày, gom nhóm theo ngày, giữ nguyên tỉ lệ ảnh)
/// và Lightbox xem phóng to.
struct GalleryModalView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var galleryStore: GalleryStore

    private struct DayGroup: Identifiable {
        let id: String
        let label: String
        let items: [GalleryItem]
    }

    private var dayGroups: [DayGroup] {
        let cal = Calendar.current
        let startToday = cal.startOfDay(for: Date())
        var order: [String] = []
        var dict: [String: (label: String, items: [GalleryItem])] = [:]

        for item in galleryStore.items {
            let d = item.date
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

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        ZStack {
            Color.black.opacity(0.65)
                .ignoresSafeArea()
                .onTapGesture { viewModel.galleryOpen = false }

            VStack(spacing: 0) {
                // Header
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text("Ảnh đã chụp")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundColor(.white)
                            Text("\(galleryStore.items.count)")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(.white.opacity(0.9))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Color.white.opacity(0.14))
                                .clipShape(Capsule())
                        }
                        Text(
                            selectedCount > 0
                                ? "Đã chọn \(selectedCount) / \(galleryStore.items.count) ảnh"
                                : "Lưu tự động tối đa \(GalleryStore.retentionDays) ngày"
                        )
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.6))
                    }

                    Spacer()

                    Button {
                        viewModel.toggleSelectAll()
                    } label: {
                        Text(allSelected ? "Bỏ chọn" : "Chọn tất cả")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(allSelected ? Color(hex: 0x38BDF8) : .white.opacity(0.9))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(allSelected ? 0.16 : 0.08))
                            .clipShape(Capsule())
                    }
                    .disabled(galleryStore.items.isEmpty)
                    .opacity(galleryStore.items.isEmpty ? 0.45 : 1)

                    Button {
                        viewModel.galleryOpen = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 32, height: 32)
                            .background(Color.white.opacity(0.1))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)

                Divider().background(Color.white.opacity(0.1))

                // Body
                ScrollView {
                    if galleryStore.items.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.system(size: 36))
                                .foregroundColor(.white.opacity(0.3))
                            Text("Chưa có ảnh nào được lưu")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(.white.opacity(0.55))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            ForEach(dayGroups) { group in
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack(spacing: 8) {
                                        Text(group.label)
                                            .font(.system(size: 13.5, weight: .bold))
                                            .foregroundColor(.white.opacity(0.92))
                                        Text("\(group.items.count)")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundColor(.white.opacity(0.65))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(Color.white.opacity(0.1))
                                            .clipShape(Capsule())
                                    }

                                    LazyVGrid(columns: columns, spacing: 10) {
                                        ForEach(group.items) { item in
                                            GalleryThumbCell(
                                                item: item,
                                                image: galleryStore.loadImage(for: item),
                                                isSelected: viewModel.selectedIds.contains(item.id),
                                                onTapImage: { viewModel.lightboxItem = item },
                                                onToggleSelect: { viewModel.toggleSelect(item.id) },
                                                onDelete: { viewModel.deleteGalleryItems([item.id]) }
                                            )
                                        }
                                    }
                                }
                            }
                        }
                        .padding(14)
                    }
                }

                Divider().background(Color.white.opacity(0.1))

                // Footer actions
                HStack(spacing: 10) {
                    Button {
                        viewModel.deleteGalleryItems(viewModel.selectedIds)
                    } label: {
                        Label(
                            selectedCount > 0 ? "Xoá (\(selectedCount))" : "Xoá",
                            systemImage: "trash"
                        )
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color(hex: 0xDC2626))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .disabled(selectedCount == 0)
                    .opacity(selectedCount == 0 ? 0.4 : 1)

                    Button {
                        let chosen = galleryStore.items.filter { viewModel.selectedIds.contains($0.id) }
                        viewModel.downloadGalleryItems(chosen)
                    } label: {
                        Label("Tải về", systemImage: "square.and.arrow.down")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Color.white.opacity(0.14))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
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
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color(hex: 0x2563EB))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .disabled(selectedCount == 0)
                    .opacity(selectedCount == 0 ? 0.4 : 1)
                }
                .padding(14)
            }
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(hex: 0x18181B, opacity: 0.97))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
            )
            .padding(.horizontal, 12)
            .padding(.vertical, 24)

            // Lightbox overlay
            if let lb = viewModel.lightboxItem {
                GalleryLightboxView(
                    item: lb,
                    image: galleryStore.loadImage(for: lb),
                    onClose: { viewModel.lightboxItem = nil },
                    onDelete: { viewModel.deleteGalleryItems([lb.id]) },
                    onDownload: { viewModel.downloadGalleryItems([lb]) },
                    onShare: { viewModel.presentShare(for: [lb]) }
                )
            }
        }
    }
}

private struct GalleryThumbCell: View {
    let item: GalleryItem
    let image: UIImage?
    let isSelected: Bool
    let onTapImage: () -> Void
    let onToggleSelect: () -> Void
    let onDelete: () -> Void

    private var timeLabel: String {
        let cal = Calendar.current
        let hh = String(format: "%02d", cal.component(.hour, from: item.date))
        let mm = String(format: "%02d", cal.component(.minute, from: item.date))
        return "\(hh):\(mm)"
    }

    var body: some View {
        ZStack {
            Color.black
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    .clipped()
                    .onTapGesture(perform: onTapImage)
            }
        }
        .aspectRatio(2.0 / 3.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(isSelected ? Color(hex: 0x38BDF8) : Color.white.opacity(0.12), lineWidth: isSelected ? 2.5 : 1)
        )
        .overlay(alignment: .topLeading) {
            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 26, height: 26)
                    .background(Color.black.opacity(0.6))
                    .clipShape(Circle())
            }
            .padding(6)
            .buttonStyle(.plain)
        }
        .overlay(alignment: .topTrailing) {
            Button(action: onToggleSelect) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(isSelected ? Color(hex: 0x38BDF8) : .white.opacity(0.9))
                    .background(Circle().fill(Color.black.opacity(0.45)))
            }
            .padding(6)
            .buttonStyle(.plain)
        }
        .overlay(alignment: .bottomLeading) {
            Text(timeLabel)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundColor(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.black.opacity(0.62))
                .clipShape(Capsule())
                .padding(6)
        }
    }
}

private struct GalleryLightboxView: View {
    let item: GalleryItem
    let image: UIImage?
    let onClose: () -> Void
    let onDelete: () -> Void
    let onDownload: () -> Void
    let onShare: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.88)
                .ignoresSafeArea()
                .onTapGesture(perform: onClose)

            VStack(spacing: 14) {
                HStack {
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 36, height: 36)
                            .background(Color.white.opacity(0.16))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 0)

                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                Spacer(minLength: 0)

                HStack(spacing: 10) {
                    Button(action: onDelete) {
                        Label("Xoá", systemImage: "trash")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(Color(hex: 0xDC2626))
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    Button(action: onDownload) {
                        Label("Tải về", systemImage: "square.and.arrow.down")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(Color.white.opacity(0.16))
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    Button(action: onShare) {
                        Label("Chia sẻ", systemImage: "square.and.arrow.up")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(Color(hex: 0x2563EB))
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
            }
            .padding(16)
        }
    }
}
