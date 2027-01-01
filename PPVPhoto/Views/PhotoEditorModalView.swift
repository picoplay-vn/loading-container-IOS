import SwiftUI
import UIKit

enum EditorTool: String, CaseIterable, Identifiable {
    case freehand
    case ellipse
    case rectangle
    case number
    case text

    var id: String { rawValue }

    var label: String {
        switch self {
        case .freehand: return "Vẽ tay"
        case .ellipse: return "Khoanh tròn"
        case .rectangle: return "Chữ nhật"
        case .number: return "Đánh số"
        case .text: return "Chữ"
        }
    }

    var systemImage: String {
        switch self {
        case .freehand: return "scribble.variable"
        case .ellipse: return "circle"
        case .rectangle: return "rectangle"
        case .number: return "number.circle"
        case .text: return "textformat"
        }
    }
}

private struct MarkupColorOption: Identifiable, Equatable {
    let hex: UInt32
    var id: UInt32 { hex }
    var color: Color { Color(hex: hex) }
}

private let editorColorPalette: [MarkupColorOption] = [
    MarkupColorOption(hex: 0xEF4444), // Red
    MarkupColorOption(hex: 0xFACC15), // Yellow
    MarkupColorOption(hex: 0x22C55E), // Green
    MarkupColorOption(hex: 0x38BDF8), // Blue
    MarkupColorOption(hex: 0xFFFFFF), // White
    MarkupColorOption(hex: 0x18181B)  // Black
]

enum PhotoAnnotation: Identifiable, Equatable {
    case freehand(id: UUID, points: [CGPoint], colorHex: UInt32, lineWidthRatio: CGFloat)
    case ellipse(id: UUID, rect: CGRect, colorHex: UInt32, lineWidthRatio: CGFloat)
    case rectangle(id: UUID, rect: CGRect, colorHex: UInt32, lineWidthRatio: CGFloat)
    case number(id: UUID, value: Int, center: CGPoint, colorHex: UInt32, sizeRatio: CGFloat)
    case text(id: UUID, value: String, center: CGPoint, colorHex: UInt32, fontSizeRatio: CGFloat)

    var id: UUID {
        switch self {
        case .freehand(let id, _, _, _): return id
        case .ellipse(let id, _, _, _): return id
        case .rectangle(let id, _, _, _): return id
        case .number(let id, _, _, _, _): return id
        case .text(let id, _, _, _, _): return id
        }
    }
}

private func isLightColorHex(_ hex: UInt32) -> Bool {
    let r = Double((hex >> 16) & 0xFF) / 255.0
    let g = Double((hex >> 8) & 0xFF) / 255.0
    let b = Double(hex & 0xFF) / 255.0
    return (0.299 * r + 0.587 * g + 0.114 * b) > 0.68
}

private func isVeryDarkColorHex(_ hex: UInt32) -> Bool {
    let r = Double((hex >> 16) & 0xFF) / 255.0
    let g = Double((hex >> 8) & 0xFF) / 255.0
    let b = Double(hex & 0xFF) / 255.0
    return (0.299 * r + 0.587 * g + 0.114 * b) < 0.18
}

/// Màn hình chỉnh sửa ảnh: Vẽ tay tự nắn nét mềm, Khoanh tròn, Chữ nhật, Đánh số tự động (1, 2, 3...),
/// Chữ nhập trực tiếp trên ảnh cực mượt, bảng màu có thêm màu tuỳ chọn tự lưu cho lần sau.
struct PhotoEditorModalView: View {
    let photo: AlbumPhoto
    @ObservedObject var galleryStore: GalleryStore
    let onClose: () -> Void
    let onSaved: (Bool) -> Void

    private static let customColorsKey = "ppv_editor_custom_colors_v1"
    private static let maxCustomColors = 8

    private static let minLineRatio: CGFloat = 0.003
    private static let maxLineRatio: CGFloat = 0.018
    private static let minFontRatio: CGFloat = 0.024
    private static let maxFontRatio: CGFloat = 0.120
    private static let minBadgeRatio: CGFloat = 0.044
    private static let maxBadgeRatio: CGFloat = 0.124

    @State private var baseImage: UIImage? = nil
    @State private var isLoadingImage: Bool = true
    @State private var isSaving: Bool = false

    @State private var selectedTool: EditorTool = .freehand
    @State private var preferredShapeTool: EditorTool = .rectangle
    @State private var selectedColorHex: UInt32 = 0xEF4444
    @State private var customColors: [UInt32] = PhotoEditorModalView.loadCustomColors()
    @State private var customPickerColor: Color = Color(hex: 0xA855F7)
    @State private var activeCustomColorSlot: Int? = nil

    /// Giá trị thanh kéo kích cỡ liên tục (0.0 ... 1.0)
    @State private var sizeSliderValue: CGFloat = 0.35

    @State private var annotations: [PhotoAnnotation] = []
    @State private var redoStack: [PhotoAnnotation] = []
    @State private var draftAnnotation: PhotoAnnotation? = nil

    // Interactive selection & dragging (Text & Number badges)
    @State private var selectedTextId: UUID? = nil
    @State private var selectedNumberId: UUID? = nil
    @State private var draggingItemId: UUID? = nil
    @State private var dragItemOrigin: CGPoint = .zero
    @State private var pinchStartRatio: CGFloat? = nil

    // Canvas pinch-to-zoom & pan (xem phóng to ảnh bằng 2 ngón tay, kéo di chuyển khi đã zoom)
    @State private var zoomScale: CGFloat = 1.0
    @State private var zoomStartScale: CGFloat? = nil
    @State private var zoomOffset: CGSize = .zero
    @State private var panStartOffset: CGSize = .zero
    @State private var isPanningCanvas: Bool = false
    @State private var isPanMode: Bool = false
    @State private var isPinchingCanvas: Bool = false
    @State private var pinchEndedAt: TimeInterval = 0

    // Smooth inline text editing directly over the canvas
    @State private var isInlineTextEditing: Bool = false
    @State private var editingTextId: UUID? = nil
    @State private var textDraft: String = ""
    @State private var pendingTextCenter: CGPoint = CGPoint(x: 0.5, y: 0.46)
    @FocusState private var textFieldFocused: Bool

    private let numberHaptic = UIImpactFeedbackGenerator(style: .light)
    private let shapeToggleHaptic = UIImpactFeedbackGenerator(style: .medium)

    private var currentLineWidthRatio: CGFloat {
        Self.minLineRatio + sizeSliderValue * (Self.maxLineRatio - Self.minLineRatio)
    }

    private var currentFontSizeRatio: CGFloat {
        Self.minFontRatio + sizeSliderValue * (Self.maxFontRatio - Self.minFontRatio)
    }

    private var currentBadgeSizeRatio: CGFloat {
        Self.minBadgeRatio + sizeSliderValue * (Self.maxBadgeRatio - Self.minBadgeRatio)
    }

    private var nextBadgeNumber: Int {
        let maxNum = annotations.compactMap { item -> Int? in
            if case .number(_, let num, _, _, _) = item { return num }
            return nil
        }.max() ?? 0
        return maxNum + 1
    }

    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                Divider().background(Color.white.opacity(0.08))
                canvasArea
                Divider().background(Color.white.opacity(0.08))
                bottomToolbar
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)

            if isInlineTextEditing {
                inlineTextEditorOverlay
                    .transition(.opacity)
                    .zIndex(30)
            }
        }
        .task(id: photo.id) {
            isLoadingImage = true
            baseImage = await galleryStore.loadFullImage(for: photo.asset)
            isLoadingImage = false
            numberHaptic.prepare()
            shapeToggleHaptic.prepare()
        }
        .onChange(of: customPickerColor) { newColor in
            handleCustomColorPicked(newColor)
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                onClose()
            } label: {
                Text("Huỷ")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(.white.opacity(0.85))
                    .padding(.horizontal, 6)
                    .frame(height: 36)
            }
            .buttonStyle(.plain)
            .disabled(isSaving)

            Spacer()

            HStack(spacing: 6) {
                Button {
                    undo()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.09))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(annotations.isEmpty || isSaving)
                .opacity(annotations.isEmpty ? 0.32 : 1)

                Button {
                    redo()
                } label: {
                    Image(systemName: "arrow.uturn.forward")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.09))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(redoStack.isEmpty || isSaving)
                .opacity(redoStack.isEmpty ? 0.32 : 1)

                if !annotations.isEmpty {
                    Button {
                        annotations.removeAll()
                        redoStack.removeAll()
                        selectedTextId = nil
                        selectedNumberId = nil
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(Color(hex: 0xFCA5A5))
                            .frame(width: 34, height: 34)
                            .background(Color(hex: 0xEF4444, opacity: 0.16))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isSaving)
                }
            }

            Spacer()

            Button {
                commitSave()
            } label: {
                Group {
                    if isSaving {
                        ProgressView()
                            .tint(.black)
                            .scaleEffect(0.8)
                    } else {
                        Text("Xong")
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundColor(.black)
                    }
                }
                .padding(.horizontal, 16)
                .frame(height: 34)
                .background(Color.white)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isSaving || baseImage == nil)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.black)
    }

    // MARK: - Canvas Area

    private var canvasArea: some View {
        GeometryReader { geo in
            ZStack {
                Color.black

                if isLoadingImage {
                    ProgressView()
                        .tint(.white)
                } else if let image = baseImage {
                    let frame = fittedRect(for: image.size, inside: geo.size)
                    let minSide = min(frame.width, frame.height)

                    ZStack {
                        Image(uiImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: frame.width, height: frame.height)

                        Canvas { ctx, size in
                            let canvasMin = min(size.width, size.height)
                            for item in annotations {
                                drawVectorAnnotation(item, in: &ctx, size: size, minSide: canvasMin)
                            }
                            if let draft = draftAnnotation {
                                drawVectorAnnotation(draft, in: &ctx, size: size, minSide: canvasMin)
                            }
                        }
                        .frame(width: frame.width, height: frame.height)
                        .allowsHitTesting(false)

                        // Drawing / Number-tap / Text-tap gesture receiver (local image coordinates)
                        Color.clear
                            .contentShape(Rectangle())
                            .frame(width: frame.width, height: frame.height)
                            .allowsHitTesting(!isPanMode)
                            .gesture(drawingGesture(in: frame.size))

                        // Interactive Number Badges
                        ForEach(numberAnnotations) { item in
                            if case .number(let id, let num, let center, let hex, let sizeRatio) = item {
                                let isSelected = (selectedNumberId == id)
                                let diameter = max(22, minSide * sizeRatio)
                                let digitColor: Color = isLightColorHex(hex) ? Color(hex: 0x111111) : .white
                                let fontSize = diameter * (num >= 100 ? 0.40 : (num >= 10 ? 0.48 : 0.56))

                                ZStack(alignment: .topTrailing) {
                                    ZStack {
                                        Circle()
                                            .fill(Color(hex: hex))
                                            .frame(width: diameter, height: diameter)
                                            .shadow(color: .black.opacity(0.55), radius: max(2, diameter * 0.14), x: 0, y: max(1, diameter * 0.05))

                                        Text("\(num)")
                                            .font(.system(size: fontSize, weight: .bold, design: .rounded))
                                            .foregroundColor(digitColor)
                                            .minimumScaleFactor(0.6)
                                            .lineLimit(1)
                                    }
                                    .padding(4)
                                    .overlay(
                                        Circle()
                                            .stroke(isSelected ? Color(hex: 0x38BDF8) : Color.clear, lineWidth: 2)
                                    )

                                    if isSelected {
                                        Button {
                                            deleteAnnotation(id: id)
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 9, weight: .heavy))
                                                .foregroundColor(.white)
                                                .frame(width: 19, height: 19)
                                                .background(Color(hex: 0xEF4444))
                                                .overlay(Circle().stroke(Color.white, lineWidth: 1))
                                                .clipShape(Circle())
                                        }
                                        .buttonStyle(.plain)
                                        .offset(x: 5, y: -5)
                                    }
                                }
                                .position(
                                    x: center.x * frame.width,
                                    y: center.y * frame.height
                                )
                                .allowsHitTesting(selectedTool == .number && !isPanMode)
                                .onTapGesture {
                                    if isSelected {
                                        selectedNumberId = nil
                                    } else {
                                        selectNumberAnnotation(id: id, colorHex: hex, sizeRatio: sizeRatio)
                                    }
                                }
                                .gesture(
                                    DragGesture(minimumDistance: 3)
                                        .onChanged { valueDrag in
                                            if draggingItemId != id {
                                                draggingItemId = id
                                                dragItemOrigin = center
                                                selectNumberAnnotation(id: id, colorHex: hex, sizeRatio: sizeRatio)
                                            }
                                            let dx = valueDrag.translation.width / max(1, frame.width)
                                            let dy = valueDrag.translation.height / max(1, frame.height)
                                            let newCenter = CGPoint(
                                                x: min(max(dragItemOrigin.x + dx, 0.04), 0.96),
                                                y: min(max(dragItemOrigin.y + dy, 0.04), 0.96)
                                            )
                                            updateNumberCenter(id: id, newCenter: newCenter)
                                        }
                                        .onEnded { _ in
                                            draggingItemId = nil
                                        }
                                )
                            }
                        }

                        // Interactive Text Annotations
                        ForEach(textAnnotations) { item in
                            if case .text(let id, let value, let center, let hex, let fontRatio) = item {
                                let isBeingEdited = isInlineTextEditing && editingTextId == id
                                let isSelected = (selectedTextId == id) && !isBeingEdited
                                let fontSize = max(12, minSide * fontRatio)

                                ZStack(alignment: .topTrailing) {
                                    Text(value)
                                        .font(.system(size: fontSize, weight: .bold))
                                        .foregroundColor(Color(hex: hex))
                                        .multilineTextAlignment(.center)
                                        .shadow(color: .black.opacity(0.85), radius: max(2, fontSize * 0.14), x: 0, y: 1)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .stroke(
                                                    isSelected ? Color(hex: 0x38BDF8) : Color.clear,
                                                    lineWidth: 1.5
                                                )
                                        )

                                    if isSelected {
                                        Button {
                                            deleteAnnotation(id: id)
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 9.5, weight: .heavy))
                                                .foregroundColor(.white)
                                                .frame(width: 20, height: 20)
                                                .background(Color(hex: 0xEF4444))
                                                .overlay(Circle().stroke(Color.white, lineWidth: 1))
                                                .clipShape(Circle())
                                        }
                                        .buttonStyle(.plain)
                                        .offset(x: 7, y: -7)
                                    }
                                }
                                .opacity(isBeingEdited ? 0 : 1)
                                .position(
                                    x: center.x * frame.width,
                                    y: center.y * frame.height
                                )
                                .allowsHitTesting(selectedTool == .text && !isPanMode)
                                .onTapGesture {
                                    if isSelected {
                                        openInlineTextEditor(existingId: id, currentText: value, center: center, colorHex: hex, fontRatio: fontRatio)
                                    } else {
                                        selectTextAnnotation(id: id, colorHex: hex, fontRatio: fontRatio)
                                    }
                                }
                                .gesture(
                                    DragGesture(minimumDistance: 3)
                                        .onChanged { valueDrag in
                                            if draggingItemId != id {
                                                draggingItemId = id
                                                dragItemOrigin = center
                                                selectTextAnnotation(id: id, colorHex: hex, fontRatio: fontRatio)
                                            }
                                            let dx = valueDrag.translation.width / max(1, frame.width)
                                            let dy = valueDrag.translation.height / max(1, frame.height)
                                            let newCenter = CGPoint(
                                                x: min(max(dragItemOrigin.x + dx, 0.05), 0.95),
                                                y: min(max(dragItemOrigin.y + dy, 0.05), 0.95)
                                            )
                                            updateTextCenter(id: id, newCenter: newCenter)
                                        }
                                        .onEnded { _ in
                                            draggingItemId = nil
                                        }
                                )
                            }
                        }
                    }
                    .frame(width: frame.width, height: frame.height)
                    .scaleEffect(zoomScale)
                    .offset(zoomOffset)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .overlay {
                        if isPanMode {
                            Color.clear
                                .contentShape(Rectangle())
                                .gesture(panCanvasGesture(in: frame.size))
                                .onTapGesture(count: 2) {
                                    resetZoom()
                                }
                        }
                    }
                    .simultaneousGesture(canvasAndAnnotationPinchGesture(frameSize: frame.size))
                    .overlay(alignment: .top) {
                        if zoomScale > 1.03 {
                            HStack(spacing: 8) {
                                Button {
                                    isPanMode.toggle()
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: isPanMode ? "hand.draw.fill" : "pencil.tip")
                                            .font(.system(size: 11, weight: .bold))
                                        Text(isPanMode ? "Kéo ảnh" : "Đang vẽ")
                                            .font(.system(size: 11.5, weight: .bold))
                                    }
                                    .foregroundColor(isPanMode ? Color(hex: 0x38BDF8) : .white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.black.opacity(0.75))
                                    .overlay(
                                        Capsule().stroke(
                                            isPanMode ? Color(hex: 0x38BDF8, opacity: 0.7) : Color.white.opacity(0.22),
                                            lineWidth: 1
                                        )
                                    )
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    resetZoom()
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(String(format: "%.1f×", zoomScale))
                                            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                        Image(systemName: "arrow.counterclockwise")
                                            .font(.system(size: 10, weight: .bold))
                                    }
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.black.opacity(0.75))
                                    .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 1))
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.top, 8)
                            .transition(.opacity)
                        }
                    }
                } else {
                    Text("Không thể tải ảnh")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.white.opacity(0.6))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
    }

    /// Chụm/tách 2 ngón: nếu đang chọn chữ/số thì phóng to/thu nhỏ chữ/số đó;
    /// ngược lại phóng to/thu nhỏ toàn bộ ảnh (1x – 5x) và tự bật chế độ kéo ảnh bằng 1 ngón.
    private func canvasAndAnnotationPinchGesture(frameSize: CGSize) -> some Gesture {
        MagnificationGesture()
            .onChanged { scale in
                isPinchingCanvas = true
                draftAnnotation = nil

                if let numId = selectedNumberId,
                   let idx = annotations.firstIndex(where: { $0.id == numId }),
                   case .number(_, let num, let center, let hex, let currentRatio) = annotations[idx] {
                    if pinchStartRatio == nil { pinchStartRatio = currentRatio }
                    let base = pinchStartRatio ?? currentRatio
                    let clamped = min(max(base * scale, Self.minBadgeRatio), Self.maxBadgeRatio)
                    annotations[idx] = .number(id: numId, value: num, center: center, colorHex: hex, sizeRatio: clamped)
                    sizeSliderValue = (clamped - Self.minBadgeRatio) / (Self.maxBadgeRatio - Self.minBadgeRatio)
                    return
                }

                if let textId = selectedTextId,
                   let idx = annotations.firstIndex(where: { $0.id == textId }),
                   case .text(_, let value, let center, let hex, let currentRatio) = annotations[idx] {
                    if pinchStartRatio == nil { pinchStartRatio = currentRatio }
                    let base = pinchStartRatio ?? currentRatio
                    let clamped = min(max(base * scale, Self.minFontRatio), Self.maxFontRatio)
                    annotations[idx] = .text(id: textId, value: value, center: center, colorHex: hex, fontSizeRatio: clamped)
                    sizeSliderValue = (clamped - Self.minFontRatio) / (Self.maxFontRatio - Self.minFontRatio)
                    return
                }

                if zoomStartScale == nil {
                    zoomStartScale = zoomScale
                }
                let baseZoom = zoomStartScale ?? 1.0
                let nextScale = min(max(baseZoom * scale, 1.0), 5.0)
                zoomScale = nextScale
                zoomOffset = clampedZoomOffset(zoomOffset, scale: nextScale, frameSize: frameSize)
                if nextScale > 1.05 && !isPanMode {
                    isPanMode = true
                }
            }
            .onEnded { _ in
                pinchStartRatio = nil
                zoomStartScale = nil
                isPinchingCanvas = false
                pinchEndedAt = ProcessInfo.processInfo.systemUptime

                if zoomScale <= 1.04 {
                    resetZoom()
                }
            }
    }

    private func panCanvasGesture(in frameSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                guard !isPinchingCanvas else { return }
                if !isPanningCanvas {
                    isPanningCanvas = true
                    panStartOffset = zoomOffset
                }
                let candidate = CGSize(
                    width: panStartOffset.width + value.translation.width,
                    height: panStartOffset.height + value.translation.height
                )
                zoomOffset = clampedZoomOffset(candidate, scale: zoomScale, frameSize: frameSize)
            }
            .onEnded { _ in
                isPanningCanvas = false
            }
    }

    private func resetZoom() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            zoomScale = 1.0
            zoomOffset = .zero
            isPanMode = false
        }
    }

    private func clampedZoomOffset(_ offset: CGSize, scale: CGFloat, frameSize: CGSize) -> CGSize {
        let maxX = max(0, (frameSize.width * (scale - 1)) / 2)
        let maxY = max(0, (frameSize.height * (scale - 1)) / 2)
        return CGSize(
            width: min(max(offset.width, -maxX), maxX),
            height: min(max(offset.height, -maxY), maxY)
        )
    }

    // MARK: - Bottom Toolbar

    private var bottomToolbar: some View {
        VStack(spacing: 10) {
            // Row 1: Continuous size slider (nét bút / cỡ số / cỡ chữ)
            HStack(spacing: 12) {
                if selectedTool == .text || selectedTextId != nil {
                    Text("Aa")
                        .font(.system(size: 11 + sizeSliderValue * 8, weight: .bold))
                        .foregroundColor(isVeryDarkColorHex(selectedColorHex) ? .white : Color(hex: selectedColorHex))
                        .frame(width: 28, height: 24)
                } else if selectedTool == .number || selectedNumberId != nil {
                    let previewSize: CGFloat = 16 + sizeSliderValue * 10
                    ZStack {
                        Circle()
                            .fill(Color(hex: selectedColorHex))
                            .frame(width: previewSize, height: previewSize)
                        Text("\(nextBadgeNumber)")
                            .font(.system(size: previewSize * 0.55, weight: .bold, design: .rounded))
                            .foregroundColor(isLightColorHex(selectedColorHex) ? Color(hex: 0x111111) : .white)
                    }
                    .frame(width: 28, height: 24)
                } else {
                    Circle()
                        .fill(isVeryDarkColorHex(selectedColorHex) ? .white : Color(hex: selectedColorHex))
                        .frame(width: 4 + sizeSliderValue * 14, height: 4 + sizeSliderValue * 14)
                        .frame(width: 28, height: 24)
                }

                Slider(value: $sizeSliderValue, in: 0...1)
                    .tint(.white)
                    .onChange(of: sizeSliderValue) { newVal in
                        if let selId = selectedTextId,
                           let idx = annotations.firstIndex(where: { $0.id == selId }),
                           case .text(_, let value, let center, let hex, _) = annotations[idx] {
                            let newRatio = Self.minFontRatio + newVal * (Self.maxFontRatio - Self.minFontRatio)
                            annotations[idx] = .text(id: selId, value: value, center: center, colorHex: hex, fontSizeRatio: newRatio)
                        } else if let numId = selectedNumberId,
                                  let idx = annotations.firstIndex(where: { $0.id == numId }),
                                  case .number(_, let num, let center, let hex, _) = annotations[idx] {
                            let newRatio = Self.minBadgeRatio + newVal * (Self.maxBadgeRatio - Self.minBadgeRatio)
                            annotations[idx] = .number(id: numId, value: num, center: center, colorHex: hex, sizeRatio: newRatio)
                        }
                    }

                if selectedTextId != nil {
                    Button {
                        if let selId = selectedTextId,
                           let item = annotations.first(where: { $0.id == selId }),
                           case .text(_, let val, let center, let hex, let ratio) = item {
                            openInlineTextEditor(existingId: selId, currentText: val, center: center, colorHex: hex, fontRatio: ratio)
                        }
                    } label: {
                        Text("Sửa")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(Color.white.opacity(0.14))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)

            // Row 2: Color swatches + Saved custom colors + Native ColorPicker
            colorPaletteBar

            // Row 3: 4 Tool selector buttons (gộp chữ nhật & tròn thành 1 nút — giữ để chuyển)
            HStack(spacing: 6) {
                toolIconButton(for: .freehand)

                // Nút hình học gộp: bấm chọn hình hiện tại, giữ để chuyển Chữ nhật <-> Hình tròn
                let shapeActive = (selectedTool == .rectangle || selectedTool == .ellipse) && !isPanMode
                Image(systemName: preferredShapeTool.systemImage)
                    .font(.system(size: 21, weight: shapeActive ? .bold : .regular))
                    .foregroundColor(shapeActive ? .white : .white.opacity(0.42))
                    .scaleEffect(shapeActive ? 1.12 : 1.0)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .contentShape(Rectangle())
                    .animation(.spring(response: 0.22, dampingFraction: 0.72), value: preferredShapeTool)
                    .onTapGesture {
                        handleToolTap(preferredShapeTool)
                    }
                    .onLongPressGesture(minimumDuration: 0.35) {
                        toggleShapeTool()
                    }
                    .accessibilityLabel(preferredShapeTool.label)
                    .accessibilityHint("Giữ để chuyển giữa hình chữ nhật và hình tròn")

                toolIconButton(for: .number)
                toolIconButton(for: .text)
            }
            .padding(.horizontal, 10)
        }
        .padding(.top, 10)
        .padding(.bottom, 14)
        .background(Color.black)
    }

    // MARK: - Color Palette Bar (Mặc định + Màu tuỳ chọn đã lưu + Bộ chọn màu)

    private var colorPaletteBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                // Default colors
                ForEach(editorColorPalette) { option in
                    colorSwatchButton(hex: option.hex, isCustom: false)
                }

                // Saved custom colors (nhấn giữ để xoá)
                if !customColors.isEmpty {
                    Rectangle()
                        .fill(Color.white.opacity(0.18))
                        .frame(width: 1, height: 18)

                    ForEach(customColors, id: \.self) { hex in
                        colorSwatchButton(hex: hex, isCustom: true)
                    }
                }

                // Native iOS ColorPicker (chọn màu tuỳ chọn & tự lưu cho lần sau)
                ColorPicker("", selection: $customPickerColor, supportsOpacity: false)
                    .labelsHidden()
                    .scaleEffect(0.95)
                    .frame(width: 28, height: 28)
                    .accessibilityLabel("Chọn màu tuỳ chọn")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private func colorSwatchButton(hex: UInt32, isCustom: Bool) -> some View {
        let active = selectedColorHex == hex
        let needsOutline = isVeryDarkColorHex(hex)

        let button = Button {
            activeCustomColorSlot = nil
            applySelectedColor(hex)
        } label: {
            Circle()
                .fill(Color(hex: hex))
                .frame(width: 26, height: 26)
                .overlay(
                    Circle()
                        .stroke(needsOutline ? Color.white.opacity(0.45) : Color.clear, lineWidth: 1)
                )
                .overlay(
                    Circle()
                        .stroke(Color.white, lineWidth: active ? 2.5 : 0)
                        .padding(-3)
                )
        }
        .buttonStyle(.plain)

        if isCustom {
            button.contextMenu {
                Button(role: .destructive) {
                    removeCustomColor(hex)
                } label: {
                    Label("Xoá màu này", systemImage: "trash")
                }
            }
        } else {
            button
        }
    }

    // MARK: - Smooth Inline Text Editor Overlay (không popup hộp thoại rườm rà)

    private var inlineTextEditorOverlay: some View {
        ZStack {
            // Chạm vùng trống bên ngoài để hoàn tất ngay lập tức
            Color.black.opacity(0.38)
                .ignoresSafeArea()
                .onTapGesture {
                    commitInlineText()
                }

            VStack(spacing: 0) {
                // Header siêu gọn: Huỷ / Xoá (nếu đang sửa) và Xong
                HStack {
                    Button {
                        cancelInlineText()
                    } label: {
                        Text("Huỷ")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(.white.opacity(0.9))
                            .padding(.horizontal, 10)
                            .frame(height: 34)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    if let existingId = editingTextId {
                        Button {
                            deleteAnnotation(id: existingId)
                            cancelInlineText()
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(Color(hex: 0xFCA5A5))
                                .frame(width: 34, height: 34)
                                .background(Color(hex: 0xEF4444, opacity: 0.22))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        commitInlineText()
                    } label: {
                        Text("Xong")
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 16)
                            .frame(height: 34)
                            .background(Color.white)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)

                Spacer()

                // Nhập trực tiếp bằng đúng cỡ chữ, màu chữ và bóng như trên ảnh
                let liveFontSize: CGFloat = 18 + sizeSliderValue * 22
                TextField("Nhập chữ...", text: $textDraft, axis: .vertical)
                    .lineLimit(1...5)
                    .multilineTextAlignment(.center)
                    .font(.system(size: liveFontSize, weight: .bold))
                    .foregroundColor(Color(hex: selectedColorHex))
                    .tint(isVeryDarkColorHex(selectedColorHex) ? Color(hex: 0x111111) : Color(hex: selectedColorHex))
                    .shadow(color: isVeryDarkColorHex(selectedColorHex) ? .clear : .black.opacity(0.85), radius: 4, x: 0, y: 1)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(isVeryDarkColorHex(selectedColorHex) ? Color.white.opacity(0.88) : Color.clear)
                    )
                    .padding(.horizontal, 20)
                    .focused($textFieldFocused)

                Spacer()

                // Thanh đổi cỡ chữ + bảng màu gắn ngay phía trên bàn phím
                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        Text("Aa")
                            .font(.system(size: 12 + sizeSliderValue * 6, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 26)
                        Slider(value: $sizeSliderValue, in: 0...1)
                            .tint(.white)
                    }
                    .padding(.horizontal, 16)

                    colorPaletteBar
                }
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.85))
            }
        }
    }

    // MARK: - Tool & Color Actions

    private func toolIconButton(for tool: EditorTool) -> some View {
        let active = (selectedTool == tool) && !isPanMode
        return Button {
            handleToolTap(tool)
        } label: {
            Image(systemName: tool.systemImage)
                .font(.system(size: 21, weight: active ? .bold : .regular))
                .foregroundColor(active ? .white : .white.opacity(0.42))
                .scaleEffect(active ? 1.12 : 1.0)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tool.label)
    }

    private func toggleShapeTool() {
        preferredShapeTool = (preferredShapeTool == .rectangle) ? .ellipse : .rectangle
        handleToolTap(preferredShapeTool)
        shapeToggleHaptic.impactOccurred()
        shapeToggleHaptic.prepare()
    }

    private func handleToolTap(_ tool: EditorTool) {
        isPanMode = false

        if tool == .text {
            let wasAlreadyText = (selectedTool == .text)
            selectedTool = .text
            selectedNumberId = nil
            // Mở bàn phím nhập chữ ngay lập tức nếu chưa có chữ nào hoặc bấm lại nút Chữ
            if wasAlreadyText || textAnnotations.isEmpty {
                openInlineTextEditor(
                    existingId: nil,
                    currentText: "",
                    center: CGPoint(x: 0.5, y: 0.46),
                    colorHex: selectedColorHex,
                    fontRatio: currentFontSizeRatio
                )
            }
            return
        }

        selectedTool = tool
        selectedTextId = nil
        if tool != .number {
            selectedNumberId = nil
        }
    }

    private func applySelectedColor(_ hex: UInt32) {
        selectedColorHex = hex
        if let selId = selectedTextId,
           let idx = annotations.firstIndex(where: { $0.id == selId }),
           case .text(_, let val, let center, _, let ratio) = annotations[idx] {
            annotations[idx] = .text(id: selId, value: val, center: center, colorHex: hex, fontSizeRatio: ratio)
        } else if let numId = selectedNumberId,
                  let idx = annotations.firstIndex(where: { $0.id == numId }),
                  case .number(_, let num, let center, _, let ratio) = annotations[idx] {
            annotations[idx] = .number(id: numId, value: num, center: center, colorHex: hex, sizeRatio: ratio)
        }
    }

    private func handleCustomColorPicked(_ color: Color) {
        let hex = Self.hexFromColor(color)
        applySelectedColor(hex)

        // Không lưu trùng vào danh sách màu tuỳ chọn nếu trùng màu mặc định
        if editorColorPalette.contains(where: { $0.hex == hex }) {
            return
        }

        if let slot = activeCustomColorSlot, customColors.indices.contains(slot) {
            customColors[slot] = hex
            // Loại bỏ trùng lặp ở vị trí khác nếu kéo trúng màu đã lưu trước đó
            var deduplicated: [UInt32] = []
            for (i, c) in customColors.enumerated() {
                if i == slot || !deduplicated.contains(c) {
                    deduplicated.append(c)
                }
            }
            customColors = deduplicated
            activeCustomColorSlot = customColors.firstIndex(of: hex)
        } else if let existingIdx = customColors.firstIndex(of: hex) {
            activeCustomColorSlot = existingIdx
        } else {
            customColors.append(hex)
            if customColors.count > Self.maxCustomColors {
                customColors.removeFirst(customColors.count - Self.maxCustomColors)
            }
            activeCustomColorSlot = customColors.count - 1
        }
        Self.saveCustomColors(customColors)
    }

    private func removeCustomColor(_ hex: UInt32) {
        customColors.removeAll { $0 == hex }
        activeCustomColorSlot = nil
        Self.saveCustomColors(customColors)
        if selectedColorHex == hex {
            selectedColorHex = editorColorPalette.first?.hex ?? 0xEF4444
        }
    }

    private static func loadCustomColors() -> [UInt32] {
        guard let raw = UserDefaults.standard.array(forKey: customColorsKey) as? [Int] else {
            return []
        }
        return raw.prefix(maxCustomColors).map { UInt32(max(0, min($0, 0xFFFFFF))) }
    }

    private static func saveCustomColors(_ colors: [UInt32]) {
        UserDefaults.standard.set(colors.map { Int($0) }, forKey: customColorsKey)
    }

    private static func hexFromColor(_ color: Color) -> UInt32 {
        let uiColor = UIColor(color)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        if uiColor.getRed(&r, green: &g, blue: &b, alpha: &a) {
            let ri = UInt32(round(min(max(r, 0), 1) * 255))
            let gi = UInt32(round(min(max(g, 0), 1) * 255))
            let bi = UInt32(round(min(max(b, 0), 1) * 255))
            return (ri << 16) | (gi << 8) | bi
        }
        if let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
           let cg = uiColor.cgColor.converted(to: sRGB, intent: .defaultIntent, options: nil),
           let comps = cg.components, comps.count >= 3 {
            let ri = UInt32(round(min(max(comps[0], 0), 1) * 255))
            let gi = UInt32(round(min(max(comps[1], 0), 1) * 255))
            let bi = UInt32(round(min(max(comps[2], 0), 1) * 255))
            return (ri << 16) | (gi << 8) | bi
        }
        return 0xEF4444
    }

    // MARK: - Gestures & Drawing Helpers

    private var textAnnotations: [PhotoAnnotation] {
        annotations.filter {
            if case .text = $0 { return true }
            return false
        }
    }

    private var numberAnnotations: [PhotoAnnotation] {
        annotations.filter {
            if case .number = $0 { return true }
            return false
        }
    }

    private func selectTextAnnotation(id: UUID, colorHex: UInt32, fontRatio: CGFloat) {
        selectedTextId = id
        selectedNumberId = nil
        selectedColorHex = colorHex
        let slider = (fontRatio - Self.minFontRatio) / (Self.maxFontRatio - Self.minFontRatio)
        sizeSliderValue = min(max(slider, 0), 1)
    }

    private func selectNumberAnnotation(id: UUID, colorHex: UInt32, sizeRatio: CGFloat) {
        selectedNumberId = id
        selectedTextId = nil
        selectedColorHex = colorHex
        let slider = (sizeRatio - Self.minBadgeRatio) / (Self.maxBadgeRatio - Self.minBadgeRatio)
        sizeSliderValue = min(max(slider, 0), 1)
    }

    private func deleteAnnotation(id: UUID) {
        annotations.removeAll { $0.id == id }
        if selectedTextId == id { selectedTextId = nil }
        if selectedNumberId == id { selectedNumberId = nil }
    }

    private func drawingGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard size.width > 1, size.height > 1 else { return }
                guard !isPinchingCanvas, ProcessInfo.processInfo.systemUptime - pinchEndedAt > 0.18 else {
                    draftAnnotation = nil
                    return
                }
                let startNorm = normalize(value.startLocation, in: size)
                let currNorm = normalize(value.location, in: size)

                if selectedTool != .text && selectedTextId != nil {
                    selectedTextId = nil
                }
                if selectedTool != .number && selectedNumberId != nil {
                    selectedNumberId = nil
                }

                switch selectedTool {
                case .ellipse:
                    let rect = normalizedRect(from: startNorm, to: currNorm)
                    draftAnnotation = .ellipse(
                        id: UUID(),
                        rect: rect,
                        colorHex: selectedColorHex,
                        lineWidthRatio: currentLineWidthRatio
                    )
                case .rectangle:
                    let rect = normalizedRect(from: startNorm, to: currNorm)
                    draftAnnotation = .rectangle(
                        id: UUID(),
                        rect: rect,
                        colorHex: selectedColorHex,
                        lineWidthRatio: currentLineWidthRatio
                    )
                case .freehand:
                    if case .freehand(let id, var pts, let hex, let lw) = draftAnnotation {
                        if let last = pts.last {
                            let dx = currNorm.x - last.x
                            let dy = currNorm.y - last.y
                            if dx * dx + dy * dy >= 0.000018 {
                                pts.append(currNorm)
                            }
                        } else {
                            pts.append(currNorm)
                        }
                        draftAnnotation = .freehand(id: id, points: pts, colorHex: hex, lineWidthRatio: lw)
                    } else {
                        draftAnnotation = .freehand(
                            id: UUID(),
                            points: [startNorm, currNorm],
                            colorHex: selectedColorHex,
                            lineWidthRatio: currentLineWidthRatio
                        )
                    }
                case .number, .text:
                    break
                }
            }
            .onEnded { value in
                guard size.width > 1, size.height > 1 else { return }
                guard !isPinchingCanvas, ProcessInfo.processInfo.systemUptime - pinchEndedAt > 0.18 else {
                    draftAnnotation = nil
                    return
                }

                if selectedTool == .number {
                    let pt = normalize(value.location, in: size)
                    let clamped = CGPoint(
                        x: min(max(pt.x, 0.04), 0.96),
                        y: min(max(pt.y, 0.04), 0.96)
                    )
                    let newId = UUID()
                    annotations.append(
                        .number(
                            id: newId,
                            value: nextBadgeNumber,
                            center: clamped,
                            colorHex: selectedColorHex,
                            sizeRatio: currentBadgeSizeRatio
                        )
                    )
                    selectedNumberId = nil
                    redoStack.removeAll()
                    numberHaptic.impactOccurred()
                    numberHaptic.prepare()
                    return
                }

                if selectedTool == .text {
                    if selectedTextId != nil {
                        selectedTextId = nil
                        return
                    }
                    let pt = normalize(value.location, in: size)
                    let clamped = CGPoint(
                        x: min(max(pt.x, 0.12), 0.88),
                        y: min(max(pt.y, 0.12), 0.88)
                    )
                    openInlineTextEditor(
                        existingId: nil,
                        currentText: "",
                        center: clamped,
                        colorHex: selectedColorHex,
                        fontRatio: currentFontSizeRatio
                    )
                    return
                }

                guard let draft = draftAnnotation else { return }
                draftAnnotation = nil

                switch draft {
                case .ellipse(_, let rect, _, _), .rectangle(_, let rect, _, _):
                    guard rect.width > 0.01 || rect.height > 0.01 else { return }
                    annotations.append(draft)
                    redoStack.removeAll()
                case .freehand(let id, let pts, let hex, let lw):
                    guard pts.count >= 2 else { return }
                    let smoothed = StrokeSmoother.smooth(pts)
                    annotations.append(.freehand(id: id, points: smoothed, colorHex: hex, lineWidthRatio: lw))
                    redoStack.removeAll()
                case .number, .text:
                    break
                }
            }
    }

    private func drawVectorAnnotation(_ item: PhotoAnnotation, in ctx: inout GraphicsContext, size: CGSize, minSide: CGFloat) {
        switch item {
        case .ellipse(_, let normRect, let hex, let lwRatio):
            let r = CGRect(
                x: normRect.origin.x * size.width,
                y: normRect.origin.y * size.height,
                width: normRect.width * size.width,
                height: normRect.height * size.height
            )
            let lineWidth = max(1.5, minSide * lwRatio)
            ctx.stroke(Path(ellipseIn: r), with: .color(Color(hex: hex)), lineWidth: lineWidth)

        case .rectangle(_, let normRect, let hex, let lwRatio):
            let r = CGRect(
                x: normRect.origin.x * size.width,
                y: normRect.origin.y * size.height,
                width: normRect.width * size.width,
                height: normRect.height * size.height
            )
            let lineWidth = max(1.5, minSide * lwRatio)
            ctx.stroke(
                Path(r),
                with: .color(Color(hex: hex)),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .square, lineJoin: .miter)
            )

        case .freehand(_, let normPts, let hex, let lwRatio):
            guard normPts.count >= 2 else { return }
            let path = StrokeSmoother.swiftUIPath(from: normPts, in: size)
            let lineWidth = max(1.5, minSide * lwRatio)
            ctx.stroke(
                path,
                with: .color(Color(hex: hex)),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
            )

        case .number, .text:
            break
        }
    }

    // MARK: - Inline Text Editor State Transitions

    private func openInlineTextEditor(
        existingId: UUID?,
        currentText: String,
        center: CGPoint,
        colorHex: UInt32,
        fontRatio: CGFloat
    ) {
        editingTextId = existingId
        textDraft = currentText
        pendingTextCenter = center
        selectedColorHex = colorHex
        let slider = (fontRatio - Self.minFontRatio) / (Self.maxFontRatio - Self.minFontRatio)
        sizeSliderValue = min(max(slider, 0), 1)
        withAnimation(.easeOut(duration: 0.14)) {
            isInlineTextEditing = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            textFieldFocused = true
        }
    }

    private func cancelInlineText() {
        textFieldFocused = false
        withAnimation(.easeIn(duration: 0.12)) {
            isInlineTextEditing = false
        }
        editingTextId = nil
        textDraft = ""
    }

    private func commitInlineText() {
        let trimmed = textDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existingId = editingTextId {
            if trimmed.isEmpty {
                annotations.removeAll { $0.id == existingId }
                if selectedTextId == existingId { selectedTextId = nil }
            } else if let idx = annotations.firstIndex(where: { $0.id == existingId }) {
                annotations[idx] = .text(
                    id: existingId,
                    value: trimmed,
                    center: pendingTextCenter,
                    colorHex: selectedColorHex,
                    fontSizeRatio: currentFontSizeRatio
                )
                selectedTextId = existingId
            }
        } else if !trimmed.isEmpty {
            let newId = UUID()
            annotations.append(
                .text(
                    id: newId,
                    value: trimmed,
                    center: pendingTextCenter,
                    colorHex: selectedColorHex,
                    fontSizeRatio: currentFontSizeRatio
                )
            )
            selectedTextId = newId
            redoStack.removeAll()
        }
        cancelInlineText()
    }

    private func updateTextCenter(id: UUID, newCenter: CGPoint) {
        guard let idx = annotations.firstIndex(where: { $0.id == id }),
              case .text(_, let value, _, let hex, let fontRatio) = annotations[idx] else { return }
        annotations[idx] = .text(id: id, value: value, center: newCenter, colorHex: hex, fontSizeRatio: fontRatio)
    }

    private func updateNumberCenter(id: UUID, newCenter: CGPoint) {
        guard let idx = annotations.firstIndex(where: { $0.id == id }),
              case .number(_, let num, _, let hex, let sizeRatio) = annotations[idx] else { return }
        annotations[idx] = .number(id: id, value: num, center: newCenter, colorHex: hex, sizeRatio: sizeRatio)
    }

    private func undo() {
        guard let last = annotations.popLast() else { return }
        if selectedTextId == last.id { selectedTextId = nil }
        if selectedNumberId == last.id { selectedNumberId = nil }
        redoStack.append(last)
    }

    private func redo() {
        guard let restored = redoStack.popLast() else { return }
        annotations.append(restored)
    }

    private func commitSave() {
        guard let baseImage, !annotations.isEmpty else {
            onClose()
            return
        }

        isSaving = true
        let itemsToRender = annotations
        Task {
            let rendered = await Task.detached(priority: .userInitiated) {
                PhotoAnnotationRenderer.render(baseImage: baseImage, annotations: itemsToRender)
            }.value

            let ok = await galleryStore.overwriteAsset(photo, with: rendered)
            isSaving = false
            onSaved(ok)
        }
    }

    // MARK: - Geometry Utilities

    private func fittedRect(for imageSize: CGSize, inside container: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, container.width > 0, container.height > 0 else {
            return CGRect(origin: .zero, size: container)
        }
        let imgAspect = imageSize.width / imageSize.height
        let boxAspect = container.width / container.height
        let w: CGFloat
        let h: CGFloat
        if imgAspect > boxAspect {
            w = container.width
            h = w / imgAspect
        } else {
            h = container.height
            w = h * imgAspect
        }
        return CGRect(x: (container.width - w) / 2, y: (container.height - h) / 2, width: w, height: h)
    }

    private func normalize(_ pt: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(
            x: min(max(pt.x / size.width, 0), 1),
            y: min(max(pt.y / size.height, 0), 1)
        )
    }

    private func normalizedRect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(b.x - a.x),
            height: abs(b.y - a.y)
        )
    }
}

// MARK: - Ink-Pen Stroke Smoothing (Midpoint Quadratic Bézier + Laplacian Filter)

enum StrokeSmoother {
    /// Nắn nhẹ các điểm chạm bằng bộ lọc trung bình trượt 2 lượt (giữ nguyên điểm đầu/cuối)
    /// để triệt tiêu độ run tay nhưng vẫn giữ đúng hình dáng nét chữ.
    static func smooth(_ points: [CGPoint], passes: Int = 2) -> [CGPoint] {
        guard points.count >= 4 else { return points }
        var current = points
        for _ in 0..<passes {
            var next = current
            for i in 1..<(current.count - 1) {
                let prev = current[i - 1]
                let mid = current[i]
                let after = current[i + 1]
                next[i] = CGPoint(
                    x: prev.x * 0.25 + mid.x * 0.5 + after.x * 0.25,
                    y: prev.y * 0.25 + mid.y * 0.5 + after.y * 0.25
                )
            }
            current = next
        }
        return current
    }

    static func swiftUIPath(from normPoints: [CGPoint], in size: CGSize) -> Path {
        let pts = normPoints.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        var path = Path()
        guard let first = pts.first else { return path }
        path.move(to: first)
        if pts.count == 2 {
            path.addLine(to: pts[1])
            return path
        }
        let firstMid = midpoint(pts[0], pts[1])
        path.addLine(to: firstMid)
        for i in 1..<(pts.count - 1) {
            let mid = midpoint(pts[i], pts[i + 1])
            path.addQuadCurve(to: mid, control: pts[i])
        }
        if let last = pts.last {
            path.addLine(to: last)
        }
        return path
    }

    static func uiBezierPath(from normPoints: [CGPoint], in size: CGSize) -> UIBezierPath {
        let pts = normPoints.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        let path = UIBezierPath()
        guard let first = pts.first else { return path }
        path.move(to: first)
        if pts.count == 2 {
            path.addLine(to: pts[1])
            return path
        }
        let firstMid = midpoint(pts[0], pts[1])
        path.addLine(to: firstMid)
        for i in 1..<(pts.count - 1) {
            let mid = midpoint(pts[i], pts[i + 1])
            path.addQuadCurve(to: mid, controlPoint: pts[i])
        }
        if let last = pts.last {
            path.addLine(to: last)
        }
        return path
    }

    private static func midpoint(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        CGPoint(x: (a.x + b.x) * 0.5, y: (a.y + b.y) * 0.5)
    }
}

// MARK: - High-Resolution CoreGraphics Renderer

enum PhotoAnnotationRenderer {
    static func render(baseImage: UIImage, annotations: [PhotoAnnotation]) -> UIImage {
        let normalized = baseImage.normalizedUp()
        let outSize = normalized.size
        guard outSize.width > 0, outSize.height > 0 else { return normalized }

        let minSide = min(outSize.width, outSize.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: outSize, format: format)
        return renderer.image { ctx in
            let cgCtx = ctx.cgContext
            normalized.draw(in: CGRect(origin: .zero, size: outSize))

            for item in annotations {
                switch item {
                case .ellipse(_, let normRect, let hex, let lwRatio):
                    let r = CGRect(
                        x: normRect.origin.x * outSize.width,
                        y: normRect.origin.y * outSize.height,
                        width: normRect.width * outSize.width,
                        height: normRect.height * outSize.height
                    )
                    cgCtx.saveGState()
                    cgCtx.setStrokeColor(UIColor(hex: hex).cgColor)
                    cgCtx.setLineWidth(max(2, minSide * lwRatio))
                    cgCtx.strokeEllipse(in: r)
                    cgCtx.restoreGState()

                case .rectangle(_, let normRect, let hex, let lwRatio):
                    let r = CGRect(
                        x: normRect.origin.x * outSize.width,
                        y: normRect.origin.y * outSize.height,
                        width: normRect.width * outSize.width,
                        height: normRect.height * outSize.height
                    )
                    cgCtx.saveGState()
                    cgCtx.setStrokeColor(UIColor(hex: hex).cgColor)
                    cgCtx.setLineWidth(max(2, minSide * lwRatio))
                    cgCtx.setLineJoin(.miter)
                    cgCtx.stroke(r)
                    cgCtx.restoreGState()

                case .freehand(_, let normPts, let hex, let lwRatio):
                    guard normPts.count >= 2 else { continue }
                    let bezier = StrokeSmoother.uiBezierPath(from: normPts, in: outSize)
                    bezier.lineWidth = max(2, minSide * lwRatio)
                    bezier.lineCapStyle = .round
                    bezier.lineJoinStyle = .round
                    UIColor(hex: hex).setStroke()
                    bezier.stroke()

                case .number(_, let num, let center, let hex, let sizeRatio):
                    let diameter = max(24, minSide * sizeRatio)
                    let centerPt = CGPoint(x: center.x * outSize.width, y: center.y * outSize.height)
                    let circleRect = CGRect(
                        x: centerPt.x - diameter / 2,
                        y: centerPt.y - diameter / 2,
                        width: diameter,
                        height: diameter
                    )

                    cgCtx.saveGState()
                    cgCtx.setShadow(
                        offset: CGSize(width: 0, height: max(1, diameter * 0.05)),
                        blur: max(3, diameter * 0.14),
                        color: UIColor.black.withAlphaComponent(0.55).cgColor
                    )
                    cgCtx.setFillColor(UIColor(hex: hex).cgColor)
                    cgCtx.fillEllipse(in: circleRect)
                    cgCtx.restoreGState()

                    let isLight = isLightColorHex(hex)
                    let fontSize = diameter * (num >= 100 ? 0.40 : (num >= 10 ? 0.48 : 0.56))
                    let baseFont = UIFont.systemFont(ofSize: fontSize, weight: .bold)
                    let roundedFont: UIFont
                    if let roundedDesc = baseFont.fontDescriptor.withDesign(.rounded) {
                        roundedFont = UIFont(descriptor: roundedDesc, size: fontSize)
                    } else {
                        roundedFont = baseFont
                    }

                    let digitColor = isLight ? UIColor(hex: 0x111111) : UIColor.white
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: roundedFont,
                        .foregroundColor: digitColor
                    ]
                    let nsNum = "\(num)" as NSString
                    let textSize = nsNum.size(withAttributes: attrs)
                    let drawPoint = CGPoint(
                        x: centerPt.x - textSize.width / 2,
                        y: centerPt.y - textSize.height / 2
                    )
                    nsNum.draw(at: drawPoint, withAttributes: attrs)

                case .text(_, let value, let center, let hex, let fontRatio):
                    let fontSize = max(16, minSide * fontRatio)
                    let font = UIFont.systemFont(ofSize: fontSize, weight: .bold)
                    let paragraph = NSMutableParagraphStyle()
                    paragraph.alignment = .center

                    let shadow = NSShadow()
                    shadow.shadowColor = UIColor.black.withAlphaComponent(0.85)
                    shadow.shadowBlurRadius = max(3, fontSize * 0.16)
                    shadow.shadowOffset = CGSize(width: 0, height: max(1, fontSize * 0.04))

                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: font,
                        .foregroundColor: UIColor(hex: hex),
                        .paragraphStyle: paragraph,
                        .shadow: shadow
                    ]

                    let nsStr = value as NSString
                    let maxTextWidth = outSize.width * 0.88
                    let bounding = nsStr.boundingRect(
                        with: CGSize(width: maxTextWidth, height: outSize.height),
                        options: [.usesLineFragmentOrigin, .usesFontLeading],
                        attributes: attrs,
                        context: nil
                    )
                    let drawRect = CGRect(
                        x: center.x * outSize.width - bounding.width / 2,
                        y: center.y * outSize.height - bounding.height / 2,
                        width: ceil(bounding.width),
                        height: ceil(bounding.height)
                    )
                    nsStr.draw(in: drawRect, withAttributes: attrs)
                }
            }
        }
    }
}
