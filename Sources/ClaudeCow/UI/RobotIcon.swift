import AppKit
import SwiftUI

/// 气泡内的 Clawd 图标：在 `ClawdSprite` 之上叠加悬停微抬与新会话弹跳。
///
/// 待机浮动、随机眨眼、定时挥钳、角标脉冲由 `ClawdSprite` 内部驱动；
/// 这里负责新会话弹跳（整体 1→1.12→1，双钳上抬）与悬停触发一次挥钳。
/// 开启「减弱动态效果」时只保留静态 Clawd 与角标。
struct RobotIcon: View {
    /// 当前活跃会话数（决定角标与脉冲）。
    var activeCount: Int
    /// 外部触发弹跳的计数器（活跃数 +1 或点击气泡时递增）。
    var bounceTrigger: Int
    /// 鼠标是否悬停在气泡上。
    var hovered: Bool
    /// 角标颜色（来自主题强调色）。
    var accent: Color

    @State private var reduceMotion = false
    @State private var bounceScale: CGFloat = 1
    @State private var pincersRaised = false
    @State private var waveTrigger = 0
    @State private var lastBounceTrigger = 0

    var body: some View {
        ClawdSprite(
            activeCount: activeCount,
            animated: !reduceMotion,
            accent: accent,
            waveTrigger: waveTrigger,
            pincersRaised: pincersRaised
        )
        .scaleEffect(bounceScale)
        .animation(.spring(response: 0.24, dampingFraction: 0.55), value: bounceScale)
        .offset(y: (hovered && !reduceMotion) ? -1.5 : 0)
        .animation(.easeOut(duration: 0.16), value: hovered)
        .frame(width: 56, height: 56)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Claude Cow，活跃会话 \(activeCount) 个"))
        .onAppear {
            configureMotion()
        }
        .onChange(of: bounceTrigger) { value in
            handleBounce(value)
        }
        .onChange(of: hovered) { value in
            if value && !reduceMotion {
                waveTrigger += 1
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)) { _ in
            configureMotion()
        }
    }

    // MARK: - 动效控制

    private func configureMotion() {
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            bounceScale = 1
            pincersRaised = false
        }
    }

    private func handleBounce(_ value: Int) {
        guard value != lastBounceTrigger else { return }
        lastBounceTrigger = value
        guard !reduceMotion else { return }

        withAnimation(.spring(response: 0.2, dampingFraction: 0.45)) {
            bounceScale = 1.12
            pincersRaised = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.65)) {
                bounceScale = 1.0
                pincersRaised = false
            }
        }
    }
}
