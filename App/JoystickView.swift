import SwiftUI

struct JoystickView: View {
    /// 方位角（北為 0）與推動幅度 0...1。
    let onChange: (Double, Double) -> Void
    @State private var knob: CGSize = .zero
    private let radius: CGFloat = 65

    var body: some View {
        ZStack {
            Circle().fill(.ultraThinMaterial)
            Circle().strokeBorder(Color.secondary.opacity(0.4), lineWidth: 1)
            Text("北").font(.caption2).foregroundStyle(.secondary).offset(y: -radius + 12)
            Circle().fill(Color.accentColor).frame(width: 56, height: 56).shadow(radius: 3).offset(knob)
        }
        .frame(width: radius * 2, height: radius * 2)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let dx = value.location.x - radius
                    let dy = value.location.y - radius
                    let length = sqrt(dx * dx + dy * dy)
                    let scale = length > radius ? radius / length : 1
                    knob = CGSize(width: dx * scale, height: dy * scale)
                    let strength = min(Double(length / radius), 1)
                    // 中心留一小塊死區，避免手指輕放就移動。
                    if strength < 0.15 {
                        onChange(0, 0)
                    } else {
                        let degrees = Double(atan2(dx, -dy)) * 180 / Double.pi
                        onChange(degrees < 0 ? degrees + 360 : degrees, strength)
                    }
                }
                .onEnded { _ in
                    withAnimation(.spring(duration: 0.2)) { knob = .zero }
                    onChange(0, 0)
                }
        )
        .onDisappear { onChange(0, 0) }
        .accessibilityLabel("移動搖桿")
    }
}
