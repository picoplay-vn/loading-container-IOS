import SwiftUI

/// Màn hình duyệt nhiều ảnh tải lên từ album và trình xem phóng to hỗ trợ vuốt trái/phải.
struct UploadReviewModalView: View {
    @ObservedObject var viewModel: AppViewModel

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        ZStack {
            Color.black.opacity(0.68)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // Header
                HStack {
                    Text("Ảnh tải lên")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.white)
                    Text("\(viewModel.uploadBatch.count) ảnh")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white.opacity(0.9))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.14))
                        .clipShape(Capsule())
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 8)

                Text("Bấm vào ảnh để xem to. Bấm \"Xác nhận\" để lưu vào máy và Ảnh đã chụp.")
                    .font(.system(size: 12.5))
                    .foregroundColor(.white.opacity(0.65))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)

                Divider().background(Color.white.opacity(0.1))

                ScrollView {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(Array(viewModel.uploadBatch.enumerated()), id: \.element.id) { idx, item in
                            ZStack {
                                Color.black
                                Image(uiImage: item.image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                                    .clipped()
                                    .onTapGesture {
                                        viewModel.uploadViewerIndex = idx
                                    }
                            }
                            .aspectRatio(2.0 / 3.0, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
                            )
                            .overlay(alignment: .bottomLeading) {
                                Text("\(idx + 1)")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.black.opacity(0.65))
                                    .clipShape(Capsule())
                                    .padding(6)
                            }
                            .overlay(alignment: .topTrailing) {
                                Button {
                                    viewModel.removeUploadBatchItem(at: idx)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundColor(.white)
                                        .frame(width: 24, height: 24)
                                        .background(Color.black.opacity(0.68))
                                        .clipShape(Circle())
                                }
                                .padding(6)
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(14)
                }

                Divider().background(Color.white.opacity(0.1))

                HStack(spacing: 10) {
                    Button {
                        viewModel.discardUploadBatch()
                    } label: {
                        Text("Huỷ")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Color.white.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    Button {
                        viewModel.shareUploadBatch()
                    } label: {
                        Text("Chia sẻ")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Color(hex: 0x2563EB))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    Button {
                        viewModel.confirmUploadBatch()
                    } label: {
                        Text("Xác nhận (\(viewModel.uploadBatch.count))")
                            .font(.system(size: 14, weight: .heavy))
                            .foregroundColor(Color(hex: 0x052E16))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Color(hex: 0x22C55E))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .disabled(viewModel.uploadBatch.isEmpty)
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

            // Fullscreen swipeable viewer
            if let currentIdx = viewModel.uploadViewerIndex,
               viewModel.uploadBatch.indices.contains(currentIdx) {
                UploadBatchViewerOverlay(
                    items: viewModel.uploadBatch,
                    currentIndex: Binding(
                        get: { min(currentIdx, max(0, viewModel.uploadBatch.count - 1)) },
                        set: { viewModel.uploadViewerIndex = $0 }
                    ),
                    onRemove: { idx in viewModel.removeUploadBatchItem(at: idx) },
                    onClose: { viewModel.uploadViewerIndex = nil }
                )
            }
        }
    }
}

private struct UploadBatchViewerOverlay: View {
    let items: [UploadBatchItem]
    @Binding var currentIndex: Int
    let onRemove: (Int) -> Void
    let onClose: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.94)
                .ignoresSafeArea()

            VStack(spacing: 12) {
                HStack {
                    Text("\(currentIndex + 1) / \(items.count)")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.14))
                        .clipShape(Capsule())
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
                .padding(.horizontal, 16)
                .padding(.top, 10)

                TabView(selection: $currentIndex) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                        Image(uiImage: item.image)
                            .resizable()
                            .scaledToFit()
                            .padding(.horizontal, 12)
                            .tag(idx)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                HStack(spacing: 12) {
                    Button {
                        onRemove(currentIndex)
                    } label: {
                        Text("Bỏ ảnh này")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(Color(hex: 0xDC2626))
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    Button {
                        onClose()
                    } label: {
                        Text("Xong")
                            .font(.system(size: 14, weight: .heavy))
                            .foregroundColor(Color(hex: 0x052E16))
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(Color(hex: 0x22C55E))
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
    }
}
