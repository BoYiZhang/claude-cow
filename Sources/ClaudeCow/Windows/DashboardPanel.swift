import AppKit

/// 320 宽的无边框会话面板窗口。
///
/// 可成为 key（支持输入与 ESC），但不成为 main；关闭一律用 `orderOut`，不隐藏 App。
final class DashboardPanel: NSPanel {
    static let defaultWidth: CGFloat = 320
    static let defaultHeight: CGFloat = 480
    /// 高度随内容自适应时的边界。
    static let minContentHeight: CGFloat = 360
    static let maxContentHeight: CGFloat = 560

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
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

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
