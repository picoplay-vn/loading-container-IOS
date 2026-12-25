import PhotosUI
import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel = AppViewModel()
    @State private var pickerItems: [PhotosPickerItem] = []
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            backgroundGradient
                .ignoresSafeArea()

            VStack(spacing: 0) {
                cameraArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                controlPanel
                    .frame(maxWidth: .infinity)
            }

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
                                .fill(Color(hex: 0x18181B, opacity: 0.85))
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
                viewModel.galleryStore.refreshAlbum()
                viewModel.cameraService.start()
            } else if phase == .background {
                viewModel.cameraService.stop()
            }
        }
        .sheet(isPresented: $viewModel.isShareSheetPresented) {
            ShareSheet(activityItems: viewModel.shareURLs)
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Background

    private var backgroundGradient: some View {
        ZStack {
            Color(hex: 0x0A0A0C)
            RadialGradient(
                colors: [Color(hex: 0x1C1C22), .clear],
                center: .topLeading,
                startRadius: 10,
                endRadius: 500
            )
            RadialGradient(
                colors: [Color(hex: 0x14141A), .clear],
                center: .bottomTrailing,
                startRadius: 10,
                endRadius: 500
            )
        }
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
                        onTapFocus: { pt in viewModel.cameraService.focus(at: pt) }
                    )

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

                    // Top controls (positioned left-of-logo so it never overlaps top-right 25%)
                    VStack {
                        HStack(spacing: 8) {
                            Spacer()
                            Button {
                                viewModel.toggleOrientation()
                            } label: {
                                Text(viewModel.photoOrientation.label)
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 12)
                                    .frame(height: 34)
                                    .background(Color(hex: 0x1C1C1E, opacity: 0.45))
                                    .overlay(
                                        Capsule().stroke(Color.white.opacity(0.22), lineWidth: 1)
                                    )
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)

                            Button {
                                viewModel.toggleFlash()
                            } label: {
                                let flashOn = viewModel.cameraService.isFlashEnabled
                                Image(systemName: flashOn ? "bolt.fill" : "bolt.slash.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(flashOn ? Color(hex: 0xFACC15) : .white)
                                    .frame(width: 34, height: 34)
                                    .background(
                                        flashOn
                                            ? Color(hex: 0xFACC15, opacity: 0.22)
                                            : Color(hex: 0x1C1C1E, opacity: 0.45)
                                    )
                                    .overlay(
                                        Circle().stroke(
                                            flashOn
                                                ? Color(hex: 0xFACC15, opacity: 0.75)
                                                : Color.white.opacity(0.22),
                                            lineWidth: 1
                                        )
                                    )
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                viewModel.switchCamera()
                            } label: {
                                Image(systemName: "arrow.triangle.2.circlepath.camera")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(.white)
                                    .frame(width: 34, height: 34)
                                    .background(Color(hex: 0x1C1C1E, opacity: 0.45))
                                    .overlay(
                                        Circle().stroke(Color.white.opacity(0.22), lineWidth: 1)
                                    )
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)
                            Spacer()
                        }
                        .padding(.top, 10)
                        .padding(.trailing, fitW * 0.24)
                        Spacer()
                    }
                }
                .frame(width: fitW, height: fitH)
                .background(Color.black)
                .clipped()
                .overlay(alignment: .trailing) {
                    ExposureSliderView(
                        initialBias: viewModel.cameraService.exposureBias,
                        onBiasChanged: { bias, persist in
                            viewModel.cameraService.setExposureBias(bias, persist: persist)
                        }
                    )
                    .frame(width: 44, height: 186)
                    .padding(.trailing, 8)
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
                .fill(Color(hex: 0x1E1E22, opacity: 0.42))
                .overlay(
                    Rectangle()
                        .frame(height: 1)
                        .foregroundColor(Color.white.opacity(0.14)),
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
                            Spacer(minLength: hasVal ? 22 : 0)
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
                                .font(.system(size: 10, weight: .heavy))
                                .foregroundColor(.white)
                                .frame(width: 22, height: 22)
                                .background(Color.black.opacity(0.32))
                                .clipShape(Circle())
                        }
                        .padding(.trailing, 8)
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var captureRow: some View {
        HStack(alignment: .center, spacing: 10) {
            // Left: Upload + Gallery
            HStack(spacing: 14) {
                PhotosPicker(
                    selection: $pickerItems,
                    maxSelectionCount: GalleryStore.maxItems,
                    matching: .images
                ) {
                    VStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 44, height: 44)
                            .background(Color(hex: 0x1C1C1E, opacity: 0.45))
                            .overlay(
                                Circle().stroke(Color.white.opacity(0.2), lineWidth: 1)
                            )
                            .clipShape(Circle())
                        Text("Tải ảnh lên")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.white.opacity(0.75))
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.plain)

                Button {
                    viewModel.openGallery()
                } label: {
                    VStack(spacing: 4) {
                        ZStack(alignment: .topTrailing) {
                            Group {
                                if let latestThumb = viewModel.galleryStore.latestThumbnail {
                                    Image(uiImage: latestThumb)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 44, height: 44)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .stroke(Color.white.opacity(0.35), lineWidth: 1.2)
                                        )
                                } else {
                                    Image(systemName: "photo")
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundColor(.white.opacity(0.85))
                                        .frame(width: 44, height: 44)
                                        .background(Color(hex: 0x1C1C1E, opacity: 0.45))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .stroke(Color.white.opacity(0.2), lineWidth: 1)
                                        )
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                            }

                            if !viewModel.galleryStore.items.isEmpty {
                                Text(viewModel.galleryStore.items.count > 99 ? "99+" : "\(viewModel.galleryStore.items.count)")
                                    .font(.system(size: 10, weight: .heavy))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 5)
                                    .frame(minWidth: 18, minHeight: 18)
                                    .background(Color(hex: 0xEF4444))
                                    .clipShape(Capsule())
                                    .offset(x: 5, y: -5)
                            }
                        }
                        Text("Ảnh đã chụp")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.white.opacity(0.75))
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Center: Shutter button
            Button {
                viewModel.capturePhoto()
            } label: {
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.12))
                        .frame(width: 72, height: 72)
                    Circle()
                        .stroke(Color.white.opacity(0.88), lineWidth: 3.5)
                        .frame(width: 72, height: 72)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 58, height: 58)
                }
            }
            .buttonStyle(ShutterButtonStyle())

            // Right: Mode toggle pill
            HStack {
                Spacer(minLength: 0)
                Button {
                    viewModel.toggleMode()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.left.arrow.right")
                            .font(.system(size: 11, weight: .bold))
                        Text(viewModel.fields.mode.label)
                            .font(.system(size: 12.5, weight: .bold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .background(
                        viewModel.fields.mode == .item
                            ? Color(hex: 0xEF4444, opacity: 0.32)
                            : Color(hex: 0x3B82F6, opacity: 0.34)
                    )
                    .overlay(
                        Capsule().stroke(
                            viewModel.fields.mode == .item
                                ? Color(hex: 0xEF4444, opacity: 0.7)
                                : Color(hex: 0x3B82F6, opacity: 0.7),
                            lineWidth: 1.2
                        )
                    )
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.top, 2)
    }
}

private struct ShutterButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
