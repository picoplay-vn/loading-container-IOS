import SwiftUI
import UIKit

/// Thanh kéo Zoom dạng gọn: mặc định hiển thị chữ "1x" (hoặc mức zoom hiện tại),
/// chạm vào sẽ bung cung kéo cong mượt mà và tự thu gọn sau khi chỉnh xong.
struct CurvedZoomDialView: View {
    let currentZoom: CGFloat
    let minZoom: CGFloat
    let maxZoom: CGFloat
    let onZoomChanged: (CGFloat) -> Void

    @State private var isExpanded: Bool = false
    @State private var isDragging: Bool = false
    @State private var dragStartZoom: CGFloat = 1.0
    @State private var lastMilestone: CGFloat? = nil
    @State private var autoCollapseTask: Task<Void, Never>? = nil

    private let feedback = UISelectionFeedbackGenerator()
    private let milestones: [CGFloat] = [0.5, 1.0, 2.0, 3.0, 5.0]

    private var formattedZoom: String {
        if abs(currentZoom - round(currentZoom)) < 0.05 && currentZoom >= 1.0 {
            return "\(Int(round(currentZoom)))x"
        }
        return String(format: "%.1fx", currentZoom)
    }

    private var normalizedPosition: CGFloat {
        let lo = log2(Double(max(0.25, minZoom)))
        let hi = log2(Double(max(minZoom + 0.01, maxZoom)))
        let cur = log2(Double(min(max(currentZoom, minZoom), maxZoom)))
        return CGFloat((cur - lo) / max(0.001, hi - lo))
    }

    var body: some View {
        VStack(spacing: 4) {
            Button {
                feedback.selectionChanged()
                withAnimation(.easeOut(duration: 0.18)) {
                    isExpanded.toggle()
                }
                if isExpanded {
                    scheduleAutoCollapse()
                } else {
                    autoCollapseTask?.cancel()
                }
            } label: {
                Text(formattedZoom)
                    .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                    .foregroundColor(isExpanded || abs(currentZoom - 1.0) > 0.05 ? Color(hex: 0xFACC15) : .white)
                    .padding(.horizontal, 11)
                    .frame(minWidth: 38, minHeight: 28)
                    .background(Color.black.opacity(isExpanded ? 0.52 : 0.36))
                    .overlay(
                        Capsule().stroke(
                            isExpanded ? Color(hex: 0xFACC15, opacity: 0.7) : Color.white.opacity(0.22),
                            lineWidth: 1
                        )
                    )
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Thu phóng camera \(formattedZoom)")

            if isExpanded {
                curvedArcDial
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .bottom)))
            }
        }
        .onDisappear {
            autoCollapseTask?.cancel()
        }
    }

    private var curvedArcDial: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let curveDepth: CGFloat = 15
            let baseY: CGFloat = h - 4

            Canvas { ctx, size in
                let startX: CGFloat = 14
                let endX: CGFloat = size.width - 14
                let midX = size.width / 2
                let p0 = CGPoint(x: startX, y: baseY)
                let p1 = CGPoint(x: midX, y: baseY - curveDepth * 2)
                let p2 = CGPoint(x: endX, y: baseY)

                var arc = Path()
                arc.move(to: p0)
                arc.addQuadCurve(to: p2, control: p1)
                ctx.stroke(
                    arc,
                    with: .color(Color.white.opacity(isDragging ? 0.65 : 0.38)),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
                )

                let tickCount = 24
                for i in 0...tickCount {
                    let t = CGFloat(i) / CGFloat(tickCount)
                    let pt = quadPoint(t: t, p0: p0, p1: p1, p2: p2)
                    let normal = quadNormal(t: t, p0: p0, p1: p1, p2: p2)
                    let isMajor = i % 6 == 0
                    let tickLen: CGFloat = isMajor ? 7.5 : 4.0

                    var tick = Path()
                    tick.move(to: CGPoint(x: pt.x - normal.x * (tickLen * 0.45), y: pt.y - normal.y * (tickLen * 0.45)))
                    tick.addLine(to: CGPoint(x: pt.x + normal.x * (tickLen * 0.55), y: pt.y + normal.y * (tickLen * 0.55)))
                    ctx.stroke(
                        tick,
                        with: .color(Color.white.opacity(isMajor ? 0.72 : 0.32)),
                        style: StrokeStyle(lineWidth: isMajor ? 1.4 : 1.0, lineCap: .round)
                    )
                }

                let lo = log2(Double(max(0.25, minZoom)))
                let hi = log2(Double(max(minZoom + 0.01, maxZoom)))
                for m in milestones where m >= minZoom - 0.01 && m <= maxZoom + 0.01 {
                    let t = CGFloat((log2(Double(m)) - lo) / max(0.001, hi - lo))
                    let pt = quadPoint(t: t, p0: p0, p1: p1, p2: p2)
                    let normal = quadNormal(t: t, p0: p0, p1: p1, p2: p2)
                    var mark = Path()
                    mark.move(to: CGPoint(x: pt.x - normal.x * 5, y: pt.y - normal.y * 5))
                    mark.addLine(to: CGPoint(x: pt.x + normal.x * 5.5, y: pt.y + normal.y * 5.5))
                    ctx.stroke(
                        mark,
                        with: .color(Color(hex: 0xFACC15, opacity: 0.85)),
                        style: StrokeStyle(lineWidth: 2.0, lineCap: .round)
                    )
                }

                let tCur = min(max(normalizedPosition, 0), 1)
                let knobPt = quadPoint(t: tCur, p0: p0, p1: p1, p2: p2)
                let knobR: CGFloat = isDragging ? 5.5 : 4.5
                let knobRect = CGRect(x: knobPt.x - knobR, y: knobPt.y - knobR, width: knobR * 2, height: knobR * 2)
                ctx.fill(Path(ellipseIn: knobRect), with: .color(Color(hex: 0xFACC15)))
                ctx.stroke(Path(ellipseIn: knobRect), with: .color(Color.white), lineWidth: 1.5)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        if !isDragging {
                            isDragging = true
                            dragStartZoom = currentZoom
                            autoCollapseTask?.cancel()
                            feedback.prepare()
                        }
                        let span = max(1, w - 28)
                        let deltaT = val.translation.width / span
                        let lo = log2(Double(max(0.25, minZoom)))
                        let hi = log2(Double(max(minZoom + 0.01, maxZoom)))
                        let startT = CGFloat((log2(Double(max(minZoom, dragStartZoom))) - lo) / max(0.001, hi - lo))
                        let nextT = min(max(startT + deltaT, 0), 1)
                        let rawZoom = CGFloat(pow(2.0, lo + Double(nextT) * (hi - lo)))
                        onZoomChanged(snapToMilestoneIfClose(rawZoom))
                    }
                    .onEnded { _ in
                        isDragging = false
                        lastMilestone = nil
                        scheduleAutoCollapse()
                    }
            )
        }
        .frame(width: 224, height: 30)
    }

    private func scheduleAutoCollapse() {
        autoCollapseTask?.cancel()
        autoCollapseTask = Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard !isDragging else { return }
                withAnimation(.easeIn(duration: 0.18)) {
                    isExpanded = false
                }
            }
        }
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
        return CGPoint(
            x: u * u * p0.x + 2 * u * t * p1.x + t * t * p2.x,
            y: u * u * p0.y + 2 * u * t * p1.y + t * t * p2.y
        )
    }

    private func quadNormal(t: CGFloat, p0: CGPoint, p1: CGPoint, p2: CGPoint) -> CGPoint {
        let dx = 2 * (1 - t) * (p1.x - p0.x) + 2 * t * (p2.x - p1.x)
        let dy = 2 * (1 - t) * (p1.y - p0.y) + 2 * t * (p2.y - p1.y)
        let len = max(0.001, hypot(dx, dy))
        return CGPoint(x: -dy / len, y: dx / len)
    }
}
