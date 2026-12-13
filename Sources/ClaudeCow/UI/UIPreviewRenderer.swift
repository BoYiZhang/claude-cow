import AppKit
import ClaudeCowCore
import SwiftUI

/// 仅用于开发预览：设置 `CLAUDECOW_RENDER_UI=<目录>` 时，
/// 把主要界面离屏渲染为 PNG 后退出，避免依赖屏幕录制权限。
@MainActor
enum UIPreviewRenderer {
    static func renderIfRequested(model: AppModel, theme: ThemeManager) -> Bool {
        guard let directory = ProcessInfo.processInfo.environment["CLAUDECOW_RENDER_UI"],
              !directory.isEmpty else {
            return false
        }
        let base = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)

        // 预览使用脱敏示例状态，避免把真实会话、终端或权限状态带进截图。
        model.hookInstalled = true
        model.availableTerminals = [.iterm2, .appleTerminal]
        model.automationStatuses = [.iterm2: .allowed, .appleTerminal: .allowed]
        model.todayTokenUsage = TokenUsage(
            inputTokens: 12_345,
            outputTokens: 4_567,
            cacheWriteTokens: 3_000,
            cacheReadTokens: 80_000
        )

        // M1 定稿后只有一种扁平列表，只渲染这一份面板预览。
        render(
            SessionDashboardView(
                model: model,
                theme: theme,
                onOpenSettings: {},
                scrolls: false
            ),
            size: CGSize(width: 320, height: 560),
            to: base.appendingPathComponent("dashboard.png")
        )
        render(
            SessionDashboardView(
                model: model,
                theme: theme,
                onOpenSettings: {},
                scrolls: false,
                donePreviewExpanded: true
            ),
            size: CGSize(width: 320, height: 1200),
            to: base.appendingPathComponent("dashboard-donedays.png")
        )
        render(
            SettingsView(model: model, theme: theme, onOpenLogs: {}),
            size: CGSize(width: 460, height: 540),
            to: base.appendingPathComponent("settings.png")
        )
        render(
            LogViewerView(model: model),
            size: CGSize(width: 760, height: 480),
            to: base.appendingPathComponent("logs.png")
        )
        render(
            ClawdSprite(activeCount: 0, animated: false, accent: theme.accent),
            size: CGSize(width: 224, height: 224),
            to: base.appendingPathComponent("clawd.png")
        )
        render(
            BubbleView(
                model: model,
                theme: theme,
                interaction: BubbleInteraction(),
                onOpenSettings: {},
                onOpenLogs: {},
                onQuit: {}
            ),
            size: CGSize(width: 112, height: 112),
            to: base.appendingPathComponent("bubble.png")
        )
        return true
    }

    private static func render<V: View>(_ view: V, size: CGSize, to url: URL) {
        // 用 NSHostingView + cacheDisplay 渲染，ImageRenderer 无法绘制
        // TabView / ColorPicker / TextField 等 AppKit 支撑控件。
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.colorSpace = .sRGB
        window.contentView = hosting
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window.orderFrontRegardless()

        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        defer { window.orderOut(nil) }
        guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            return
        }
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            return
        }
        try? png.write(to: url)
    }
}
