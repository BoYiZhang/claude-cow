import CoreGraphics
import Foundation

/// 气泡拖拽的纯几何计算：鼠标位移判定、窗口原点推算与屏幕边界收口。
///
/// 不依赖 AppKit，便于单元测试；AppKit 侧（宿主视图、位置持久化）统一复用这里的实现。
public enum BubbleDragGeometry {
    /// 鼠标移动超过该距离（pt）才判定为拖拽，否则视为点击。
    public static let dragThreshold: CGFloat = 3

    /// 鼠标从按下点到当前点的位移是否达到拖拽阈值（平方距离比较，`>=` 视为拖拽）。
    public static func exceededThreshold(
        start: CGPoint,
        current: CGPoint,
        threshold: CGFloat = dragThreshold
    ) -> Bool {
        let dx = current.x - start.x
        let dy = current.y - start.y
        return dx * dx + dy * dy >= threshold * threshold
    }

    /// 根据鼠标绝对坐标增量推算窗口新原点：
    /// 拖拽期间窗口应跟随鼠标平移，即原点加上鼠标位移量。
    public static func proposedOrigin(
        startOrigin: CGPoint,
        mouseDown: CGPoint,
        mouseNow: CGPoint
    ) -> CGPoint {
        CGPoint(
            x: startOrigin.x + (mouseNow.x - mouseDown.x),
            y: startOrigin.y + (mouseNow.y - mouseDown.y)
        )
    }

    /// 把窗口原点收口到屏幕可视区域内，四周保留指定边距。
    ///
    /// 窗口（含边距）大于可视区域时，单边推算出的上界会小于下界，
    /// 此时退化为直接贴到可视区域左下角。
    public static func clampedOrigin(
        _ origin: CGPoint,
        size: CGSize,
        visibleFrame: CGRect,
        margin: CGFloat
    ) -> CGPoint {
        let minX = visibleFrame.minX + margin
        let maxX = visibleFrame.maxX - margin - size.width
        let minY = visibleFrame.minY + margin
        let maxY = visibleFrame.maxY - margin - size.height

        let x = maxX >= minX ? min(max(origin.x, minX), maxX) : visibleFrame.minX
        let y = maxY >= minY ? min(max(origin.y, minY), maxY) : visibleFrame.minY
        return CGPoint(x: x, y: y)
    }
}
