import SwiftUI

/// Popup xem trước ảnh sau khi tải lên 1 ảnh từ album.
struct PreviewModalView: View {
    let preview: PendingPreview
    let onShootAgain: () -> Void
    let onSave: () -> Void
    let onShare: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.72)
                .ignoresSafeArea()

            VStack(spacing: 14) {
                VStack(spacing: 12) {
                    Text("Xem trước ảnh")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)

                    Image(uiImage: preview.image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .frame(maxHeight: UIScreen.main.bounds.height * 0.62)
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(Color(hex: 0x18181B, opacity: 0.96))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Color.white.opacity(0.14), lineWidth: 1)
                )

                HStack(spacing: 10) {
                    Button(action: onShootAgain) {
                        Text("Chụp tiếp")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(Color.white.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    Button(action: onSave) {
                        Text("Lưu ảnh")
                            .font(.system(size: 14, weight: .heavy))
                            .foregroundColor(Color(hex: 0x052E16))
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(Color(hex: 0x22C55E))
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    Button(action: onShare) {
                        Text("Chia sẻ")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(Color(hex: 0x2563EB))
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: 460)
        }
    }
}
