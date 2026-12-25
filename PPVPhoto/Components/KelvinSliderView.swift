import SwiftUI
import UIKit

/// Thanh kéo chỉnh nhiệt độ màu (Kelvin: 2500K - 8500K) dạng trong suốt gọn gàng, kèm nút về Auto.
struct KelvinSliderView: View {
    let currentKelvin: Float?
    let onKelvinChanged: (Float?, Bool) -> Void

    @State private var isDragging: Bool = false
    private let feedback = UISelectionFeedbackGenerator()

    private let minK: Float = CameraService.minKelvin
    private let maxK: Float = CameraService.maxKelvin
    private let trackHeight: CGFloat = 112

    private var activeValue: Float {
        currentKelvin ?? 5200
    }

    private var normalized: CGFloat {
        CGFloat((activeValue - minK) / (maxK - minK))
    }

    var body: some View {
        VStack(spacing: 6) {
            Text(currentKelvin.map { "\(Int(round($0 / 100) * 100))K" } ?? "Auto")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(currentKelvin == nil ? .white : Color(hex: 0xFBBF24))
                .shadow(color: .black.opacity(0.85), radius: 2.5, x: 0, y: 1)

            ZStack(alignment: .bottom) {
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(hex: 0xF59E0B), // 8500K ấm
                                Color.white,          // ~5200K trung tính
                                Color(hex: 0x60A5FA)  // 2500K lạnh
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 3.5, height: trackHeight)
                    .shadow(color: .black.opacity(0.6), radius: 2, x: 0, y: 1)

                // Vạch trung tính 5200K
                RoundedRectangle(cornerRadius: 0.75)
                    .fill(Color.white.opacity(0.85))
                    .frame(width: 9, height: 1.5)
                    .offset(y: -trackHeight * CGFloat((5200 - minK) / (maxK - minK)))

                Circle()
                    .fill(Color.white)
                    .frame(width: isDragging ? 16 : 13, height: isDragging ? 16 : 13)
                    .shadow(color: .black.opacity(0.65), radius: 3, x: 0, y: 1)
                    .offset(y: -trackHeight * normalized + (isDragging ? 8 : 6.5))
            }
            .frame(width: 44, height: trackHeight)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        if !isDragging {
                            isDragging = true
                            feedback.prepare()
                        }
                        let y = min(max(val.location.y, 0), trackHeight)
                        let frac = Float(1.0 - (y / trackHeight))
                        let raw = minK + frac * (maxK - minK)
                        let stepped = (raw / 100).rounded() * 100
                        onKelvinChanged(stepped, false)
                    }
                    .onEnded { val in
                        let y = min(max(val.location.y, 0), trackHeight)
                        let frac = Float(1.0 - (y / trackHeight))
                        let raw = minK + frac * (maxK - minK)
                        let stepped = (raw / 100).rounded() * 100
                        isDragging = false
                        onKelvinChanged(stepped, true)
                    }
            )

            Button {
                feedback.selectionChanged()
                onKelvinChanged(nil, true)
            } label: {
                Text("Auto")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(currentKelvin == nil ? Color(hex: 0xFACC15) : .white.opacity(0.85))
                    .shadow(color: .black.opacity(0.85), radius: 2, x: 0, y: 1)
                    .frame(width: 44, height: 22)
            }
            .buttonStyle(.plain)
        }
        .frame(width: 48)
    }
}
