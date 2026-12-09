import Foundation

/// 面板相对气泡的定位纯函数。
///
/// 规则：
/// - 气泡在屏幕中线右侧 → 面板向左展开；否则向右展开。
/// - 上半屏对齐气泡顶部，下半屏对齐气泡底部。
/// - 越界时翻转到另一侧，仍然越界则 clamp 进 `visibleFrame`。
enum PanelPositioner {
    static func position(
        bubbleFrame: CGRect,
        panelSize: CGSize,
        screenVisibleFrame: CGRect,
        gap: CGFloat = 8,
        margin: CGFloat = 8
    ) -> CGPoint {
        let bubbleCenter = CGPoint(x: bubbleFrame.midX, y: bubbleFrame.midY)

        let opensRight = bubbleCenter.x < screenVisibleFrame.midX
        var x = opensRight
            ? bubbleFrame.maxX + gap
            : bubbleFrame.minX - gap - panelSize.width

        let minX = screenVisibleFrame.minX + margin
        let maxX = screenVisibleFrame.maxX - margin - panelSize.width
        if x < minX || x > maxX {
            x = opensRight
                ? bubbleFrame.minX - gap - panelSize.width
                : bubbleFrame.maxX + gap
        }
        if maxX >= minX {
            x = min(max(x, minX), maxX)
        } else {
            x = screenVisibleFrame.minX
        }

        let upperHalf = bubbleCenter.y >= screenVisibleFrame.midY
        var y = upperHalf
            ? bubbleFrame.maxY - panelSize.height
            : bubbleFrame.minY

        let minY = screenVisibleFrame.minY + margin
        let maxY = screenVisibleFrame.maxY - margin - panelSize.height
        if y < minY || y > maxY {
            y = upperHalf
                ? bubbleFrame.minY
                : bubbleFrame.maxY - panelSize.height
        }
        if maxY >= minY {
            y = min(max(y, minY), maxY)
        } else {
            y = screenVisibleFrame.minY
        }

        return CGPoint(x: x, y: y)
    }
}
