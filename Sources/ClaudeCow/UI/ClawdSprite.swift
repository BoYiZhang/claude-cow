import AppKit
import SwiftUI

/// 像素风格的 Clawd 形象（Claude Code 的橙色小生物）。
///
/// 造型全部落在 20×14 的整数像素网格上，用 `Canvas` 逐块填充矩形：
/// 背后一条横贯左右的钳臂、居中的方块身体、两只黑色方眼、两条腿。
/// 硬边、无描边、无渐变、无圆角。
///
/// 传入 `animated: true` 时启用待机浮动、随机眨眼、定时挥钳与角标脉冲；
/// 面板头部等小尺寸静态场景传 `animated: false` 即可。
struct ClawdSprite: View {
    /// 活跃会话数，大于 0 时在右上角显示圆形角标。
    var activeCount: Int = 0
    /// 是否启用内部待机动效（仍需未被系统「减弱动态效果」关闭）。
    var animated: Bool = false
    /// 角标与强调色。
    var accent: Color = ClawdSprite.bodyColor
    /// 外部触发挥钳的计数器（悬停等）。
    var waveTrigger: Int = 0
    /// 双钳是否同时上抬（新会话弹跳时短暂为 true）。
    var pincersRaised: Bool = false

    @Environment(\.displayScale) private var displayScale
    @State private var reduceMotion = false
    @State private var blink: CGFloat = 1
    @State private var rightWave: CGFloat = 0
    @State private var bob = false
    @State private var badgePulse = false
    @State private var visible = false
    @State private var blinkItem: DispatchWorkItem?
    @State private var waveItem: DispatchWorkItem?

    static let bodyColor = Color(red: 0xD9 / 255.0, green: 0x77 / 255.0, blue: 0x57 / 255.0)
    static let eyeColor = Color(red: 0x2A / 255.0, green: 0x1F / 255.0, blue: 0x1B / 255.0)

    private var motionOn: Bool {
        animated && !reduceMotion
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            GeometryReader { geo in
                let cell = min(geo.size.width / 22, geo.size.height / 18)
                pixelCanvas(cell: cell, size: geo.size)
                    .offset(y: motionOn ? (bob ? cell * 0.6 : -cell * 0.6) : 0)
                    .animation(
                        motionOn ? .easeInOut(duration: 1.5).repeatForever(autoreverses: true) : nil,
                        value: bob
                    )
            }
            if activeCount > 0 {
                badge
            }
        }
        .onAppear {
            visible = true
            configureMotion()
        }
        .onDisappear {
            visible = false
            blinkItem?.cancel()
            waveItem?.cancel()
        }
        .onChange(of: waveTrigger) { _ in
            triggerWave()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)) { _ in
            configureMotion()
        }
    }

    // MARK: - 像素绘制

    private func pixelCanvas(cell: CGFloat, size: CGSize) -> some View {
        Canvas { context, _ in
            let originX = (size.width - 20 * cell) / 2
            let originY = (size.height - 14 * cell) / 2

            func block(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path {
                let rect = CGRect(
                    x: snap(originX + x * cell),
                    y: snap(originY + y * cell),
                    width: snap(w * cell),
                    height: snap(h * cell)
                )
                return Path(rect)
            }

            // 左右钳臂，画在身体后面；挥钳 / 弹跳时上抬，中段被身体遮住。
            let leftLift: CGFloat = pincersRaised ? 1 : 0
            let rightLift: CGFloat = max(pincersRaised ? 1 : 0, rightWave)
            context.fill(block(0, 3 - leftLift, 3, 4), with: .color(Self.bodyColor))
            context.fill(block(17, 3 - rightLift, 3, 4), with: .color(Self.bodyColor))

            // 身体：x 3..17，y 0..10。
            context.fill(block(3, 0, 14, 10), with: .color(Self.bodyColor))

            // 眼睛：两个 2×2 方块，眨眼时高度压到 0.3 格（底边对齐）。
            let eyeHeight = 2 * blink
            let eyeY = 4 - eyeHeight
            context.fill(block(5, eyeY, 2, eyeHeight), with: .color(Self.eyeColor))
            context.fill(block(13, eyeY, 2, eyeHeight), with: .color(Self.eyeColor))

            // 两条腿：3×3 方块。
            context.fill(block(5, 10, 3, 3), with: .color(Self.bodyColor))
            context.fill(block(12, 10, 3, 3), with: .color(Self.bodyColor))
        }
    }

    /// 把坐标对齐到设备像素，避免实心矩形边缘被抗锯齿糊掉。
    private func snap(_ value: CGFloat) -> CGFloat {
        guard displayScale > 0 else { return value.rounded() }
        return (value * displayScale).rounded() / displayScale
    }

    // MARK: - 角标

    private var badge: some View {
        Text(activeCount > 99 ? "99+" : "\(activeCount)")
            .font(.system(size: activeCount > 9 ? 8 : 9, weight: .bold, design: .rounded))
            .foregroundColor(.white)
            .padding(.horizontal, activeCount > 9 ? 3 : 0)
            .frame(minWidth: 17, minHeight: 17)
            .background(Capsule().fill(accent))
            .overlay(Capsule().stroke(Color.white.opacity(0.85), lineWidth: 1.2))
            .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
            .scaleEffect(badgePulse ? 1.08 : 1.0)
            .animation(
                motionOn ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true) : nil,
                value: badgePulse
            )
            .padding(1)
            .transition(.scale.combined(with: .opacity))
    }

    // MARK: - 动效控制

    private func configureMotion() {
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        blinkItem?.cancel()
        waveItem?.cancel()

        guard motionOn else {
            blink = 1
            rightWave = 0
            bob = false
            badgePulse = false
            return
        }

        withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true)) {
            bob = true
        }
        updateBadgePulse()
        scheduleBlink()
        scheduleWave()
    }

    private func updateBadgePulse() {
        if activeCount >= 5 && motionOn {
            guard !badgePulse else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                badgePulse = true
            }
        } else {
            badgePulse = false
        }
    }

    private func triggerWave() {
        guard motionOn else { return }
        withAnimation(.easeOut(duration: 0.18)) {
            rightWave = 1
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            withAnimation(.easeIn(duration: 0.18)) {
                rightWave = 0
            }
        }
    }

    private func scheduleWave() {
        guard motionOn, visible else { return }
        waveItem?.cancel()
        let item = DispatchWorkItem {
            guard motionOn, visible else { return }
            triggerWave()
            scheduleWave()
        }
        waveItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Double.random(in: 6...8), execute: item)
    }

    private func scheduleBlink() {
        guard motionOn, visible else { return }
        blinkItem?.cancel()
        let item = DispatchWorkItem {
            guard motionOn, visible else { return }
            withAnimation(.easeInOut(duration: 0.06)) {
                blink = 0.15
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                guard visible else { return }
                withAnimation(.easeInOut(duration: 0.08)) {
                    blink = 1
                }
                scheduleBlink()
            }
        }
        blinkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Double.random(in: 4...6), execute: item)
    }
}
