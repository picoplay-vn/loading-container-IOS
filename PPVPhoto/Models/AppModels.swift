import AVFoundation
import Photos
import SwiftUI
import UIKit

enum PhotoOrientation: String, Codable, Equatable {
    case portrait
    case landscapeLeft   // Đỉnh máy quay sang trái (xoay ngược chiều kim đồng hồ)
    case landscapeRight  // Đỉnh máy quay sang phải (xoay cùng chiều kim đồng hồ)

    var isLandscape: Bool {
        self != .portrait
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

enum CaptureMode: String, Equatable {
    case photo
    case video

    var toggled: CaptureMode {
        self == .photo ? .video : .photo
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
        case .containerNo: return "Cont No"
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
        case .item: return "Item"
        case .containerNo: return "Container / Seal"
        case .sealNo: return "Seal no"
        case .project: return "Project"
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

struct AlbumPhoto: Identifiable, Equatable {
    let asset: PHAsset
    let revision: Int

    var id: String { asset.localIdentifier }
    var creationDate: Date { asset.creationDate ?? Date.distantPast }
    var isVideo: Bool { asset.mediaType == .video }
    var duration: TimeInterval { asset.duration }

    var formattedDuration: String {
        let total = max(0, Int(round(duration)))
        let minutes = total / 60
        let seconds = total % 60
        return String(format: "%d:%02d", minutes, seconds)
    }

    static func == (lhs: AlbumPhoto, rhs: AlbumPhoto) -> Bool {
        lhs.id == rhs.id &&
        lhs.revision == rhs.revision &&
        lhs.asset.modificationDate == rhs.asset.modificationDate
    }
}

enum GalleryFilterCategory: String, CaseIterable, Identifiable {
    case all
    case container
    case item
    case project

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "Tất cả"
        case .container: return "Container"
        case .item: return "Item"
        case .project: return "Dự án"
        }
    }

    var searchPlaceholder: String {
        switch self {
        case .all: return "Tìm container, item, dự án..."
        case .container: return "Tìm theo Container / Seal..."
        case .item: return "Tìm theo Item..."
        case .project: return "Tìm theo Dự án..."
        }
    }
}

struct PhotoTagMetadata: Codable, Equatable {
    var containerNo: String
    var sealNo: String
    var item: String
    var project: String
    var shipment: String
    var package: String

    init(
        containerNo: String = "",
        sealNo: String = "",
        item: String = "",
        project: String = "",
        shipment: String = "",
        package: String = ""
    ) {
        self.containerNo = containerNo.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sealNo = sealNo.trimmingCharacters(in: .whitespacesAndNewlines)
        self.item = item.trimmingCharacters(in: .whitespacesAndNewlines)
        self.project = project.trimmingCharacters(in: .whitespacesAndNewlines)
        self.shipment = shipment.trimmingCharacters(in: .whitespacesAndNewlines)
        self.package = package.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    init(fields: OverlayFields) {
        if fields.mode == .item {
            self.init(
                containerNo: "",
                sealNo: "",
                item: fields.item,
                project: fields.project,
                shipment: "",
                package: ""
            )
        } else {
            self.init(
                containerNo: fields.containerNo,
                sealNo: fields.sealNo,
                item: "",
                project: fields.project,
                shipment: fields.shipment,
                package: fields.package
            )
        }
    }

    var hasContainer: Bool { !containerNo.isEmpty || !sealNo.isEmpty }
    var hasItem: Bool { !item.isEmpty }
    var hasProject: Bool { !project.isEmpty }
    var isEmpty: Bool {
        containerNo.isEmpty && sealNo.isEmpty && item.isEmpty && project.isEmpty && shipment.isEmpty && package.isEmpty
    }

    var containerDisplay: String {
        if !containerNo.isEmpty { return containerNo }
        return sealNo
    }
}

struct UploadBatchItem: Identifiable {
    let id: String
    let jpegData: Data
    let image: UIImage
    let metadata: PhotoTagMetadata?

    init(id: String, jpegData: Data, image: UIImage, metadata: PhotoTagMetadata? = nil) {
        self.id = id
        self.jpegData = jpegData
        self.image = image
        self.metadata = metadata
    }
}

struct PendingPreview: Identifiable {
    let id = UUID()
    let jpegData: Data
    let image: UIImage
    var savedToAlbum: Bool = false
    let metadata: PhotoTagMetadata?

    init(jpegData: Data, image: UIImage, savedToAlbum: Bool = false, metadata: PhotoTagMetadata? = nil) {
        self.jpegData = jpegData
        self.image = image
        self.savedToAlbum = savedToAlbum
        self.metadata = metadata
    }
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
