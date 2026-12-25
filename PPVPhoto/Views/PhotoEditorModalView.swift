import SwiftUI
import UIKit

enum EditorTool: String, CaseIterable, Identifiable {
    case freehand
    case ellipse
    case rectangle
    case text

    var id: String { rawValue }

    var label: String {
        switch self {
        case .freehand: return "Vẽ tay"
        case .ellipse: return "Khoanh tròn"
        case .rectangle: return "Chữ nhật"
        case .text: return "Chữ"
        }
    }

    var systemImage: String {
        switch self {
        case .freehand: return "scribble.variable"
        case .ellipse: return "circle"
        case .rectangle: return "rectangle"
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
    case text(id: UUID, value: String, center: CGPoint, colorHex: UInt32, fontSizeRatio: CGFloat)

    var id: UUID {
        switch self {
        case .freehand(let id, _, _, _): return id
        case .ellipse(let id, _, _, _): return id
        case .rectangle(let id, _, _, _): return id
        case .text(let id, _, _, _, _): return id
        }
    }
}

/// Màn hình chỉnh sửa ảnh: mặc định Vẽ tay tự nắn nét mềm như bút mực, hỗ trợ Khoanh tròn,
/// Chữ nhật, Chữ (kéo vị trí + chụm/tách 2 ngón hoặc thanh kéo để chỉnh cỡ), lưu đè ảnh gốc khi bấm Xong.
struct PhotoEditorModalView: View {
    let photo: AlbumPhoto
    @ObservedObject var galleryStore: GalleryStore
    let onClose: () -> Void
    let onSaved: (Bool) -> Void

    private static let minLineRatio: CGFloat = 0.003
    private static let maxLineRatio: CGFloat = 0.018
    private static let minFontRatio: CGFloat = 0.024
    private static let maxFontRatio: CGFloat = 0.120

    @State private var baseImage: UIImage? = nil
    @State private var isLoadingImage: Bool = true
    @State private var isSaving: Bool = false

    @State private var selectedTool: EditorTool = .freehand
    @State private var selectedColorHex: UInt32 = 0xEF4444
    /// Giá trị thanh kéo kích cỡ liên tục (0.0 ... 1.0)
    @State private var sizeSliderValue: CGFloat = 0.35

    @State private var annotations: [PhotoAnnotation] = []
    @State private var redoStack: [PhotoAnnotation] = []
    @State private var draftAnnotation: PhotoAnnotation? = nil

    // Selected & interactive text annotation
    @State private var selectedTextId: UUID? = nil
    @State private var draggingTextId: UUID? = nil
    @State private var dragTextOrigin: CGPoint = .zero
    @State private var pinchStartFontRatio: CGFloat? = nil

    // Text editor popup
    @State private var textComposerOpen: Bool = false
    @State private var editingTextId: UUID? = nil
    @State private var textDraft: String = ""
    @State private var pendingTextCenter: CGPoint = CGPoint(x: 0.5, y: 0.5)
    @FocusState private var textFieldFocused: Bool

    private var currentLineWidthRatio: CGFloat {
        Self.minLineRatio + sizeSliderValue * (Self.maxLineRatio - Self.minLineRatio)
    }

    private var currentFontSizeRatio: CGFloat {
        Self.minFontRatio + sizeSliderValue * (Self.maxFontRatio - Self.minFontRatio)
    }

    var body: some View {
        ZStack {
            Color(hex: 0x0B0B0D)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                Divider().background(Color.white.opacity(0.08))
                canvasArea
                Divider().background(Color.white.opacity(0.08))
                bottomToolbar
            }

            if textComposerOpen {
                textComposerOverlay
                    .transition(.opacity)
                    .zIndex(30)
            }
        }
        .task(id: photo.id) {
            isLoadingImage = true
            baseImage = await galleryStore.loadFullImage(for: photo.asset)
            isLoadingImage = false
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
        .background(Color(hex: 0x121215))
    }

    // MARK: - Canvas Area

    private var canvasArea: some View {
        GeometryReader { geo in
            ZStack {
                Color(hex: 0x0B0B0D)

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

                        Color.clear
                            .contentShape(Rectangle())
                            .frame(width: frame.width, height: frame.height)
                            .gesture(drawingGesture(in: frame.size))

                        ForEach(textAnnotations) { item in
                            if case .text(let id, let value, let center, let hex, let fontRatio) = item {
                                let isSelected = (selectedTextId == id)
                                let fontSize = max(12, minSide * fontRatio)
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
                                                isSelected ? Color(hex: 0x38BDF8) : (selectedTool == .text ? Color.white.opacity(0.35) : Color.clear),
                                                style: StrokeStyle(lineWidth: isSelected ? 1.5 : 1, dash: isSelected ? [] : [4, 3])
                                            )
                                    )
                                    .position(
                                        x: center.x * frame.width,
                                        y: center.y * frame.height
                                    )
                                    .onTapGesture {
                                        if isSelected {
                                            openTextEditor(existingId: id, currentText: value, center: center, colorHex: hex)
                                        } else {
                                            selectTextAnnotation(id: id, colorHex: hex, fontRatio: fontRatio)
                                        }
                                    }
                                    .gesture(
                                        DragGesture(minimumDistance: 3)
                                            .onChanged { valueDrag in
                                                if draggingTextId != id {
                                                    draggingTextId = id
                                                    dragTextOrigin = center
                                                    selectTextAnnotation(id: id, colorHex: hex, fontRatio: fontRatio)
                                                }
                                                let dx = valueDrag.translation.width / max(1, frame.width)
                                                let dy = valueDrag.translation.height / max(1, frame.height)
                                                let newCenter = CGPoint(
                                                    x: min(max(dragTextOrigin.x + dx, 0.05), 0.95),
                                                    y: min(max(dragTextOrigin.y + dy, 0.05), 0.95)
                                                )
                                                updateTextCenter(id: id, newCenter: newCenter)
                                            }
                                            .onEnded { _ in
                                                draggingTextId = nil
                                            }
                                    )
                            }
                        }
                    }
                    .frame(width: frame.width, height: frame.height)
                    .clipped()
                    .simultaneousGesture(textPinchGesture)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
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

    /// Chụm/tách 2 ngón trên vùng ảnh để phóng to / thu nhỏ chữ đang chọn.
    private var textPinchGesture: some Gesture {
        MagnificationGesture()
            .onChanged { scale in
                guard let id = selectedTextId ?? textAnnotations.last?.id,
                      let idx = annotations.firstIndex(where: { $0.id == id }),
                      case .text(_, let value, let center, let hex, let currentRatio) = annotations[idx] else {
                    return
                }
                if selectedTextId == nil {
                    selectedTextId = id
                }
                if pinchStartFontRatio == nil {
                    pinchStartFontRatio = currentRatio
                }
                let base = pinchStartFontRatio ?? currentRatio
                let clamped = min(max(base * scale, Self.minFontRatio), Self.maxFontRatio)
                annotations[idx] = .text(id: id, value: value, center: center, colorHex: hex, fontSizeRatio: clamped)
                sizeSliderValue = (clamped - Self.minFontRatio) / (Self.maxFontRatio - Self.minFontRatio)
            }
            .onEnded { _ in
                pinchStartFontRatio = nil
            }
    }

    // MARK: - Bottom Toolbar

    private var bottomToolbar: some View {
        VStack(spacing: 10) {
            // Row 1: Continuous size slider (nét bút hoặc cỡ chữ)
            HStack(spacing: 12) {
                if selectedTool == .text || selectedTextId != nil {
                    Text("Aa")
                        .font(.system(size: 11 + sizeSliderValue * 8, weight: .bold))
                        .foregroundColor(Color(hex: selectedColorHex == 0x18181B ? 0xFFFFFF : selectedColorHex))
                        .frame(width: 26, height: 22)
                } else {
                    Circle()
                        .fill(Color(hex: selectedColorHex == 0x18181B ? 0xFFFFFF : selectedColorHex))
                        .frame(width: 4 + sizeSliderValue * 14, height: 4 + sizeSliderValue * 14)
                        .frame(width: 26, height: 22)
                }

                Slider(value: $sizeSliderValue, in: 0...1)
                    .tint(.white)
                    .onChange(of: sizeSliderValue) { newVal in
                        guard let selId = selectedTextId,
                              let idx = annotations.firstIndex(where: { $0.id == selId }),
                              case .text(_, let value, let center, let hex, _) = annotations[idx] else {
                            return
                        }
                        let newRatio = Self.minFontRatio + newVal * (Self.maxFontRatio - Self.minFontRatio)
                        annotations[idx] = .text(id: selId, value: value, center: center, colorHex: hex, fontSizeRatio: newRatio)
                    }

                if selectedTextId != nil {
                    Button {
                        if let selId = selectedTextId,
                           let item = annotations.first(where: { $0.id == selId }),
                           case .text(_, let val, let center, let hex, _) = item {
                            openTextEditor(existingId: selId, currentText: val, center: center, colorHex: hex)
                        }
                    } label: {
                        Text("Sửa chữ")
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

            // Row 2: Color swatches
            HStack(spacing: 14) {
                ForEach(editorColorPalette) { option in
                    let active = selectedColorHex == option.hex
                    Button {
                        selectedColorHex = option.hex
                        if let selId = selectedTextId,
                           let idx = annotations.firstIndex(where: { $0.id == selId }),
                           case .text(_, let val, let center, _, let ratio) = annotations[idx] {
                            annotations[idx] = .text(id: selId, value: val, center: center, colorHex: option.hex, fontSizeRatio: ratio)
                        }
                    } label: {
                        Circle()
                            .fill(option.color)
                            .frame(width: 26, height: 26)
                            .overlay(
                                Circle()
                                    .stroke(
                                        option.hex == 0x18181B ? Color.white.opacity(0.45) : Color.clear,
                                        lineWidth: 1
                                    )
                            )
                            .overlay(
                                Circle()
                                    .stroke(Color.white, lineWidth: active ? 2.5 : 0)
                                    .padding(-3)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            // Row 3: Tool selector
            HStack(spacing: 8) {
                ForEach(EditorTool.allCases) { tool in
                    let active = selectedTool == tool
                    Button {
                        if tool == .text && selectedTool == .text {
                            openTextEditor(existingId: nil, currentText: "", center: CGPoint(x: 0.5, y: 0.5), colorHex: selectedColorHex)
                        } else {
                            selectedTool = tool
                            if tool != .text {
                                selectedTextId = nil
                            }
                        }
                    } label: {
                        VStack(spacing: 5) {
                            Image(systemName: tool.systemImage)
                                .font(.system(size: 17, weight: active ? .bold : .medium))
                            Text(tool.label)
                                .font(.system(size: 11, weight: active ? .bold : .medium))
                                .lineLimit(1)
                        }
                        .foregroundColor(active ? .white : .white.opacity(0.62))
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(active ? Color.white.opacity(0.14) : Color.white.opacity(0.04))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(active ? Color.white.opacity(0.26) : Color.clear, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
        }
        .padding(.top, 10)
        .padding(.bottom, 14)
        .background(Color(hex: 0x121215))
    }

    // MARK: - Text Composer Overlay

    private var textComposerOverlay: some View {
        ZStack {
            Color.black.opacity(0.65)
                .ignoresSafeArea()
                .onTapGesture { dismissTextComposer() }

            VStack(spacing: 14) {
                HStack {
                    Text(editingTextId == nil ? "Thêm chữ lên ảnh" : "Chỉnh sửa chữ")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)
                    Spacer()
                    if let existingId = editingTextId {
                        Button {
                            annotations.removeAll { $0.id == existingId }
                            if selectedTextId == existingId { selectedTextId = nil }
                            dismissTextComposer()
                        } label: {
                            Label("Xoá", systemImage: "trash")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(Color(hex: 0xFCA5A5))
                        }
                        .buttonStyle(.plain)
                    }
                }

                TextField("Nhập nội dung...", text: $textDraft, axis: .vertical)
                    .lineLimit(1...4)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(Color(hex: selectedColorHex))
                    .padding(12)
                    .background(selectedColorHex == 0x18181B ? Color.white.opacity(0.92) : Color.white.opacity(0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.white.opacity(0.18), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .focused($textFieldFocused)

                HStack(spacing: 10) {
                    Button {
                        dismissTextComposer()
                    } label: {
                        Text("Huỷ")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white.opacity(0.85))
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .background(Color.white.opacity(0.1))
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        confirmTextComposer()
                    } label: {
                        Text("Áp dụng")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.black)
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(hex: 0x18181B))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
            )
            .padding(.horizontal, 20)
        }
    }

    // MARK: - Gestures & Drawing Helpers

    private var textAnnotations: [PhotoAnnotation] {
        annotations.filter {
            if case .text = $0 { return true }
            return false
        }
    }

    private func selectTextAnnotation(id: UUID, colorHex: UInt32, fontRatio: CGFloat) {
        selectedTextId = id
        selectedColorHex = colorHex
        let slider = (fontRatio - Self.minFontRatio) / (Self.maxFontRatio - Self.minFontRatio)
        sizeSliderValue = min(max(slider, 0), 1)
    }

    private func drawingGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard size.width > 1, size.height > 1 else { return }
                let startNorm = normalize(value.startLocation, in: size)
                let currNorm = normalize(value.location, in: size)

                if selectedTool != .text && selectedTextId != nil {
                    selectedTextId = nil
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
                case .text:
                    break
                }
            }
            .onEnded { value in
                guard size.width > 1, size.height > 1 else { return }
                if selectedTool == .text {
                    let pt = normalize(value.location, in: size)
                    let clamped = CGPoint(
                        x: min(max(pt.x, 0.12), 0.88),
                        y: min(max(pt.y, 0.12), 0.88)
                    )
                    openTextEditor(existingId: nil, currentText: "", center: clamped, colorHex: selectedColorHex)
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
                case .text:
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
            let corner = min(min(r.width, r.height) * 0.08, minSide * 0.018)
            ctx.stroke(
                Path(roundedRect: r, cornerRadius: corner),
                with: .color(Color(hex: hex)),
                lineWidth: lineWidth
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

        case .text:
            break
        }
    }

    private func openTextEditor(existingId: UUID?, currentText: String, center: CGPoint, colorHex: UInt32) {
        editingTextId = existingId
        textDraft = currentText
        pendingTextCenter = center
        selectedColorHex = colorHex
        withAnimation(.easeOut(duration: 0.15)) {
            textComposerOpen = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            textFieldFocused = true
        }
    }

    private func dismissTextComposer() {
        textFieldFocused = false
        withAnimation(.easeIn(duration: 0.14)) {
            textComposerOpen = false
        }
        editingTextId = nil
        textDraft = ""
    }

    private func confirmTextComposer() {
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
        dismissTextComposer()
    }

    private func updateTextCenter(id: UUID, newCenter: CGPoint) {
        guard let idx = annotations.firstIndex(where: { $0.id == id }),
              case .text(_, let value, _, let hex, let fontRatio) = annotations[idx] else { return }
        annotations[idx] = .text(id: id, value: value, center: newCenter, colorHex: hex, fontSizeRatio: fontRatio)
    }

    private func undo() {
        guard let last = annotations.popLast() else { return }
        if selectedTextId == last.id { selectedTextId = nil }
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
                    let corner = min(min(r.width, r.height) * 0.08, minSide * 0.018)
                    let bezier = UIBezierPath(roundedRect: r, cornerRadius: corner)
                    bezier.lineWidth = max(2, minSide * lwRatio)
                    UIColor(hex: hex).setStroke()
                    bezier.stroke()

                case .freehand(_, let normPts, let hex, let lwRatio):
                    guard normPts.count >= 2 else { continue }
                    let bezier = StrokeSmoother.uiBezierPath(from: normPts, in: outSize)
                    bezier.lineWidth = max(2, minSide * lwRatio)
                    bezier.lineCapStyle = .round
                    bezier.lineJoinStyle = .round
                    UIColor(hex: hex).setStroke()
                    bezier.stroke()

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
