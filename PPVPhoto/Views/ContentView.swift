import PhotosUI
import SwiftUI

private enum ActiveCameraSlider {
    case none
    case exposure
    case kelvin
}

struct ContentView: View {
    @StateObject private var viewModel = AppViewModel()
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var activeSlider: ActiveCameraSlider = .none
    @State private var isPressingShutter: Bool = false
    @State private var didHoldSwitchMode: Bool = false
    @State private var holdSwitchTask: Task<Void, Never>? = nil
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            backgroundGradient
                .ignoresSafeArea()

            VolumeButtonShutterView(isEnabled: isVolumeShutterEnabled) {
                viewModel.handleShutterTap()
            }
            .frame(width: 1, height: 1)

            VStack(spacing: 0) {
                cameraArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                controlPanel
                    .frame(maxWidth: .infinity)
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)

            // Big Edit floating overlay (avoid keyboard covering panel)
            if let activeField = viewModel.activeField {
                BigEditOverlayView(
                    activeField: activeField,
                    fields: $viewModel.fields,
                    onCancel: { viewModel.cancelBigEdit() },
                    onConfirm: { viewModel.confirmBigEdit() }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
                .zIndex(20)
            }

            // Toast
            if viewModel.toastVisible {
                VStack {
                    Spacer()
                    Text(viewModel.toastMessage)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(
                            Capsule()
                                .fill(Color.black.opacity(0.92))
                        )
                        .overlay(
                            Capsule()
                                .stroke(Color.white.opacity(0.18), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.4), radius: 14, x: 0, y: 6)
                        .padding(.bottom, 180)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
                .zIndex(40)
            }

            // Modals
            if let preview = viewModel.pendingPreview {
                PreviewModalView(
                    preview: preview,
                    onShootAgain: { viewModel.pendingPreview = nil },
                    onSave: { viewModel.savePendingPreview() },
                    onShare: { viewModel.sharePendingPreview() }
                )
                .zIndex(50)
            }

            if viewModel.galleryOpen {
                GalleryModalView(
                    viewModel: viewModel,
                    galleryStore: viewModel.galleryStore
                )
                .zIndex(55)
            }

            if !viewModel.uploadBatch.isEmpty {
                UploadReviewModalView(viewModel: viewModel)
                    .zIndex(60)
            }

            if viewModel.presetModalOpen {
                PresetModalView(
                    presets: viewModel.presets,
                    currentFields: viewModel.fields,
                    onClose: { viewModel.presetModalOpen = false },
                    onSave: { name in viewModel.savePreset(name: name) },
                    onLoad: { preset in viewModel.loadPreset(preset) },
                    onDelete: { id in viewModel.deletePreset(id: id) }
                )
                .zIndex(65)
            }
        }
        .onAppear {
            viewModel.cameraService.start()
        }
        .onChange(of: pickerItems) { newItems in
            guard !newItems.isEmpty else { return }
            let picked = newItems
            pickerItems = []
            viewModel.handlePickedPhotos(picked)
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                viewModel.syncClockIfNeeded()
                viewModel.galleryStore.refreshAlbum()
                viewModel.startOrientationMonitoring()
                viewModel.cameraService.start()
            } else if phase == .background {
                viewModel.stopOrientationMonitoring()
                viewModel.cameraService.stop()
            }
        }
        .sheet(isPresented: $viewModel.isShareSheetPresented) {
            ShareSheet(activityItems: viewModel.shareURLs)
        }
        .preferredColorScheme(.dark)
    }

    private var isVolumeShutterEnabled: Bool {
        scenePhase == .active &&
        viewModel.activeField == nil &&
        viewModel.pendingPreview == nil &&
        !viewModel.galleryOpen &&
        viewModel.uploadBatch.isEmpty &&
        !viewModel.presetModalOpen &&
        !viewModel.isShareSheetPresented &&
        !viewModel.isProcessingUpload
    }

    // MARK: - Software Kelvin Preview Tint

    @ViewBuilder
    private func softwareKelvinOverlay(kelvin: Float) -> some View {
        let delta = Double(kelvin - 5500) / 3000.0
        if abs(delta) > 0.03 {
            let tintColor = delta > 0 ? Color(hex: 0xFF9E2C) : Color(hex: 0x4DA3FF)
            tintColor
                .opacity(min(abs(delta) * 0.24, 0.24))
                .blendMode(.color)
        }
    }

    // MARK: - Background

    private var backgroundGradient: some View {
        Color.black
    }

    // MARK: - Camera Area (cố định tỉ lệ 2:3 hướng dọc)

    private var cameraArea: some View {
        let aspect: CGFloat = 2.0 / 3.0

        return GeometryReader { areaGeo in
            let maxW = max(1, areaGeo.size.width - 20)
            let maxH = max(1, areaGeo.size.height - 10)
            let fitW = min(maxW, maxH * aspect)
            let fitH = fitW / aspect

            ZStack {
                ZStack {
                    CameraPreviewView(
                        session: viewModel.cameraService.session,
                        orientation: .portrait,
                        currentZoom: viewModel.cameraService.displayZoom,
                        onTapFocus: { pt in viewModel.cameraService.focus(at: pt) },
                        onZoomChanged: { zoom in viewModel.cameraService.setDisplayZoom(zoom) }
                    )

                    if viewModel.cameraService.usesSoftwareKelvin,
                       let kelvin = viewModel.cameraService.colorTemperatureKelvin {
                        softwareKelvinOverlay(kelvin: kelvin)
                            .allowsHitTesting(false)
                    }

                    LiveWatermarkOverlayView(
                        fields: viewModel.fields,
                        timeString: viewModel.timeString,
                        photoOrientation: viewModel.photoOrientation
                    )
                    .equatable()

                    // Camera status (loading / denied)
                    if let statusMsg = viewModel.cameraService.status.message {
                        VStack(spacing: 12) {
                            if viewModel.cameraService.status == .loading {
                                ProgressView()
                                    .tint(.white)
                            }
                            Text(statusMsg)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(.white.opacity(0.88))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 24)

                            if viewModel.cameraService.status == .permissionDenied {
                                Button("Mở Cài đặt") {
                                    if let url = URL(string: UIApplication.openSettingsURLString) {
                                        UIApplication.shared.open(url)
                                    }
                                }
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(Color.white.opacity(0.18))
                                .clipShape(Capsule())
                            }
                        }
                    }

                    // Top-left compact controls: [Flash] [EV] [K]
                    VStack {
                        HStack(spacing: 10) {
                            // Flash button (chỉ hiển thị biểu tượng, không viền/nền)
                            Button {
                                viewModel.toggleFlash()
                            } label: {
                                let flashOn = viewModel.cameraService.isFlashEnabled
                                Image(systemName: flashOn ? "bolt.fill" : "bolt.slash.fill")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(flashOn ? Color(hex: 0xFACC15) : .white)
                                    .shadow(color: .black.opacity(0.8), radius: 3, x: 0, y: 1)
                                    .frame(width: 34, height: 34)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Đèn flash")

                            // EV toggle button (chỉ hiển thị chữ, không viền/nền)
                            Button {
                                withAnimation(.easeOut(duration: 0.16)) {
                                    activeSlider = (activeSlider == .exposure) ? .none : .exposure
                                }
                            } label: {
                                let bias = viewModel.cameraService.exposureBias
                                let isAdjusted = abs(bias) >= 0.05
                                let isOpen = activeSlider == .exposure
                                let evText = isAdjusted ? String(format: "EV %+.1f", bias) : "EV"
                                Text(evText)
                                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                                    .foregroundColor(isOpen || isAdjusted ? Color(hex: 0xFACC15) : .white)
                                    .shadow(color: .black.opacity(0.8), radius: 3, x: 0, y: 1)
                                    .padding(.horizontal, 6)
                                    .frame(minHeight: 34)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Chỉnh độ sáng EV")

                            // Kelvin (K) white balance toggle button (chỉ hiển thị chữ, không viền/nền)
                            Button {
                                withAnimation(.easeOut(duration: 0.16)) {
                                    activeSlider = (activeSlider == .kelvin) ? .none : .kelvin
                                }
                            } label: {
                                let kelvin = viewModel.cameraService.colorTemperatureKelvin
                                let isCustom = kelvin != nil
                                let isOpen = activeSlider == .kelvin
                                let kText = kelvin.map { "\(Int(round($0 / 100) * 100))K" } ?? "K"
                                Text(kText)
                                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                                    .foregroundColor(isOpen || isCustom ? Color(hex: 0xFBBF24) : .white)
                                    .shadow(color: .black.opacity(0.8), radius: 3, x: 0, y: 1)
                                    .padding(.horizontal, 6)
                                    .frame(minWidth: 28, minHeight: 34)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Chỉnh nhiệt độ màu Kelvin")

                            Spacer()
                        }
                        .padding(.top, 8)
                        .padding(.leading, 8)
                        .overlay(alignment: .top) {
                            if viewModel.cameraService.isRecording {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(Color(hex: 0xEF4444))
                                        .frame(width: 8, height: 8)
                                    Text(viewModel.formattedRecordingTime)
                                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                                        .foregroundColor(.white)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.black.opacity(0.65))
                                .clipShape(Capsule())
                                .padding(.top, 10)
                                .transition(.opacity)
                            }
                        }
                        Spacer()

                        // Curved Zoom Dial at bottom-center (above watermark lines)
                        CurvedZoomDialView(
                            currentZoom: viewModel.cameraService.displayZoom,
                            minZoom: viewModel.cameraService.minDisplayZoom,
                            maxZoom: viewModel.cameraService.maxDisplayZoom,
                            onZoomChanged: { zoom in
                                viewModel.cameraService.setDisplayZoom(zoom)
                            }
                        )
                        .padding(.bottom, 52)
                    }
                }
                .frame(width: fitW, height: fitH)
                .background(Color.black)
                .clipped()
                .overlay(alignment: .trailing) {
                    if activeSlider == .exposure {
                        ExposureSliderView(
                            initialBias: viewModel.cameraService.exposureBias,
                            onBiasChanged: { bias, persist in
                                viewModel.cameraService.setExposureBias(bias, persist: persist)
                            }
                        )
                        .frame(width: 44, height: 178)
                        .padding(.trailing, 8)
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    } else if activeSlider == .kelvin {
                        KelvinSliderView(
                            currentKelvin: viewModel.cameraService.colorTemperatureKelvin,
                            onKelvinChanged: { kelvin, persist in
                                viewModel.cameraService.setColorTemperature(kelvin, persist: persist)
                            }
                        )
                        .padding(.trailing, 8)
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    }
                }
                .overlay(
                    Rectangle()
                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                        .allowsHitTesting(false)
                )
                .shadow(color: .black.opacity(0.55), radius: 22, x: 0, y: 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Control Panel (luôn cố định hướng dọc)

    private var controlPanel: some View {
        VStack(spacing: 12) {
            presetBar
            fieldGrid
            captureRow
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .background(
            Rectangle()
                .fill(Color.black)
                .overlay(
                    Rectangle()
                        .frame(height: 1)
                        .foregroundColor(Color.white.opacity(0.12)),
                    alignment: .top
                )
                .ignoresSafeArea(edges: .bottom)
        )
    }

    private var presetBar: some View {
        HStack(spacing: 8) {
            Button {
                viewModel.presetModalOpen = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                    if viewModel.presets.isEmpty {
                        Text("Lưu")
                            .font(.system(size: 12, weight: .bold))
                    }
                }
                .foregroundColor(.white)
                .padding(.horizontal, viewModel.presets.isEmpty ? 11 : 9)
                .frame(height: 30)
                .background(Color.white.opacity(0.1))
                .overlay(
                    Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1)
                )
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(viewModel.presets) { preset in
                        Button {
                            viewModel.loadPreset(preset)
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(preset.fields.mode == .item ? Color(hex: 0xEF4444) : Color(hex: 0x3B82F6))
                                    .frame(width: 7, height: 7)
                                Text(preset.name)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(.white.opacity(0.92))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background(Color.white.opacity(0.08))
                            .overlay(
                                Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1)
                            )
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var fieldGrid: some View {
        let modeFields = viewModel.fields.mode.fields
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 2)

        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(modeFields) { key in
                let val = viewModel.fields.displayValue(for: key)
                let hasVal = !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

                ZStack(alignment: .trailing) {
                    Button {
                        viewModel.openBigEdit(for: key)
                    } label: {
                        HStack {
                            Text(hasVal ? val : key.placeholder)
                                .font(.system(size: 14, weight: hasVal ? .bold : .semibold))
                                .foregroundColor(hasVal ? .white : .white.opacity(0.86))
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: hasVal ? 28 : 0)
                        }
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(
                            LinearGradient(
                                colors: key.buttonGradientColors.map { $0.opacity(0.88) },
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .stroke(Color.white.opacity(0.24), lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    if hasVal {
                        Button {
                            viewModel.clearField(key)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundColor(.white)
                                .frame(width: 28, height: 28)
                                .background(Color.black.opacity(0.32))
                                .clipShape(Circle())
                                .contentShape(Circle())
                        }
                        .padding(.trailing, 7)
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var captureRow: some View {
        HStack(alignment: .center, spacing: 10) {
            // Left: Upload (+) + Latest Photo Thumbnail (clean icons, no text captions)
            HStack(spacing: 14) {
                PhotosPicker(
                    selection: $pickerItems,
                    maxSelectionCount: GalleryStore.maxItems,
                    matching: .images
                ) {
                    Image(systemName: "plus")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 46, height: 46)
                        .background(Color.black)
                        .overlay(
                            Circle().stroke(Color.white.opacity(0.2), lineWidth: 1)
                        )
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Tải ảnh lên")

                Button {
                    viewModel.openGallery()
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Group {
                            if let latestThumb = viewModel.galleryStore.latestThumbnail {
                                Image(uiImage: latestThumb)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 46, height: 46)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .stroke(Color.white.opacity(0.35), lineWidth: 1.2)
                                    )
                            } else {
                                Image(systemName: "photo")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundColor(.white.opacity(0.85))
                                    .frame(width: 46, height: 46)
                                    .background(Color.black)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .stroke(Color.white.opacity(0.2), lineWidth: 1)
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }

                        if viewModel.galleryStore.appAlbumCount > 0 {
                            Text(viewModel.galleryStore.appAlbumCount > 99 ? "99+" : "\(viewModel.galleryStore.appAlbumCount)")
                                .font(.system(size: 10, weight: .heavy))
                                .foregroundColor(.white)
                                .padding(.horizontal, 5)
                                .frame(minWidth: 18, minHeight: 18)
                                .background(Color(hex: 0xEF4444))
                                .clipShape(Capsule())
                                .offset(x: 5, y: -5)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Ảnh đã chụp")
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Center: Shutter button (chạm: chụp / quay · giữ 0.45s: chuyển chế độ Chụp <-> Quay video)
            shutterButton

            // Right: Quick Lens Switch (1x <-> 0.5x) + Mode Icon Toggle
            HStack(spacing: 14) {
                Spacer(minLength: 0)

                Button {
                    viewModel.switchCamera()
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath.camera")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 46, height: 46)
                        .background(Color.black)
                        .overlay(
                            Circle().stroke(Color.white.opacity(0.2), lineWidth: 1)
                        )
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Đổi ống kính 1x và 0.5x")

                Button {
                    viewModel.toggleMode()
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 46, height: 46)
                        .background(
                            viewModel.fields.mode == .item
                                ? Color(hex: 0xEF4444, opacity: 0.36)
                                : Color(hex: 0x3B82F6, opacity: 0.38)
                        )
                        .overlay(
                            Circle().stroke(
                                viewModel.fields.mode == .item
                                    ? Color(hex: 0xEF4444, opacity: 0.78)
                                    : Color(hex: 0x3B82F6, opacity: 0.78),
                                lineWidth: 1.2
                            )
                        )
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Đổi chế độ \(viewModel.fields.mode.label)")
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.top, 2)
    }

    private var shutterButton: some View {
        let isVideo = viewModel.captureMode == .video
        let isRecording = viewModel.cameraService.isRecording

        return ZStack {
            Circle()
                .fill(Color.white.opacity(0.12))
                .frame(width: 72, height: 72)
            Circle()
                .stroke(Color.white.opacity(0.88), lineWidth: 3.5)
                .frame(width: 72, height: 72)
            RoundedRectangle(cornerRadius: isRecording ? 7 : 29, style: .continuous)
                .fill(isVideo ? Color(hex: 0xEF4444) : Color.white)
                .frame(width: isRecording ? 26 : 58, height: isRecording ? 26 : 58)
                .animation(.spring(response: 0.24, dampingFraction: 0.8), value: isRecording)
                .animation(.spring(response: 0.24, dampingFraction: 0.8), value: isVideo)
        }
        .scaleEffect(isPressingShutter ? 0.90 : 1.0)
        .animation(.easeOut(duration: 0.12), value: isPressingShutter)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !isPressingShutter else { return }
                    isPressingShutter = true
                    didHoldSwitchMode = false
                    holdSwitchTask?.cancel()

                    // Giữ nút chụp 0.45s (khi không đang quay) để chuyển giữa Chụp ảnh <-> Quay video
                    guard !viewModel.cameraService.isRecording else { return }
                    holdSwitchTask = Task {
                        try? await Task.sleep(nanoseconds: 450_000_000)
                        guard !Task.isCancelled else { return }
                        await MainActor.run {
                            guard isPressingShutter, !viewModel.cameraService.isRecording else { return }
                            didHoldSwitchMode = true
                            viewModel.toggleCaptureMode()
                        }
                    }
                }
                .onEnded { _ in
                    holdSwitchTask?.cancel()
                    holdSwitchTask = nil
                    let shouldFireTap = !didHoldSwitchMode
                    isPressingShutter = false
                    didHoldSwitchMode = false
                    if shouldFireTap {
                        viewModel.handleShutterTap()
                    }
                }
        )
        .accessibilityLabel(isVideo ? (isRecording ? "Dừng quay video" : "Quay video") : "Chụp ảnh")
        .accessibilityHint("Giữ để chuyển chế độ chụp ảnh và quay video")
    }
}
