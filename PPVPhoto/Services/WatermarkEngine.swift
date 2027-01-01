import AVFoundation
import CoreGraphics
import CoreImage
import ImageIO
import UIKit

/// Bộ xử lý vẽ Watermark (chữ 2 cột có bóng mềm + logo công ty góc trên-phải)
/// Dùng chung cho Live Overlay, Chụp ảnh từ Camera và Tải ảnh từ Album (100% WYSIWYG).
enum WatermarkEngine {
    static let maxOutputSide: CGFloat = 2400
    static let jpegQuality: CGFloat = 0.95

    private static let timeColor = UIColor(hex: 0x3AAAFF)
    private static let valueColor = UIColor.white

    /// Cache logo 1 lần duy nhất trong RAM để tránh tra Asset Catalog lặp lại mỗi lần chụp / vẽ overlay.
    static let bundledLogo: UIImage? = UIImage(named: "PicoPlayLogo")

    private static let ciContext = CIContext(options: [
        .useSoftwareRenderer: false,
        .cacheIntermediates: false
    ])

    static func currentMinuteBucket(date: Date = Date()) -> Int {
        Int(date.timeIntervalSince1970) / 60
    }

    static func currentTimeString(date: Date = Date()) -> String {
        let cal = Calendar.current
        let comps = cal.dateComponents([.hour, .minute, .day, .month], from: date)
        let hh = comps.hour ?? 0
        let mm = comps.minute ?? 0
        let dd = comps.day ?? 0
        let mo = comps.month ?? 0
        return String(format: "%02d:%02d-%02d/%02d", hh, mm, dd, mo)
    }

    // MARK: - Public Stamping APIs

    /// Đường dẫn tối ưu tốc độ cao khi chụp từ Camera:
    /// Giải mã + xoay hướng trực tiếp ở độ phân giải mục tiêu bằng ImageIO (tiết kiệm ~70% RAM và nhanh gấp ~3 lần so với decode full 12-48MP rồi normalizedUp).
    static func stampCameraData(
        _ rawData: Data,
        targetAspect: CGFloat,
        fields: OverlayFields,
        timeString: String = currentTimeString(),
        softwareKelvin: Float? = nil
    ) -> (thumbnail: UIImage, jpegData: Data)? {
        autoreleasepool {
            guard let decoded = decodeDownsampledImage(from: rawData, maxOutputSide: maxOutputSide, targetAspect: targetAspect) else {
                guard let fallback = UIImage(data: rawData) else { return nil }
                guard let stamped = stampCameraImage(
                    fallback,
                    targetAspect: targetAspect,
                    fields: fields,
                    timeString: timeString,
                    softwareKelvin: softwareKelvin
                ) else { return nil }
                let thumb = makeFastThumbnail(from: stamped.image, maxSide: 140)
                return (thumb, stamped.jpegData)
            }

            let workingImage: UIImage
            if let softwareKelvin {
                workingImage = applyColorTemperature(softwareKelvin, to: decoded) ?? decoded
            } else {
                workingImage = decoded
            }

            let srcW = workingImage.size.width
            let srcH = workingImage.size.height
            guard srcW > 0, srcH > 0 else { return nil }

            let cropRect = computeCoverCrop(srcW: srcW, srcH: srcH, dstAspect: targetAspect)
            let scale = min(1.0, maxOutputSide / max(cropRect.width, cropRect.height))
            let outW = max(1, round(cropRect.width * scale))
            let outH = max(1, round(cropRect.height * scale))
            let outSize = CGSize(width: outW, height: outH)

            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            format.opaque = true

            let renderer = UIGraphicsImageRenderer(size: outSize, format: format)
            let jpegData = renderer.jpegData(withCompressionQuality: jpegQuality) { ctx in
                let cgCtx = ctx.cgContext
                cgCtx.interpolationQuality = .high
                cgCtx.setFillColor(UIColor.black.cgColor)
                cgCtx.fill(CGRect(origin: .zero, size: outSize))

                if let cgImg = workingImage.cgImage {
                    let pixelCrop = CGRect(
                        x: cropRect.origin.x * workingImage.scale,
                        y: cropRect.origin.y * workingImage.scale,
                        width: cropRect.size.width * workingImage.scale,
                        height: cropRect.size.height * workingImage.scale
                    ).integral
                    if let croppedCG = cgImg.cropping(to: pixelCrop) {
                        UIImage(cgImage: croppedCG).draw(in: CGRect(origin: .zero, size: outSize))
                    } else {
                        workingImage.draw(in: CGRect(origin: .zero, size: outSize))
                    }
                } else {
                    workingImage.draw(in: CGRect(origin: .zero, size: outSize))
                }

                drawOverlayText(in: cgCtx, size: outSize, fields: fields, timeString: timeString)
                drawLogo(in: cgCtx, size: outSize, logo: bundledLogo)
            }

            guard !jpegData.isEmpty else { return nil }
            let thumb = decodeDownsampledImage(from: jpegData, maxOutputSide: 140, targetAspect: nil)
                ?? UIImage(data: jpegData)
                ?? workingImage
            return (thumb, jpegData)
        }
    }

    /// Đóng dấu ảnh chụp từ camera (tương thích UIImage): crop chính xác theo tỉ lệ khung ngắm (2:3 dọc hoặc 3:2 ngang),
    /// áp dụng nhiệt độ màu Kelvin (nếu thiết bị dùng software WB), sau đó vẽ chữ 2 cột + logo và xuất JPEG 0.95.
    static func stampCameraImage(
        _ rawImage: UIImage,
        targetAspect: CGFloat,
        fields: OverlayFields,
        timeString: String = currentTimeString(),
        softwareKelvin: Float? = nil
    ) -> (image: UIImage, jpegData: Data)? {
        autoreleasepool {
            let baseNormalized = rawImage.normalizedUp()
            let normalized: UIImage
            if let softwareKelvin {
                normalized = applyColorTemperature(softwareKelvin, to: baseNormalized) ?? baseNormalized
            } else {
                normalized = baseNormalized
            }
            let srcW = normalized.size.width
            let srcH = normalized.size.height
            guard srcW > 0, srcH > 0 else { return nil }

            let cropRect = computeCoverCrop(srcW: srcW, srcH: srcH, dstAspect: targetAspect)
            let scale = min(1.0, maxOutputSide / max(cropRect.width, cropRect.height))
            let outW = max(1, round(cropRect.width * scale))
            let outH = max(1, round(cropRect.height * scale))
            let outSize = CGSize(width: outW, height: outH)

            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            format.opaque = true

            let renderer = UIGraphicsImageRenderer(size: outSize, format: format)
            let stamped = renderer.image { ctx in
                let cgCtx = ctx.cgContext
                cgCtx.interpolationQuality = .high
                cgCtx.setFillColor(UIColor.black.cgColor)
                cgCtx.fill(CGRect(origin: .zero, size: outSize))

                if let cgImg = normalized.cgImage {
                    let pixelCrop = CGRect(
                        x: cropRect.origin.x * normalized.scale,
                        y: cropRect.origin.y * normalized.scale,
                        width: cropRect.size.width * normalized.scale,
                        height: cropRect.size.height * normalized.scale
                    ).integral
                    if let croppedCG = cgImg.cropping(to: pixelCrop) {
                        UIImage(cgImage: croppedCG).draw(in: CGRect(origin: .zero, size: outSize))
                    } else {
                        normalized.draw(in: CGRect(origin: .zero, size: outSize))
                    }
                } else {
                    normalized.draw(in: CGRect(origin: .zero, size: outSize))
                }

                drawOverlayText(in: cgCtx, size: outSize, fields: fields, timeString: timeString)
                drawLogo(in: cgCtx, size: outSize, logo: bundledLogo)
            }

            guard let data = stamped.jpegData(compressionQuality: jpegQuality) else { return nil }
            return (stamped, data)
        }
    }

    /// Đóng dấu ảnh tải từ album trực tiếp từ Data (dùng ImageIO downsample để không tốn RAM khi chọn hàng loạt 60 ảnh).
    static func stampUploadedData(
        _ rawData: Data,
        fields: OverlayFields,
        timeString: String = currentTimeString()
    ) -> (image: UIImage, jpegData: Data)? {
        autoreleasepool {
            guard let decoded = decodeDownsampledImage(from: rawData, maxOutputSide: maxOutputSide, targetAspect: nil)
                    ?? UIImage(data: rawData)?.normalizedUp() else {
                return nil
            }
            return stampUploadedImage(decoded, fields: fields, timeString: timeString)
        }
    }

    /// Đóng dấu ảnh tải từ album: giữ nguyên tỉ lệ gốc, cạnh dài tối đa 2400px, JPEG 0.95.
    static func stampUploadedImage(
        _ rawImage: UIImage,
        fields: OverlayFields,
        timeString: String = currentTimeString()
    ) -> (image: UIImage, jpegData: Data)? {
        autoreleasepool {
            let normalized = rawImage.normalizedUp()
            let srcW = normalized.size.width
            let srcH = normalized.size.height
            guard srcW > 0, srcH > 0 else { return nil }

            let scale = min(1.0, maxOutputSide / max(srcW, srcH))
            let outW = max(1, round(srcW * scale))
            let outH = max(1, round(srcH * scale))
            let outSize = CGSize(width: outW, height: outH)

            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            format.opaque = true

            let renderer = UIGraphicsImageRenderer(size: outSize, format: format)
            let stamped = renderer.image { ctx in
                ctx.cgContext.interpolationQuality = .high
                normalized.draw(in: CGRect(origin: .zero, size: outSize))
                drawOverlayText(in: ctx.cgContext, size: outSize, fields: fields, timeString: timeString)
                drawLogo(in: ctx.cgContext, size: outSize, logo: bundledLogo)
            }

            guard let data = stamped.jpegData(compressionQuality: jpegQuality) else { return nil }
            return (stamped, data)
        }
    }

    /// Render lớp overlay trong suốt (chữ + logo) cho live preview camera.
    static func renderTransparentOverlay(
        size: CGSize,
        scale: CGFloat,
        fields: OverlayFields,
        timeString: String
    ) -> UIImage? {
        guard size.width > 2, size.height > 2 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(scale, 3.0)
        format.opaque = false

        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            drawOverlayText(in: ctx.cgContext, size: size, fields: fields, timeString: timeString)
            drawLogo(in: ctx.cgContext, size: size, logo: bundledLogo)
        }
    }

    /// Đóng dấu chữ 2 cột + logo lên video đã quay bằng GPU CoreImage (giữ nguyên âm thanh & hướng video).
    /// Trả về URL file `.mp4` đã đóng dấu, hoặc fallback `nil` nếu export gặp lỗi.
    static func stampVideo(
        inputURL: URL,
        fields: OverlayFields,
        timeString: String = currentTimeString()
    ) async -> URL? {
        let asset = AVURLAsset(url: inputURL)
        guard let tracks = try? await asset.loadTracks(withMediaType: .video),
              let videoTrack = tracks.first else {
            return nil
        }

        let naturalSize = (try? await videoTrack.load(.naturalSize)) ?? .zero
        let preferredTransform = (try? await videoTrack.load(.preferredTransform)) ?? .identity
        let transformed = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        let renderSize = CGSize(width: abs(transformed.width), height: abs(transformed.height))
        guard renderSize.width > 16, renderSize.height > 16 else { return nil }

        guard let overlayUI = renderTransparentOverlay(
            size: renderSize,
            scale: 1.0,
            fields: fields,
            timeString: timeString
        ), let overlayCI = CIImage(image: overlayUI) else {
            return nil
        }

        let context = ciContext
        let composition = AVMutableVideoComposition(asset: asset, applyingCIFiltersWithHandler: { request in
            let source = request.sourceImage
            let srcExtent = source.extent
            let overlayExtent = overlayCI.extent

            let positionedOverlay: CIImage
            if abs(srcExtent.width - overlayExtent.width) > 1 || abs(srcExtent.height - overlayExtent.height) > 1 {
                let sx = srcExtent.width / max(1, overlayExtent.width)
                let sy = srcExtent.height / max(1, overlayExtent.height)
                positionedOverlay = overlayCI
                    .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
                    .transformed(by: CGAffineTransform(translationX: srcExtent.origin.x, y: srcExtent.origin.y))
            } else if srcExtent.origin != .zero {
                positionedOverlay = overlayCI.transformed(
                    by: CGAffineTransform(translationX: srcExtent.origin.x, y: srcExtent.origin.y)
                )
            } else {
                positionedOverlay = overlayCI
            }

            let composited = positionedOverlay.composited(over: source).cropped(to: srcExtent)
            request.finish(with: composited, context: context)
        })

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ppv_vid_\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: outputURL)

        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            return nil
        }
        exporter.outputURL = outputURL
        exporter.outputFileType = .mp4
        exporter.shouldOptimizeForNetworkUse = true
        exporter.videoComposition = composition

        await withCheckedContinuation { continuation in
            exporter.exportAsynchronously {
                continuation.resume()
            }
        }

        if exporter.status == .completed, FileManager.default.fileExists(atPath: outputURL.path) {
            return outputURL
        }
        try? FileManager.default.removeItem(at: outputURL)
        return nil
    }

    /// Tạo nhanh ảnh thu nhỏ từ khung hình đầu tiên của video.
    static func videoThumbnail(from url: URL, maxSide: CGFloat = 140) -> UIImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxSide, height: maxSide)
        guard let cgImage = try? generator.copyCGImage(at: .zero, actualTime: nil) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    // MARK: - Fast ImageIO Downsampling

    /// Giải mã ảnh + tự xoay đúng EXIF orientation ngay trong phần cứng ImageIO ở kích thước đủ dùng.
    private static func decodeDownsampledImage(
        from data: Data,
        maxOutputSide: CGFloat,
        targetAspect: CGFloat?
    ) -> UIImage? {
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOpts as CFDictionary) else {
            return nil
        }

        // Tính cạnh lớn tối ưu đủ giữ trọn độ nét 2400px sau khi crop 2:3 hoặc 3:2
        var maxPixel = Int(ceil(maxOutputSide))
        if let targetAspect,
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let rawWNum = props[kCGImagePropertyPixelWidth] as? NSNumber,
           let rawHNum = props[kCGImagePropertyPixelHeight] as? NSNumber {
            let rawW = CGFloat(rawWNum.doubleValue)
            let rawH = CGFloat(rawHNum.doubleValue)
            if rawW > 0, rawH > 0 {
                let orientationRaw = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
                let isRotated90 = (5...8).contains(orientationRaw)
                let effW = isRotated90 ? rawH : rawW
                let effH = isRotated90 ? rawW : rawH
                let crop = computeCoverCrop(srcW: effW, srcH: effH, dstAspect: targetAspect)
                let cropLongest = max(crop.width, crop.height)
                let srcLongest = max(effW, effH)
                if cropLongest > 0 {
                    let neededSrcLongest = maxOutputSide * (srcLongest / cropLongest)
                    maxPixel = Int(ceil(min(srcLongest, neededSrcLongest)))
                }
            }
        }

        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixel)
        ]

        guard let cgImg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImg, scale: 1.0, orientation: .up)
    }

    private static func makeFastThumbnail(from image: UIImage, maxSide: CGFloat) -> UIImage {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image }
        let ratio = min(1.0, maxSide / max(size.width, size.height))
        let target = CGSize(width: max(1, round(size.width * ratio)), height: max(1, round(size.height * ratio)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    // MARK: - Core Drawing Primitives

    private static func applyColorTemperature(_ kelvin: Float, to image: UIImage) -> UIImage? {
        guard let cgImg = image.cgImage,
              let filter = CIFilter(name: "CITemperatureAndTint") else {
            return nil
        }
        let ciImage = CIImage(cgImage: cgImg)
        filter.setValue(ciImage, forKey: kCIInputImageKey)
        filter.setValue(CIVector(x: CGFloat(kelvin), y: 0), forKey: "inputNeutral")
        filter.setValue(CIVector(x: 5500, y: 0), forKey: "inputTargetNeutral")
        guard let output = filter.outputImage,
              let renderedCG = ciContext.createCGImage(output, from: ciImage.extent) else {
            return nil
        }
        return UIImage(cgImage: renderedCG, scale: image.scale, orientation: .up)
    }

    static func computeCoverCrop(srcW: CGFloat, srcH: CGFloat, dstAspect: CGFloat) -> CGRect {
        let srcAspect = srcW / srcH
        if srcAspect > dstAspect {
            let sh = srcH
            let sw = srcH * dstAspect
            let sx = (srcW - sw) / 2.0
            return CGRect(x: sx, y: 0, width: sw, height: sh)
        } else {
            let sw = srcW
            let sh = srcW / dstAspect
            let sy = (srcH - sh) / 2.0
            return CGRect(x: 0, y: sy, width: sw, height: sh)
        }
    }

    private struct TextPart {
        let text: String
        let color: UIColor
    }

    static func drawOverlayText(
        in cgCtx: CGContext,
        size: CGSize,
        fields: OverlayFields,
        timeString: String
    ) {
        let w = size.width
        let h = size.height
        let layout = fields.photoLayout
        let isLandscape = w > h
        let scaleFactor: CGFloat = isLandscape ? 0.6 : 0.9

        let fontSize = max(7.5, w * 0.026 * scaleFactor)
        let lineHeight = fontSize * 1.3
        let font = UIFont.systemFont(ofSize: fontSize, weight: .heavy)
        let measureAttrs: [NSAttributedString.Key: Any] = [.font: font]

        let leftX = w * 0.035
        let rightEdgeX = w * 0.965
        let colDivider = w * 0.46
        let colGap = w * 0.02
        let maxWidthLeft = max(fontSize * 3.0, colDivider - leftX - colGap)
        let maxWidthRight = max(fontSize * 3.0, rightEdgeX - colDivider - colGap)

        func measure(_ str: String) -> CGFloat {
            (str as NSString).size(withAttributes: measureAttrs).width
        }

        func wrapVarying(_ text: String, firstMax: CGFloat, restMax: CGFloat) -> [String] {
            var lines: [String] = []
            var currentMax = firstMax

            func hardBreak(_ word: String) -> String {
                var chunk = ""
                for ch in word {
                    let test = chunk + String(ch)
                    if !chunk.isEmpty && measure(test) > currentMax {
                        lines.append(chunk)
                        chunk = String(ch)
                        currentMax = restMax
                    } else {
                        chunk = test
                    }
                }
                return chunk
            }

            let words = text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
            var line = ""
            for word in words {
                if measure(word) > currentMax {
                    if !line.isEmpty {
                        lines.append(line)
                        line = ""
                        currentMax = restMax
                    }
                    line = hardBreak(word)
                    continue
                }
                let test = line.isEmpty ? word : "\(line) \(word)"
                if measure(test) > currentMax {
                    lines.append(line)
                    line = word
                    currentMax = restMax
                } else {
                    line = test
                }
            }
            if !line.isEmpty {
                lines.append(line)
            }
            return lines
        }

        func buildFieldLines(label: String, value: String, maxWidth: CGFloat, labelColor: UIColor) -> [[TextPart]] {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return [] }
            let labelText = "\(label) : "
            let labelWidth = measure(labelText)
            let firstMax = max(fontSize * 2.0, maxWidth - labelWidth)
            let valueLines = wrapVarying(trimmed, firstMax: firstMax, restMax: maxWidth)
            return valueLines.enumerated().map { idx, lineText in
                if idx == 0 {
                    return [
                        TextPart(text: labelText, color: labelColor),
                        TextPart(text: lineText, color: valueColor)
                    ]
                }
                return [TextPart(text: lineText, color: valueColor)]
            }
        }

        func lines(for photoLine: PhotoLine, maxWidth: CGFloat) -> [[TextPart]] {
            switch photoLine {
            case .time:
                return buildFieldLines(label: "Time", value: timeString, maxWidth: maxWidth, labelColor: timeColor)
            case .field(let key):
                return buildFieldLines(
                    label: key.photoLabel,
                    value: fields[key],
                    maxWidth: maxWidth,
                    labelColor: key.photoUIColor
                )
            }
        }

        let leftGroups = layout.left.map { lines(for: $0, maxWidth: maxWidthLeft) }
        let rightGroups = layout.right.map { lines(for: $0, maxWidth: maxWidthRight) }

        let leftLineCount = leftGroups.reduce(0) { $0 + $1.count }
        let rightLineCount = rightGroups.reduce(0) { $0 + $1.count }
        let maxLineCount = max(leftLineCount, rightLineCount, 1)

        // Tính vị trí Y sao cho khớp baseline của Canvas 2D
        let bottomPad = fontSize * 0.9
        let baselineStartY = h - bottomPad - CGFloat(maxLineCount - 1) * lineHeight
        let ascender = font.ascender

        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.8)
        shadow.shadowBlurRadius = fontSize * 0.26
        shadow.shadowOffset = CGSize(width: 0, height: fontSize * 0.05)

        func drawLine(_ parts: [TextPart], atX startX: CGFloat, baselineY: CGFloat) {
            var cx = startX
            let topY = baselineY - ascender
            for part in parts {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: part.color,
                    .shadow: shadow
                ]
                let nsText = part.text as NSString
                nsText.draw(at: CGPoint(x: cx, y: topY), withAttributes: attrs)
                cx += nsText.size(withAttributes: measureAttrs).width
            }
        }

        func drawColumn(atX x: CGFloat, groups: [[[TextPart]]]) {
            var y = baselineStartY
            for group in groups {
                for lineParts in group {
                    drawLine(lineParts, atX: x, baselineY: y)
                    y += lineHeight
                }
            }
        }

        cgCtx.saveGState()
        drawColumn(atX: leftX, groups: leftGroups)

        // Cột phải: căn TRÁI các dòng theo dòng dài nhất và dồn sát lề phải 96.5%
        var rightBlockWidth: CGFloat = 0
        for group in rightGroups {
            for parts in group {
                let lineWidth = parts.reduce(CGFloat(0)) { $0 + measure($1.text) }
                if lineWidth > rightBlockWidth {
                    rightBlockWidth = lineWidth
                }
            }
        }
        drawColumn(atX: rightEdgeX - rightBlockWidth, groups: rightGroups)
        cgCtx.restoreGState()
    }

    static func drawLogo(in cgCtx: CGContext, size: CGSize, logo: UIImage?) {
        guard let logo, logo.size.width > 0, logo.size.height > 0 else { return }
        let isLandscape = size.width > size.height
        let logoW = isLandscape ? (size.width * 0.22 * 0.6) : (size.width * 0.22 * 0.9)
        let logoH = logoW * (logo.size.height / logo.size.width)
        let marginX = size.width * 0.03
        let marginY = size.height * 0.025
        let rect = CGRect(x: size.width - logoW - marginX, y: marginY, width: logoW, height: logoH)
        logo.draw(in: rect)
    }
}

// MARK: - UIImage Orientation Normalization

extension UIImage {
    func normalizedUp() -> UIImage {
        if imageOrientation == .up { return self }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
