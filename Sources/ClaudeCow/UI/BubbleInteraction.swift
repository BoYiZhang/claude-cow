import Combine
import Foundation

/// 气泡点击的桥接层：宿主视图（AppKit）通过它把点击事件发布给 SwiftUI 侧。
///
/// SwiftUI 视图监听 clickCount 变化触发弹跳动画，AppDelegate 负责切换面板。
@MainActor
final class BubbleInteraction: ObservableObject {
    /// 累计点击次数；每次自增都会触发 SwiftUI 的 onChange 响应。
    @Published private(set) var clickCount = 0

    func registerClick() {
        clickCount += 1
    }
}
