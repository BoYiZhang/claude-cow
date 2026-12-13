import AppKit
import ClaudeCowCore
import SwiftUI

/// 气泡窗口的宿主视图：接管左键按下/拖动/抬起，让 56×56 内容区整体可拖拽。
///
/// SwiftUI 内容会吞掉 mouseDown，导致窗口的 background dragging 失效，
/// 因此由本视图统一处理左键：小幅位移按点击回调（onClick），超过拖拽阈值后
/// 逐帧平移窗口，并在抬起时按光标所在屏收口到可视区域内。
/// 右键与悬停仍交由 SwiftUI 的 contextMenu / onHover 处理。
final class BubbleHostingView<Content: View>: NSHostingView<Content> {
    /// 单击（未拖动）时回调；AppDelegate 在此切换面板显示。
    var onClick: (() -> Void)?

    private var mouseDownLocation: CGPoint = .zero
    private var startWindowOrigin: CGPoint = .zero
    private var dragged = false

    /// 让首次点击（窗口未激活时）也能立即生效，而不是先用于激活窗口。
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    // MARK: - 左键事件接管

    override func mouseDown(with event: NSEvent) {
        // 记录按下时刻的鼠标绝对坐标（全局屏幕坐标系）与窗口原点，作为拖拽基准。
        mouseDownLocation = NSEvent.mouseLocation
        startWindowOrigin = window?.frame.origin ?? .zero
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        let mouseNow = NSEvent.mouseLocation
        guard !dragged else {
            moveWindow(forMouseAt: mouseNow)
            return
        }
        guard BubbleDragGeometry.exceededThreshold(start: mouseDownLocation, current: mouseNow) else {
            return
        }
        dragged = true
        moveWindow(forMouseAt: mouseNow)
    }

    override func mouseUp(with event: NSEvent) {
        if dragged {
            settleWindowOnCursorScreen()
        } else {
            onClick?()
        }
        clearDragState()
    }

    /// 辅助功能（VoiceOver 等）触发按压时等价于单击。
    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }

    // MARK: - 私有

    /// 窗口跟随鼠标平移：原点 = 按下时原点 + 鼠标位移（均为绝对屏幕坐标，跨屏可用）。
    private func moveWindow(forMouseAt mouseNow: CGPoint) {
        guard let window else { return }
        let origin = BubbleDragGeometry.proposedOrigin(
            startOrigin: startWindowOrigin,
            mouseDown: mouseDownLocation,
            mouseNow: mouseNow
        )
        window.setFrameOrigin(origin)
    }

    /// 拖拽结束：按光标所在屏把窗口收口到可视区域内，防止停在边缘或拖出屏幕。
    private func settleWindowOnCursorScreen() {
        guard let window else { return }
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouseLocation) } ?? window.screen
        guard let screen else { return }
        let origin = BubbleDragGeometry.clampedOrigin(
            window.frame.origin,
            size: window.frame.size,
            visibleFrame: screen.visibleFrame,
            margin: ScreenPlacementStore.margin
        )
        window.setFrameOrigin(origin)
    }

    private func clearDragState() {
        mouseDownLocation = .zero
        startWindowOrigin = .zero
        dragged = false
    }
}
