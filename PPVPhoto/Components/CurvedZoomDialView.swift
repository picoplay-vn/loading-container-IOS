import SwiftUI
import UIKit

/// Thanh kéo cong (Curved Zoom Dial) đặt giữa cạnh dưới khung preview.
/// Kéo ngang mượt mà theo thang logarit để zoom in/out liên tục, có rung haptic nhẹ tại các mốc chuẩn.
struct CurvedZoomDialView: View {
    let currentZoom: CGFloat
    let minZoom: CGFloat
    let maxZoom: CGFloat
    let onZoomChanged: (CGFloat) -> Void

    @State private var isDragging: Bool = false
    @State private var dragStartZoom: CGFloat = 1.0
    @State private var lastMilestone: CGFloat? = nil

    private let feedback = UISelectionFeedbackGenerator()
    private let milestones: [CGFloat] = [0.5, 1.0, 2.0, 3.0, 5.0]

    private var formattedZoom: String {
        if abs(currentZoom - round(currentZoom)) < 0.05 && currentZoom >= 1.0 {
            return "\(Int(round(currentZoom)))×"
        }
        return String(format: "%.1f×", currentZoom)
    }

    private var normalizedPosition: CGFloat {
        let lo = log2(Double(max(0.25, minZoom)))
        let hi = log2(Double(max(minZoom + 0.01, maxZoom)))
        let cur = log2(Double(min(max(currentZoom, minZoom), maxZoom)))
        return CGFloat((cur - lo) / max(0.001, hi - lo))
    }

    var body: some View {
        VStack(spacing: 2) {
            Text(formattedZoom)
                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                .foregroundColor(isDragging || abs(currentZoom - 1.0) > 0.05 ? Color(hex: 0xFACC15) : .white)
                .shadow(color: .black.opacity(0.85), radius: 3, x: 0, y: 1)
                .onTapGesture {
                    let target: CGFloat = abs(currentZoom - 1.0) < 0.05 ? minZoom : 1.0
                    feedback.selectionChanged()
                    onZoomChanged(target)
                }

            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let curveDepth: CGFloat = 16
                let baseY: CGFloat = h - 4

                Canvas { ctx, size in
                    let startX: CGFloat = 14
                    let endX: CGFloat = size.width - 14
                    let spanX = max(1, endX - startX)
                    let midX = size.width / 2

                    // Đường cong chính
                    var arc = Path()
                    arc.move(to: CGPoint(x: startX, y: baseY))
                    arc.addQuadCurve(
                        to: CGPoint(x: endX, y: baseY),
                        control: CGPoint(x: midX, y: baseY - curveDepth * 2)
                    )
                    ctx.stroke(
                        arc,
                        with: .color(Color.white.opacity(isDragging ? 0.55 : 0.3)),
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
                    )

                    // Các vạch chia đều dọc theo cung cong
                    let tickCount = 24
                    for i in 0...tickCount {
                        let t = CGFloat(i) / CGFloat(tickCount)
                        let pt = quadPoint(t: t, p0: CGPoint(x: startX, y: baseY), p1: CGPoint(x: midX, y: baseY - curveDepth * 2), p2: CGPoint(x: endX, y: baseY))
                        let normal = quadNormal(t: t, p0: CGPoint(x: startX, y: baseY), p1: CGPoint(x: midX, y: baseY - curveDepth * 2), p2: CGPoint(x: endX, y: baseY))
                        let isMajor = i % 6 == 0
                        let tickLen: CGFloat = isMajor ? 7.5 : 4.0

                        var tick = Path()
                        tick.move(to: CGPoint(x: pt.x - normal.x * (tickLen * 0.45), y: pt.y - normal.y * (tickLen * 0.45)))
                        tick.addLine(to: CGPoint(x: pt.x + normal.x * (tickLen * 0.55), y: pt.y + normal.y * (tickLen * 0.55)))
                        ctx.stroke(
                            tick,
                            with: .color(Color.white.opacity(isMajor ? (isDragging ? 0.85 : 0.55) : (isDragging ? 0.45 : 0.25))),
                            style: StrokeStyle(lineWidth: isMajor ? 1.4 : 1.0, lineCap: .round)
                        )
                    }

                    // Vạch mốc chuẩn (0.5x, 1x, 2x, 3x, 5x)
                    let lo = log2(Double(max(0.25, minZoom)))
                    let hi = log2(Double(max(minZoom + 0.01, maxZoom)))
                    for m in milestones where m >= minZoom - 0.01 && m <= maxZoom + 0.01 {
                        let t = CGFloat((log2(Double(m)) - lo) / max(0.001, hi - lo))
                        let pt = quadPoint(t: t, p0: CGPoint(x: startX, y: baseY), p1: CGPoint(x: midX, y: baseY - curveDepth * 2), p2: CGPoint(x: endX, y: baseY))
                        let normal = quadNormal(t: t, p0: CGPoint(x: startX, y: baseY), p1: CGPoint(x: midX, y: baseY - curveDepth * 2), p2: CGPoint(x: endX, y: baseY))
                        var mark = Path()
                        mark.move(to: CGPoint(x: pt.x - normal.x * 5, y: pt.y - normal.y * 5))
                        mark.addLine(to: CGPoint(x: pt.x + normal.x * 5.5, y: pt.y + normal.y * 5.5))
                        ctx.stroke(
                            mark,
                            with: .color(Color(hex: 0xFACC15, opacity: isDragging ? 0.95 : 0.65)),
                            style: StrokeStyle(lineWidth: 2.0, lineCap: .round)
                        )
                    }

                    // Nút chỉ thị vị trí zoom hiện tại trên cung cong
                    let tCur = min(max(normalizedPosition, 0), 1)
                    let knobPt = quadPoint(t: tCur, p0: CGPoint(x: startX, y: baseY), p1: CGPoint(x: midX, y: baseY - curveDepth * 2), p2: CGPoint(x: endX, y: baseY))
                    let knobR: CGFloat = isDragging ? 5.5 : 4.2
                    let knobRect = CGRect(x: knobPt.x - knobR, y: knobPt.y - knobR, width: knobR * 2, height: knobR * 2)
                    ctx.fill(Path(ellipseIn: knobRect), with: .color(Color(hex: 0xFACC15)))
                    ctx.stroke(Path(ellipseIn: knobRect), with: .color(Color.white), lineWidth: 1.5)
                    _ = spanX
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            if !isDragging {
                                isDragging = true
                                dragStartZoom = currentZoom
                                feedback.prepare()
                            }
                            // Kéo trực tiếp theo vị trí X hoặc kéo tương đối mượt
                            let startX: CGFloat = 14
                            let endX: CGFloat = max(startX + 1, w - 14)
                            let span = endX - startX
                            let deltaT = val.translation.width / span

                            let lo = log2(Double(max(0.25, minZoom)))
                            let hi = log2(Double(max(minZoom + 0.01, maxZoom)))
                            let startT = CGFloat((log2(Double(max(minZoom, dragStartZoom))) - lo) / max(0.001, hi - lo))
                            let nextT = min(max(startT + deltaT, 0), 1)
                            let rawZoom = CGFloat(pow(2.0, lo + Double(nextT) * (hi - lo)))
                            let snapped = snapToMilestoneIfClose(rawZoom)
                            onZoomChanged(snapped)
                        }
                        .onEnded { _ in
                            isDragging = false
                            lastMilestone = nil
                        }
                )
            }
            .frame(height: 30)
        }
        .frame(width: 224)
        .opacity(isDragging ? 1.0 : 0.78)
        .animation(.easeOut(duration: 0.16), value: isDragging)
        .accessibilityLabel("Thu phóng camera \(formattedZoom)")
    }

    private func snapToMilestoneIfClose(_ zoom: CGFloat) -> CGFloat {
        for m in milestones where m >= minZoom - 0.01 && m <= maxZoom + 0.01 {
            if abs(zoom - m) < (m * 0.04) {
                if lastMilestone != m {
                    lastMilestone = m
                    feedback.selectionChanged()
                }
                return m
            }
        }
        if let prev = lastMilestone, abs(zoom - prev) > (prev * 0.08) {
            lastMilestone = nil
        }
        return zoom
    }

    private func quadPoint(t: CGFloat, p0: CGPoint, p1: CGPoint, p2: CGPoint) -> CGPoint {
        let u = 1 - t
        let x = u * u * p0.x + 2 * u * t * p1.x + t * t * p2.x
        let y = u * u * p0.y + 2 * u * t * p1.y + t * t * p2.y
        return CGPoint(x: x, y: y)
    }

    private func quadNormal(t: CGFloat, p0: CGPoint, p1: CGPoint, p2: CGPoint) -> CGPoint {
        let dx = 2 * (1 - t) * (p1.x - p0.x) + 2 * t * (p2.x - p1.x)
        let dy = 2 * (1 - t) * (p1.y - p0.y) + 2 * t * (p2.y - p1.y)
        let len = max(0.001, hypot(dx, dy))
        return CGPoint(x: -dy / len, y: dx / len)
    }
}
