import SwiftUI

/// Hộp thoại lưu và quản lý tối đa 5 cấu hình (Mode + các ô input).
struct PresetModalView: View {
    let presets: [SavedPreset]
    let currentFields: OverlayFields
    let onClose: () -> Void
    let onSave: (String) -> Void
    let onLoad: (SavedPreset) -> Void
    let onDelete: (String) -> Void

    @State private var name: String = ""
    @State private var errorMessage: String = ""
    @FocusState private var isInputFocused: Bool

    private var isFull: Bool {
        presets.count >= AppViewModel.maxPresets
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .onTapGesture { onClose() }

            VStack(alignment: .leading, spacing: 14) {
                // Header
                HStack {
                    Text("Lưu cấu hình (\(presets.count)/\(AppViewModel.maxPresets))")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.white)
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white.opacity(0.85))
                            .frame(width: 30, height: 30)
                            .background(Color.white.opacity(0.1))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }

                // Current fields summary
                HStack(spacing: 8) {
                    Text(currentFields.mode.label)
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundColor(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(modeBadgeColor(currentFields.mode))
                        .clipShape(Capsule())

                    Text(currentFields.summaryText.isEmpty ? "—" : currentFields.summaryText)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(.white.opacity(0.75))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                // Save form or full notice
                if isFull {
                    Text("Đã đạt tối đa 5 cấu hình. Hãy xoá bớt 1 mục để lưu mới.")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(Color(hex: 0xFDE047))
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(hex: 0xB45309, opacity: 0.25))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color(hex: 0xFDE047, opacity: 0.35), lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    HStack(spacing: 8) {
                        TextField(
                            "",
                            text: $name,
                            prompt: Text("Đặt tên cấu hình (VD: Cont 321)")
                                .foregroundColor(.white.opacity(0.4))
                        )
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .autocorrectionDisabled()
                        .focused($isInputFocused)
                        .onChange(of: name) { newVal in
                            if newVal.count > 28 {
                                name = String(newVal.prefix(28))
                            }
                            if !errorMessage.isEmpty { errorMessage = "" }
                        }
                        .onSubmit { submit() }
                        .padding(.horizontal, 12)
                        .frame(height: 42)
                        .background(Color.white.opacity(0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color.white.opacity(0.16), lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                        Button("Lưu lại") {
                            submit()
                        }
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(Color(hex: 0x052E16))
                        .padding(.horizontal, 14)
                        .frame(height: 42)
                        .background(Color(hex: 0x22C55E))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }

                if !errorMessage.isEmpty {
                    Text(errorMessage)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(hex: 0xF87171))
                }

                // Preset list
                ScrollView {
                    if presets.isEmpty {
                        Text("Chưa có cấu hình nào được lưu")
                            .font(.system(size: 13))
                            .foregroundColor(.white.opacity(0.5))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 20)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(presets) { preset in
                                HStack(spacing: 8) {
                                    Button {
                                        onLoad(preset)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack(spacing: 6) {
                                                Circle()
                                                    .fill(modeBadgeColor(preset.fields.mode))
                                                    .frame(width: 8, height: 8)
                                                Text(preset.name)
                                                    .font(.system(size: 14, weight: .bold))
                                                    .foregroundColor(.white)
                                                    .lineLimit(1)
                                                Text(preset.fields.mode.label)
                                                    .font(.system(size: 10.5, weight: .semibold))
                                                    .foregroundColor(.white.opacity(0.6))
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(Color.white.opacity(0.08))
                                                    .clipShape(Capsule())
                                            }
                                            let summary = preset.fields.summaryText
                                            if !summary.isEmpty {
                                                Text(summary)
                                                    .font(.system(size: 12))
                                                    .foregroundColor(.white.opacity(0.6))
                                                    .lineLimit(1)
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 10)
                                        .background(Color.white.opacity(0.06))
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        onDelete(preset.id)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundColor(Color(hex: 0xF87171))
                                            .frame(width: 40, height: 40)
                                            .background(Color(hex: 0xEF4444, opacity: 0.14))
                                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .frame(maxHeight: 240)
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(hex: 0x18181B, opacity: 0.97))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.6), radius: 28, x: 0, y: 14)
            .padding(.horizontal, 18)
            .frame(maxWidth: 420)
        }
        .onAppear {
            if !isFull {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    isInputFocused = true
                }
            }
        }
    }

    private func submit() {
        guard !isFull else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            errorMessage = "Vui lòng nhập tên cấu hình"
            isInputFocused = true
            return
        }
        onSave(trimmed)
    }

    private func modeBadgeColor(_ mode: AppMode) -> Color {
        mode == .item ? Color(hex: 0xEF4444) : Color(hex: 0x3B82F6)
    }
}
