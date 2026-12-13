import AppKit
import ClaudeCowCore
import Combine
import SwiftUI

extension Notification.Name {
    /// 设置页「重置气泡位置」按钮触发，由 AppDelegate 负责搬回默认位置并落盘。
    static let claudeCowResetBubblePosition = Notification.Name("ClaudeCow.resetBubblePosition")
}

/// AppKit 生命周期、单实例、状态栏菜单与事件监听。
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private var model: AppModel?
    private var theme: ThemeManager?
    private var singleInstanceLock: SingleInstanceLock?

    private var bubblePanel: BubblePanel?
    private var dashboardPanel: DashboardPanel?
    private var settingsWindow: NSWindow?
    private var logsWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private var toggleMenuItem: NSMenuItem?
    private var pinMenuItem: NSMenuItem?
    private var launchMenuItem: NSMenuItem?

    private let placementStore = ScreenPlacementStore()
    private let bubbleInteraction = BubbleInteraction()
    private var cancellables: Set<AnyCancellable> = []

    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var screenObserver: NSObjectProtocol?
    private var resetBubbleObserver: NSObjectProtocol?
    private var bubbleMoveWorkItem: DispatchWorkItem?

    // MARK: - NSApplicationDelegate

    func applicationDidFinishLaunching(_ notification: Notification) {
        let paths = AppPaths()
        let lock = SingleInstanceLock(paths: paths)
        guard lock.acquire() else {
            presentAlert(
                title: "Claude Cow 已在运行",
                message: "同一时间只能运行一个 Claude Cow 实例。"
            )
            NSApp.terminate(nil)
            return
        }
        singleInstanceLock = lock

        let model = AppModel(paths: paths)
        self.model = model
        let theme = ThemeManager(preferences: model.preferences)
        self.theme = theme

        model.onPanelVisibilityChange = { [weak self] visible in
            self?.applyPanelVisibility(visible)
        }
        model.onPreferencesChanged = { [weak self] value in
            self?.theme?.update(value)
        }
        model.onAlert = { [weak self] title, message in
            self?.presentAlert(title: title, message: message)
        }

        // 开发预览：离屏渲染主要界面后直接退出（不需要屏幕录制权限）。
        if UIPreviewRenderer.renderIfRequested(model: model, theme: theme) {
            NSApp.terminate(nil)
            return
        }

        buildBubblePanel()
        buildDashboardPanel()
        buildStatusItem()
        installEventMonitors()
        observeScreenChanges()
        observeDashboardSizing()
        observeResetBubblePosition()

        bubblePanel?.orderFrontRegardless()

        // 界面预览：CLAUDECOW_SHOW_PANEL=1 启动后自动展开面板，便于截图确认。
        if ProcessInfo.processInfo.environment["CLAUDECOW_SHOW_PANEL"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.model?.showPanel()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        bubbleMoveWorkItem?.cancel()
        cancellables.removeAll()
        if let bubblePanel {
            placementStore.save(frame: bubblePanel.frame)
        }
        model?.shutdown()
        removeEventMonitors()
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        if let resetBubbleObserver {
            NotificationCenter.default.removeObserver(resetBubbleObserver)
        }
        singleInstanceLock?.release()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // MARK: - NSWindowDelegate

    func windowDidMove(_ notification: Notification) {
        guard let movedWindow = notification.object as? NSWindow,
              movedWindow === bubblePanel else {
            return
        }
        schedulePlacementSave()
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let model else { return }
        toggleMenuItem?.title = model.panelVisible ? "收起面板" : "展开面板"
        pinMenuItem?.state = model.panelPinned ? .on : .off
        launchMenuItem?.state = model.preferences.launchAtLogin ? .on : .off
    }

    // MARK: - 窗口搭建

    private func buildBubblePanel() {
        guard let model, let theme else { return }
        let size = NSSize(width: 56, height: 56)
        let origin = placementStore.restoreOrigin(size: size)
        let panel = BubblePanel(contentRect: NSRect(origin: origin, size: size))
        panel.delegate = self

        let view = BubbleView(
            model: model,
            theme: theme,
            interaction: bubbleInteraction,
            onOpenSettings: { [weak self] in self?.showSettings() },
            onOpenLogs: { [weak self] in self?.showLogs() },
            onQuit: { [weak self] in self?.quit() }
        )
        let hostingView = BubbleHostingView(rootView: view)
        hostingView.frame = NSRect(origin: .zero, size: size)
        hostingView.autoresizingMask = [.width, .height]
        // 宿主视图判定为单击时：记一次点击（触发弹跳动画）并切换面板。
        hostingView.onClick = { [weak self] in
            guard let self else { return }
            self.bubbleInteraction.registerClick()
            self.model?.togglePanel()
        }

        panel.contentView = hostingView
        panel.setContentSize(size)
        bubblePanel = panel
    }

    private func buildDashboardPanel() {
        guard let model, let theme else { return }
        let size = NSSize(width: DashboardPanel.defaultWidth, height: DashboardPanel.defaultHeight)
        let panel = DashboardPanel(contentRect: NSRect(origin: .zero, size: size))

        let view = SessionDashboardView(
            model: model,
            theme: theme,
            onOpenSettings: { [weak self] in self?.showSettings() }
        )
        let hostingView = NSHostingView(rootView: view)
        hostingView.frame = NSRect(origin: .zero, size: size)
        hostingView.autoresizingMask = [.width, .height]

        panel.contentView = hostingView
        panel.setContentSize(size)
        dashboardPanel = panel
        updateDashboardHeight()
    }

    /// 菜单栏图标：Clawd 模板剪影，随系统菜单栏明暗自动着色。
    private func makeStatusIcon() -> NSImage {
        let renderer = ImageRenderer(
            content: ClawdSprite(activeCount: 0, animated: false, accent: .black)
                .frame(width: 18, height: 18)
        )
        renderer.scale = 2
        guard let image = renderer.nsImage else {
            let fallback = NSImage(
                systemSymbolName: "cpu",
                accessibilityDescription: "Claude Cow"
            ) ?? NSImage()
            fallback.isTemplate = true
            return fallback
        }
        image.isTemplate = true
        image.size = NSSize(width: 18, height: 18)
        return image
    }

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = makeStatusIcon()
            button.toolTip = "Claude Cow"
        }

        let menu = NSMenu()
        menu.delegate = self

        let toggle = NSMenuItem(title: "展开面板", action: #selector(togglePanelAction), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        toggleMenuItem = toggle

        let pin = NSMenuItem(title: "钉住面板", action: #selector(togglePinAction), keyEquivalent: "")
        pin.target = self
        menu.addItem(pin)
        pinMenuItem = pin

        menu.addItem(.separator())

        let rescan = NSMenuItem(title: "立即重扫", action: #selector(rescanAction), keyEquivalent: "r")
        rescan.target = self
        menu.addItem(rescan)

        let install = NSMenuItem(title: "安装/修复 Hook", action: #selector(installHooksAction), keyEquivalent: "")
        install.target = self
        menu.addItem(install)

        let launch = NSMenuItem(title: "开机自启", action: #selector(toggleLaunchAtLoginAction), keyEquivalent: "")
        launch.target = self
        menu.addItem(launch)
        launchMenuItem = launch

        menu.addItem(.separator())

        let settings = NSMenuItem(title: "设置…", action: #selector(openSettingsAction), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        let logs = NSMenuItem(title: "日志…", action: #selector(openLogsAction), keyEquivalent: "l")
        logs.target = self
        menu.addItem(logs)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 Claude Cow", action: #selector(quitAction), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        statusItem = item
    }

    // MARK: - 面板显隐

    private func applyPanelVisibility(_ visible: Bool) {
        guard let model, let panel = dashboardPanel else { return }
        if visible {
            let targetHeight = desiredDashboardHeight()
            if abs(panel.frame.height - targetHeight) > 0.5 {
                panel.setContentSize(
                    NSSize(width: DashboardPanel.defaultWidth, height: targetHeight)
                )
            }
            if let bubble = bubblePanel {
                let screen = bubble.screen ?? NSScreen.main ?? NSScreen.screens.first
                if let screen {
                    let origin = PanelPositioner.position(
                        bubbleFrame: bubble.frame,
                        panelSize: panel.frame.size,
                        screenVisibleFrame: screen.visibleFrame
                    )
                    panel.setFrameOrigin(origin)
                }
            }
            NSApp.activate(ignoringOtherApps: true)
            panel.orderFrontRegardless()
            panel.makeKey()
        } else {
            panel.orderOut(nil)
        }
        toggleMenuItem?.title = model.panelVisible ? "收起面板" : "展开面板"
    }

    // MARK: - 事件监听

    private func installEventMonitors() {
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            DispatchQueue.main.async {
                self?.handleGlobalClick()
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            DispatchQueue.main.async {
                self?.model?.hidePanel()
            }
            return nil
        }
    }

    private func removeEventMonitors() {
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }

    private func handleGlobalClick() {
        guard let model,
              model.panelVisible,
              !model.panelPinned,
              model.preferences.closeOnOutsideClick else {
            return
        }
        let location = NSEvent.mouseLocation
        if let panel = dashboardPanel, panel.isVisible, panel.frame.contains(location) {
            return
        }
        if let bubble = bubblePanel, bubble.frame.contains(location) {
            return
        }
        model.hidePanel()
    }

    private func schedulePlacementSave() {
        bubbleMoveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, let bubblePanel = self.bubblePanel else { return }
            self.placementStore.save(frame: bubblePanel.frame)
        }
        bubbleMoveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
    }

    // MARK: - 屏幕变化

    private func observeScreenChanges() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.async {
                self?.handleScreenChange()
            }
        }
    }

    private func handleScreenChange() {
        guard let bubblePanel else { return }
        let origin = placementStore.restoreOrigin(size: bubblePanel.frame.size)
        bubblePanel.setFrameOrigin(origin)
        if let model, model.panelVisible {
            applyPanelVisibility(true)
        }
    }

    // MARK: - 面板高度 / 气泡重置

    private func observeDashboardSizing() {
        guard let model else { return }
        model.$records
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.updateDashboardHeight()
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.updateDashboardHeight()
                }
            }
            .store(in: &cancellables)
    }

    /// 根据活跃记录数、分组数与「已完成」展开状态估算面板高度，限制在 360–560。
    private func desiredDashboardHeight() -> CGFloat {
        guard let model else { return DashboardPanel.defaultHeight }
        let active = model.records.filter { $0.status == .active }
        let done = model.records.filter { $0.status == .done }
        let groupCount = Set(active.map(\.effectiveGroupKey)).count
        let doneExpanded = UserDefaults.standard.bool(forKey: "doneExpanded")

        var height: CGFloat = 150
        height += CGFloat(active.count) * 46
        height += CGFloat(groupCount) * 26
        height += 34
        if active.isEmpty {
            height += 70
        }
        if doneExpanded {
            height += CGFloat(done.count) * 46
        }
        return min(
            max(height, DashboardPanel.minContentHeight),
            DashboardPanel.maxContentHeight
        )
    }

    private func updateDashboardHeight() {
        guard let panel = dashboardPanel else { return }
        let height = desiredDashboardHeight()
        guard abs(panel.frame.height - height) > 0.5 else { return }
        panel.setContentSize(
            NSSize(width: DashboardPanel.defaultWidth, height: height)
        )
        guard let model, model.panelVisible, let bubble = bubblePanel else { return }
        let screen = bubble.screen ?? NSScreen.main ?? NSScreen.screens.first
        if let screen {
            let origin = PanelPositioner.position(
                bubbleFrame: bubble.frame,
                panelSize: panel.frame.size,
                screenVisibleFrame: screen.visibleFrame
            )
            panel.setFrameOrigin(origin)
        }
    }

    private func observeResetBubblePosition() {
        resetBubbleObserver = NotificationCenter.default.addObserver(
            forName: .claudeCowResetBubblePosition,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.async {
                self?.resetBubblePosition()
            }
        }
    }

    /// 把气泡搬回当前屏幕右下角的默认位置并落盘。
    private func resetBubblePosition() {
        guard let bubblePanel,
              let screen = bubblePanel.screen ?? NSScreen.main ?? NSScreen.screens.first else {
            return
        }
        let margin: CGFloat = 24
        let visibleFrame = screen.visibleFrame
        let origin = CGPoint(
            x: max(visibleFrame.minX + margin, visibleFrame.maxX - margin - bubblePanel.frame.width),
            y: visibleFrame.minY + margin
        )
        bubblePanel.setFrameOrigin(origin)
        placementStore.save(frame: bubblePanel.frame)
        if let model, model.panelVisible {
            applyPanelVisibility(true)
        }
    }

    // MARK: - 动作

    @objc private func togglePanelAction() {
        model?.togglePanel()
    }

    @objc private func togglePinAction() {
        model?.togglePanelPinned()
    }

    @objc private func rescanAction() {
        model?.rescan()
    }

    @objc private func installHooksAction() {
        model?.installHooks()
    }

    @objc private func toggleLaunchAtLoginAction() {
        model?.toggleLaunchAtLogin()
    }

    @objc private func openSettingsAction() {
        showSettings()
    }

    @objc private func openLogsAction() {
        showLogs()
    }

    @objc private func quitAction() {
        quit()
    }

    private func quit() {
        model?.shutdown()
        NSApp.terminate(nil)
    }

    // MARK: - 设置 / 日志窗口

    private func showSettings() {
        guard let model, let theme else { return }
        let rootView = SettingsView(
            model: model,
            theme: theme,
            onOpenLogs: { [weak self] in self?.showLogs() }
        )
        if let settingsWindow {
            // 重建内容视图，让 onAppear 重新读取开机启动与 Hook 的真实状态。
            settingsWindow.contentView = NSHostingView(rootView: rootView)
            settingsWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let size = NSSize(width: 460, height: 540)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = "Claude Cow 设置"
        window.contentView = NSHostingView(rootView: rootView)
        window.setContentSize(size)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow = window
        model.logger.info("ui", "打开设置窗口")
    }

    private func showLogs() {
        guard let model else { return }
        if let logsWindow {
            logsWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let size = NSSize(width: 760, height: 520)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = "Claude Cow 日志"
        window.contentView = NSHostingView(rootView: LogViewerView(model: model))
        window.setContentSize(size)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        logsWindow = window
        model.logger.info("ui", "打开日志窗口")
    }

    // MARK: - 提示

    private func presentAlert(title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: "好")
        alert.runModal()
    }
}
