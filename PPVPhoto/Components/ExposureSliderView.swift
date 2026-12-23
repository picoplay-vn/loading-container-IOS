import SwiftUI

/// Thanh kéo chỉnh độ sáng (Exposure Bias -2.0 ... +2.0 EV) nằm dọc nhỏ gọn, mờ nhẹ bên phải khung camera.
/// Kéo lên để tăng sáng, kéo xuống để giảm sáng; chạm đúp biểu tượng mặt trời để đặt lại 0.0.
struct ExposureSliderView: View {
    @Binding var exposureBias: Float
    let range: ClosedRange<Float> = -2.0...2.0

    @State private var isDragging: Bool = false

    private let trackHeight: CGFloat = 112
    private let trackWidth: CGFloat = 3

    private var normalized: CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0.5 }
        return CGFloat((exposureBias - range.lowerBound) / span)
    }

    var body: some View {
        VStack(spacing: 6) {
            if isDragging {
                Text(String(format: "%+.1f", exposureBias))
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(hex: 0xFACC15))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.6))
                    .clipShape(Capsule())
                    .transition(.opacity)
            }

            Image(systemName: "sun.max.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(abs(exposureBias) > 0.05 ? Color(hex: 0xFACC15) : .white)
                .onTapGesture(count: 2) {
                    withAnimation(.easeOut(duration: 0.15)) {
                        exposureBias = 0.0
                    }
                }

            ZStack(alignment: .bottom) {
                Capsule()
                    .fill(Color.white.opacity(0.28))
                    .frame(width: trackWidth, height: trackHeight)

                // Vạch giữa (0 EV)
                Capsule()
                    .fill(Color.white.opacity(0.65))
                    .frame(width: 7, height: 1.5)
                    .offset(y: -trackHeight / 2)

                // Phần thanh mức hiện tại
                Capsule()
                    .fill(Color(hex: 0xFACC15).opacity(0.9))
                    .frame(width: trackWidth, height: max(2, trackHeight * normalized))

                // Nút kéo nhỏ
                Circle()
                    .fill(Color.white)
                    .frame(width: isDragging ? 13 : 10, height: isDragging ? 13 : 10)
                    .shadow(color: .black.opacity(0.45), radius: 2, x: 0, y: 1)
                    .offset(y: -max(0, min(trackHeight, trackHeight * normalized)) + (isDragging ? 6.5 : 5))
            }
            .frame(width: 30, height: trackHeight)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !isDragging {
                            withAnimation(.easeOut(duration: 0.12)) {
                                isDragging = true
                            }
                        }
                        let y = min(max(value.location.y, 0), trackHeight)
                        let frac = Float(1.0 - (y / trackHeight))
                        let raw = range.lowerBound + frac * (range.upperBound - range.lowerBound)
                        // Làm tròn bước 0.1 EV cho mượt
                        let stepped = (raw * 10).rounded() / 10
                        if abs(stepped - exposureBias) >= 0.05 {
                            exposureBias = stepped
                        }
                    }
                    .onEnded { _ in
                        withAnimation(.easeIn(duration: 0.2)) {
                            isDragging = false
                        }
                    }
            )
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .background(
            Capsule()
                .fill(Color.black.opacity(isDragging ? 0.36 : 0.18))
        )
        .opacity(isDragging ? 0.96 : 0.45)
        .animation(.easeInOut(duration: 0.18), value: isDragging)
    }
}
