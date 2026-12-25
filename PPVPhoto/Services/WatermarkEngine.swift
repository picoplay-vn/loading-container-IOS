import CoreGraphics
import CoreImage
import UIKit

/// Bộ xử lý vẽ Watermark (chữ 2 cột có bóng mềm + logo công ty góc trên-phải)
/// Dùng chung cho Live Overlay, Chụp ảnh từ Camera và Tải ảnh từ Album (100% WYSIWYG).
enum WatermarkEngine {
    static let maxOutputSide: CGFloat = 2400
    static let jpegQuality: CGFloat = 0.95

    private static let timeColor = UIColor(hex: 0x3AAAFF)
    private static let valueColor = UIColor.white

    static func currentTimeString(date: Date = Date()) -> String {
        let cal = Calendar.current
        let hh = String(format: "%02d", cal.component(.hour, from: date))
        let mm = String(format: "%02d", cal.component(.minute, from: date))
        let dd = String(format: "%02d", cal.component(.day, from: date))
        let mo = String(format: "%02d", cal.component(.month, from: date))
        return "\(hh):\(mm)-\(dd)/\(mo)"
    }

    static var bundledLogo: UIImage? {
        UIImage(named: "PicoPlayLogo")
    }

    // MARK: - Public Stamping APIs

    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// Đóng dấu ảnh chụp từ camera: crop chính xác theo tỉ lệ khung ngắm (2:3 dọc hoặc 3:2 ngang),
    /// áp dụng nhiệt độ màu Kelvin (nếu thiết bị dùng software WB), sau đó vẽ chữ 2 cột + logo và xuất JPEG 0.95.
    static func stampCameraImage(
        _ rawImage: UIImage,
        targetAspect: CGFloat,
        fields: OverlayFields,
        timeString: String = currentTimeString(),
        softwareKelvin: Float? = nil
    ) -> (image: UIImage, jpegData: Data)? {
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
            cgCtx.setFillColor(UIColor.black.cgColor)
            cgCtx.fill(CGRect(origin: .zero, size: outSize))

            // Vẽ vùng crop của ảnh nguồn phủ kín outSize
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

    /// Đóng dấu ảnh tải từ album: giữ nguyên tỉ lệ gốc, cạnh dài tối đa 2400px, JPEG 0.95.
    static func stampUploadedImage(
        _ rawImage: UIImage,
        fields: OverlayFields,
        timeString: String = currentTimeString()
    ) -> (image: UIImage, jpegData: Data)? {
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
            normalized.draw(in: CGRect(origin: .zero, size: outSize))
            drawOverlayText(in: ctx.cgContext, size: outSize, fields: fields, timeString: timeString)
            drawLogo(in: ctx.cgContext, size: outSize, logo: bundledLogo)
        }

        guard let data = stamped.jpegData(compressionQuality: jpegQuality) else { return nil }
        return (stamped, data)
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
        let scaleFactor: CGFloat = isLandscape ? 0.6 : 1.0

        let fontSize = max(9.0, round(w * 0.026 * scaleFactor))
        let lineHeight = fontSize * 1.3
        let font = UIFont.systemFont(ofSize: fontSize, weight: .heavy)

        let leftX = w * 0.035
        let rightEdgeX = w * 0.965
        let colDivider = w * 0.46
        let colGap = w * 0.02
        let maxWidthLeft = max(fontSize * 3.0, colDivider - leftX - colGap)
        let maxWidthRight = max(fontSize * 3.0, rightEdgeX - colDivider - colGap)

        func measure(_ str: String) -> CGFloat {
            (str as NSString).size(withAttributes: [.font: font]).width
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
                cx += nsText.size(withAttributes: [.font: font]).width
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
