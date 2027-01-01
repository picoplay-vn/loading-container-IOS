import SwiftUI
import UIKit

private enum LiveOverlayCache {
    static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 16
        return c
    }()

    static func overlayImage(
        size: CGSize,
        scale: CGFloat,
        fields: OverlayFields,
        timeString: String
    ) -> UIImage? {
        guard size.width > 2, size.height > 2 else { return nil }
        let w = Int(round(size.width))
        let h = Int(round(size.height))
        let s = Int(round(min(scale, 3.0) * 10))
        let key = "\(w)x\(h)@\(s)|\(fields.mode.rawValue)|\(fields.item)|\(fields.project)|\(fields.shipment)|\(fields.containerNo)|\(fields.sealNo)|\(fields.package)|\(timeString)" as NSString

        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let rendered = WatermarkEngine.renderTransparentOverlay(
            size: size,
            scale: scale,
            fields: fields,
            timeString: timeString
        ) else {
            return nil
        }
        cache.setObject(rendered, forKey: key)
        return rendered
    }
}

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

            if let overlayImg = LiveOverlayCache.overlayImage(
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
