import AppKit

// AppKit 生命周期入口（不使用 SwiftUI @main App）。
// AppDelegate 标注为 @MainActor，顶层代码在 Swift 5 语言模式下是非隔离的，
// 因此用 assumeIsolated 把启动过程放回主 actor；实际仍在主线程、进入 run loop 之前执行。
MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
