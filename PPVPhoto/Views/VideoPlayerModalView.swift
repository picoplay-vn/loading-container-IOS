import AVKit
import SwiftUI

/// Màn hình xem lại video trong album PPV-Photo (chỉ xem, chia sẻ hoặc xoá — không mở trình chỉnh sửa như ảnh).
struct VideoPlayerModalView: View {
    let video: AlbumPhoto
    @ObservedObject var galleryStore: GalleryStore
    let onClose: () -> Void
    let onShare: () -> Void
    let onDelete: () -> Void

    @State private var player: AVPlayer? = nil
    @State private var isLoading: Bool = true

    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                Divider().background(Color.white.opacity(0.08))

                ZStack {
                    Color.black

                    if isLoading {
                        ProgressView()
                            .tint(.white)
                    } else if let player {
                        VideoPlayer(player: player)
                            .ignoresSafeArea(edges: .bottom)
                    } else {
                        Text("Không thể phát video này")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(.white.opacity(0.6))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: video.id) {
            isLoading = true
            if let item = await galleryStore.loadPlayerItem(for: video.asset) {
                let avPlayer = AVPlayer(playerItem: item)
                player = avPlayer
                isLoading = false
                avPlayer.play()
            } else {
                isLoading = false
            }
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                player?.pause()
                onClose()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .bold))
                    Text("Đóng")
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundColor(.white)
                .frame(height: 36)
            }
            .buttonStyle(.plain)

            Spacer()

            Text("Video · \(video.formattedDuration)")
                .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                .foregroundColor(.white.opacity(0.85))

            Spacer()

            HStack(spacing: 8) {
                Button {
                    player?.pause()
                    onShare()
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.1))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Chia sẻ video")

                Button {
                    player?.pause()
                    onDelete()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(Color(hex: 0xFCA5A5))
                        .frame(width: 34, height: 34)
                        .background(Color(hex: 0xEF4444, opacity: 0.18))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Xoá video")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.black)
    }
}
