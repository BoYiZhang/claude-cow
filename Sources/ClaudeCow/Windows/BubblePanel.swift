import AppKit

/// 56×56 无边框悬浮气泡窗口。
///
/// 非激活、始终置顶、加入所有 Space；点击与拖动由 BubbleHostingView 直接处理
/// （SwiftUI 内容区会吞掉 mouseDown，窗口原生 background dragging 无法生效），
/// 位置持久化在 `AppDelegate` / `ScreenPlacementStore` 侧完成。
final class BubblePanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
