import SwiftUI

/// Lớp phủ chữ 2 cột + Logo công ty vẽ bằng đúng WatermarkEngine (100% WYSIWYG với ảnh xuất ra).
struct LiveWatermarkOverlayView: View {
    let fields: OverlayFields
    let timeString: String

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { geo in
            if let overlayImg = WatermarkEngine.renderTransparentOverlay(
                size: geo.size,
                scale: displayScale,
                fields: fields,
                timeString: timeString
            ) {
                Image(uiImage: overlayImg)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .allowsHitTesting(false)
            }
        }
        .allowsHitTesting(false)
    }
}
