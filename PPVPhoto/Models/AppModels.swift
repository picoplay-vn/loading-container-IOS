import AVFoundation
import SwiftUI
import UIKit

enum PhotoOrientation: String, Codable, Equatable {
    case portrait
    case landscapeLeft   // Đỉnh máy quay sang trái (xoay ngược chiều kim đồng hồ)
    case landscapeRight  // Đỉnh máy quay sang phải (xoay cùng chiều kim đồng hồ)

    var isLandscape: Bool {
        self != .portrait
    }

    var label: String {
        isLandscape ? "Ngang" : "Dọc"
    }

    /// Góc xoay lớp overlay chữ + logo trên khung preview giữ nguyên hướng dọc
    var overlayRotationDegrees: Double {
        switch self {
        case .portrait: return 0
        case .landscapeLeft: return 90
        case .landscapeRight: return -90
        }
    }

    /// Hướng ảnh xuất ra của AVCapturePhotoOutput (ngược chiều với UIDeviceOrientation trên iOS)
    var avCaptureOrientation: AVCaptureVideoOrientation {
        switch self {
        case .portrait: return .portrait
        case .landscapeLeft: return .landscapeRight
        case .landscapeRight: return .landscapeLeft
        }
    }

    var targetAspect: CGFloat {
        isLandscape ? (3.0 / 2.0) : (2.0 / 3.0)
    }
}

enum AppMode: String, Codable, CaseIterable, Identifiable {
    case item
    case loading

    var id: String { rawValue }

    var label: String {
        switch self {
        case .item: return "Item"
        case .loading: return "Loading"
        }
    }

    var fields: [FieldKey] {
        switch self {
        case .item: return [.item, .project]
        case .loading: return [.containerNo, .project, .shipment, .package]
        }
    }

    var toggled: AppMode {
        self == .item ? .loading : .item
    }
}

enum FieldKey: String, Codable, CaseIterable, Identifiable {
    case item
    case project
    case shipment
    case containerNo
    case sealNo
    case package

    var id: String { rawValue }

    /// Nhãn tiếng Anh in trên ảnh
    var photoLabel: String {
        switch self {
        case .item: return "Item"
        case .containerNo: return "Container No"
        case .sealNo: return "Seal No"
        case .project: return "Project"
        case .shipment: return "Shipment"
        case .package: return "Package"
        }
    }

    /// Màu nhãn in trên ảnh (khớp 100% canvasEngine.ts / modes.ts)
    var photoUIColor: UIColor {
        switch self {
        case .item: return UIColor(hex: 0xFF2D2D)
        case .containerNo: return UIColor(hex: 0xFF2D2D)
        case .sealNo: return UIColor(hex: 0x34D399)
        case .project: return UIColor(hex: 0xFF8000)
        case .shipment: return UIColor(hex: 0xFFC800)
        case .package: return UIColor(hex: 0xC084FC)
        }
    }

    /// Placeholder hiển thị trên UI (Tiếng Việt)
    var placeholder: String {
        switch self {
        case .item: return "Hạng mục"
        case .containerNo: return "Container / Seal"
        case .sealNo: return "Seal no"
        case .project: return "Tên dự án"
        case .shipment: return "Shipment"
        case .package: return "Package"
        }
    }

    /// Gradient màu của ô nhập liệu trên panel (khớp index.css)
    var buttonGradientColors: [Color] {
        switch self {
        case .item, .containerNo:
            return [Color(hex: 0xEF4444), Color(hex: 0xB4282D)]
        case .project:
            return [Color(hex: 0xFF9D3C), Color(hex: 0xD26E19)]
        case .shipment:
            return [Color(hex: 0x277BE8), Color(hex: 0x1E60B5)]
        case .sealNo:
            return [Color(hex: 0x34D399), Color(hex: 0x14A06E)]
        case .package:
            return [Color(hex: 0xA855F7), Color(hex: 0x7832C8)]
        }
    }

    var accentColor: Color {
        switch self {
        case .item, .containerNo: return Color(hex: 0xEF4444)
        case .project: return Color(hex: 0xFF9D3C)
        case .shipment: return Color(hex: 0x3B82F6)
        case .sealNo: return Color(hex: 0x34D399)
        case .package: return Color(hex: 0xA855F7)
        }
    }
}

enum PhotoLine: Equatable {
    case field(FieldKey)
    case time
}

struct OverlayFields: Codable, Equatable {
    var mode: AppMode = .item
    var item: String = ""
    var project: String = ""
    var shipment: String = ""
    var containerNo: String = ""
    var sealNo: String = ""
    var package: String = ""

    subscript(key: FieldKey) -> String {
        get {
            switch key {
            case .item: return item
            case .project: return project
            case .shipment: return shipment
            case .containerNo: return containerNo
            case .sealNo: return sealNo
            case .package: return package
            }
        }
        set {
            switch key {
            case .item: item = newValue
            case .project: project = newValue
            case .shipment: shipment = newValue
            case .containerNo: containerNo = newValue
            case .sealNo: sealNo = newValue
            case .package: package = newValue
            }
        }
    }

    func displayValue(for key: FieldKey) -> String {
        if key == .containerNo {
            let c = containerNo.trimmingCharacters(in: .whitespacesAndNewlines)
            let s = sealNo.trimmingCharacters(in: .whitespacesAndNewlines)
            if !c.isEmpty && !s.isEmpty { return "\(c) / \(s)" }
            if !s.isEmpty { return "/ \(s)" }
            return c
        }
        return self[key]
    }

    var summaryText: String {
        var parts: [String] = []
        if mode == .item {
            let i = item.trimmingCharacters(in: .whitespacesAndNewlines)
            let p = project.trimmingCharacters(in: .whitespacesAndNewlines)
            if !i.isEmpty { parts.append(i) }
            if !p.isEmpty { parts.append(p) }
        } else {
            let c = containerNo.trimmingCharacters(in: .whitespacesAndNewlines)
            let s = sealNo.trimmingCharacters(in: .whitespacesAndNewlines)
            let cs = [c, s].filter { !$0.isEmpty }.joined(separator: " / ")
            if !cs.isEmpty { parts.append(cs) }
            let p = project.trimmingCharacters(in: .whitespacesAndNewlines)
            if !p.isEmpty { parts.append(p) }
            let sh = shipment.trimmingCharacters(in: .whitespacesAndNewlines)
            if !sh.isEmpty { parts.append("Ship \(sh)") }
            let pk = package.trimmingCharacters(in: .whitespacesAndNewlines)
            if !pk.isEmpty { parts.append("Pkg \(pk)") }
        }
        return parts.joined(separator: " · ")
    }

    var photoLayout: (left: [PhotoLine], right: [PhotoLine]) {
        switch mode {
        case .item:
            return (left: [.field(.item)], right: [.field(.project), .time])
        case .loading:
            let hasContainerOrSeal =
                !containerNo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                !sealNo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if !hasContainerOrSeal {
                return (left: [.field(.project), .field(.package)], right: [.field(.shipment), .time])
            }
            return (
                left: [.field(.project), .field(.shipment), .field(.package)],
                right: [.field(.containerNo), .field(.sealNo), .time]
            )
        }
    }
}

struct SavedPreset: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    var fields: OverlayFields
}

struct GalleryItem: Codable, Identifiable, Equatable {
    let id: String
    let fileName: String
    let timestamp: TimeInterval
    let number: Int

    var date: Date { Date(timeIntervalSince1970: timestamp) }

    var downloadFileName: String {
        let cal = Calendar.current
        let d = date
        let mm = String(format: "%02d", cal.component(.month, from: d))
        let dd = String(format: "%02d", cal.component(.day, from: d))
        let yy = String(format: "%02d", cal.component(.year, from: d) % 100)
        return "img_\(number)_\(mm)_\(dd)_\(yy).jpg"
    }
}

struct UploadBatchItem: Identifiable {
    let id: String
    let jpegData: Data
    let image: UIImage
}

struct PendingPreview: Identifiable {
    let id = UUID()
    let jpegData: Data
    let image: UIImage
    var savedItem: GalleryItem?
}

// MARK: - Color Helpers

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1.0) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: alpha)
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}
