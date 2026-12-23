import SwiftUI

/// Lớp phủ chữ 2 cột + Logo công ty vẽ bằng đúng WatermarkEngine (100% WYSIWYG với ảnh xuất ra).
/// Khi xoay ngang, khung preview vẫn giữ nguyên tỉ lệ dọc 2:3 và chỉ xoay lớp chữ + logo.
struct LiveWatermarkOverlayView: View, Equatable {
    let fields: OverlayFields
    let timeString: String
    let photoOrientation: PhotoOrientation

    static func == (lhs: LiveWatermarkOverlayView, rhs: LiveWatermarkOverlayView) -> Bool {
        lhs.fields == rhs.fields &&
        lhs.timeString == rhs.timeString &&
        lhs.photoOrientation == rhs.photoOrientation
    }

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { geo in
            let renderSize = photoOrientation.isLandscape
                ? CGSize(width: geo.size.height, height: geo.size.width)
                : geo.size

            if let overlayImg = WatermarkEngine.renderTransparentOverlay(
                size: renderSize,
                scale: displayScale,
                fields: fields,
                timeString: timeString
            ) {
                Image(uiImage: overlayImg)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: renderSize.width, height: renderSize.height)
                    .rotationEffect(.degrees(photoOrientation.overlayRotationDegrees))
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
                    .animation(.easeInOut(duration: 0.22), value: photoOrientation)
                    .allowsHitTesting(false)
            }
        }
        .allowsHitTesting(false)
    }
}
