import SwiftUI

/// Ô nhập phóng to đè lên khung camera để tránh bàn phím che mất panel phía dưới.
/// Riêng ô Container hiển thị thẻ 2 ô xếp trên/dưới (Container no & Seal no).
struct BigEditOverlayView: View {
    let activeField: FieldKey
    @Binding var fields: OverlayFields
    let onCancel: () -> Void
    let onConfirm: () -> Void

    @FocusState private var focusedInput: InputFocus?

    private enum InputFocus {
        case primary
        case secondary
    }

    private var isContainerPair: Bool {
        activeField == .containerNo
    }

    var body: some View {
        ZStack(alignment: .top) {
            // Chạm ra ngoài -> đóng và giữ nguyên nội dung vừa nhập
            Color.black.opacity(0.001)
                .ignoresSafeArea()
                .onTapGesture {
                    onConfirm()
                }

            VStack(spacing: 10) {
                if isContainerPair {
                    containerSplitBox
                } else {
                    singleFieldBox
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 64)
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                focusedInput = .primary
            }
        }
    }

    private var singleFieldBox: some View {
        HStack(spacing: 8) {
            singleInputField
            confirmButton(fullWidth: false)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.black.opacity(0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(activeField.accentColor.opacity(0.55), lineWidth: 1.2)
        )
        .shadow(color: .black.opacity(0.6), radius: 24, x: 0, y: 12)
    }

    private var singleInputField: some View {
        HStack(spacing: 6) {
            TextField(
                "",
                text: binding(for: activeField),
                prompt: Text(activeField.placeholder).foregroundColor(.white.opacity(0.38))
            )
            .font(.system(size: 17, weight: .bold))
            .foregroundColor(.white)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.characters)
            .submitLabel(.done)
            .focused($focusedInput, equals: .primary)
            .onSubmit { onConfirm() }

            if !fields[activeField].isEmpty {
                clearButton {
                    fields[activeField] = ""
                    focusedInput = .primary
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(Color.white.opacity(0.08))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var containerSplitBox: some View {
        VStack(alignment: .leading, spacing: 12) {
            containerInputRow
            sealInputRow
            HStack(spacing: 10) {
                Button("Huỷ") {
                    onCancel()
                }
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(.white.opacity(0.85))
                .frame(maxWidth: .infinity, minHeight: 42)
                .background(Color.white.opacity(0.09))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                confirmButton(fullWidth: true)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.black.opacity(0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.white.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.6), radius: 24, x: 0, y: 12)
    }

    private var containerInputRow: some View {
        let isFocused = focusedInput == .primary
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle()
                    .fill(Color(hex: 0xEF4444))
                    .frame(width: 7, height: 7)
                Text("CONTAINER NO")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.5)
                    .foregroundColor(.white.opacity(0.65))
            }
            HStack(spacing: 6) {
                TextField(
                    "",
                    text: binding(for: .containerNo),
                    prompt: Text("Container no").foregroundColor(.white.opacity(0.38))
                )
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(.white)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.characters)
                .submitLabel(.next)
                .focused($focusedInput, equals: .primary)
                .onSubmit { focusedInput = .secondary }

                if !fields.containerNo.isEmpty {
                    clearButton {
                        fields.containerNo = ""
                        focusedInput = .primary
                    }
                }
            }
            .padding(.horizontal, 13)
            .frame(height: 44)
            .background(Color.white.opacity(0.08))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isFocused ? Color(hex: 0xEF4444).opacity(0.8) : Color.white.opacity(0.14), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var sealInputRow: some View {
        let isFocused = focusedInput == .secondary
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle()
                    .fill(Color(hex: 0x34D399))
                    .frame(width: 7, height: 7)
                Text("SEAL NO")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.5)
                    .foregroundColor(.white.opacity(0.65))
            }
            HStack(spacing: 6) {
                TextField(
                    "",
                    text: binding(for: .sealNo),
                    prompt: Text("Seal no").foregroundColor(.white.opacity(0.38))
                )
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(.white)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.characters)
                .submitLabel(.done)
                .focused($focusedInput, equals: .secondary)
                .onSubmit { onConfirm() }

                if !fields.sealNo.isEmpty {
                    clearButton {
                        fields.sealNo = ""
                        focusedInput = .secondary
                    }
                }
            }
            .padding(.horizontal, 13)
            .frame(height: 44)
            .background(Color.white.opacity(0.08))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isFocused ? Color(hex: 0x34D399).opacity(0.8) : Color.white.opacity(0.14), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func clearButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 20))
                .foregroundColor(.white.opacity(0.6))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func confirmButton(fullWidth: Bool) -> some View {
        Button("OK") {
            onConfirm()
        }
        .font(.system(size: 15, weight: .heavy))
        .foregroundColor(Color(hex: 0x052E16))
        .frame(minWidth: fullWidth ? nil : 52, maxWidth: fullWidth ? .infinity : nil, minHeight: fullWidth ? 42 : 44)
        .padding(.horizontal, fullWidth ? 0 : 10)
        .background(Color(hex: 0x22C55E))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func binding(for key: FieldKey) -> Binding<String> {
        Binding(
            get: { fields[key] },
            set: { newValue in
                let limited = String(newValue.prefix(40))
                fields[key] = limited
            }
        )
    }
}
