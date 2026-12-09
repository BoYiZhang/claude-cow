import AppKit
import ClaudeCowCore
import Combine
import Foundation

/// UI 状态与 Core 服务的汇聚点。
///
/// 负责启动顺序、把后台回调切回主线程、把用户动作翻译成 `SessionStore` / `TerminalCoordinator` 调用。
@MainActor
final class AppModel: ObservableObject {
    let paths: AppPaths
    let logger: AppLogger
    let preferencesStore: PreferencesStore
    let sessionStore: SessionStore
    let spoolWatcher: SpoolWatcher
    let livenessMonitor: LivenessMonitor
    let backfillService: BackfillService
    let historyImporter: HistoryImporter
    let terminalCoordinator: TerminalCoordinator

    @Published var records: [SessionRecord] = []
    @Published var preferences: Preferences
    @Published var hookInstalled = false
    @Published var automationStatuses: [TerminalKind: AutomationPermission.Status] = [:]
    @Published var availableTerminals: Set<TerminalKind> = []
    @Published var todayTokenUsage: TokenUsage = .zero
    @Published var panelVisible = false
    @Published var panelPinned: Bool
    /// 实时日志（唯一消费者：AppModel 从 `logger.stream` 追加，日志窗口只读该数组）。
    @Published var logEntries: [LogEntry] = []

    /// 面板显示 / 隐藏时通知 AppDelegate 摆放窗口。
    var onPanelVisibilityChange: ((Bool) -> Void)?
    /// 偏好变化时通知 ThemeManager 刷新。
    var onPreferencesChanged: ((Preferences) -> Void)?
    /// 需要向用户提示错误时回调（AppDelegate 弹 NSAlert）。
    var onAlert: ((String, String) -> Void)?

    private let livenessInterval = LivenessIntervalBox()
    private let hookStatusService: HookStatusService
    private let tokenUsageService: TokenUsageService
    /// 仅用于界面预览：跳过 iTerm/回填/存活轮询，避免首次启动触发自动化授权框。
    private let offlineMode = ProcessInfo.processInfo.environment["CLAUDECOW_OFFLINE"] == "1"
    private var activationObservers: [NSObjectProtocol] = []
    private var logTask: Task<Void, Never>?
    private var backfillTimer: Timer?
    private var historyTimer: Timer?
    private var tokenUsageTimer: Timer?
    private var shuttingDown = false

    init(paths: AppPaths = AppPaths()) {
        self.paths = paths
        paths.ensureDirectories()

        let logger = AppLogger(paths: paths)
        self.logger = logger

        // 先读取偏好，才能按用户的级别 / 保留策略配置日志。
        let preferencesStore = PreferencesStore(paths: paths, logger: logger)
        preferencesStore.load()
        let loadedPreferences = preferencesStore.preferences
        self.preferencesStore = preferencesStore
        self.preferences = loadedPreferences
        logger.configure(
            AppLogger.Configuration(
                retentionDays: loadedPreferences.logRetentionDays,
                maxTotalSizeMB: loadedPreferences.logMaxTotalSizeMB,
                minimumLevel: loadedPreferences.logLevel
            )
        )

        let sessionStore = SessionStore(paths: paths, logger: logger)
        self.sessionStore = sessionStore
        sessionStore.load()
        self.records = sessionStore.records
        self.tokenUsageService = TokenUsageService()

        let spoolWatcher = SpoolWatcher(paths: paths, store: sessionStore, logger: logger)
        let backfillService = BackfillService(paths: paths, store: sessionStore, logger: logger)
        let historyImporter = HistoryImporter(paths: paths, store: sessionStore, logger: logger)
        let terminalCoordinator = TerminalCoordinator(logger: logger)
        self.spoolWatcher = spoolWatcher
        self.backfillService = backfillService
        self.historyImporter = historyImporter
        self.terminalCoordinator = terminalCoordinator

        let intervalBox = livenessInterval
        let livenessMonitor = LivenessMonitor(
            paths: paths,
            store: sessionStore,
            logger: logger,
            intervalProvider: { intervalBox.value },
            snapshotProvider: { kind in terminalCoordinator.snapshot(for: kind) },
            runningKindsProvider: { terminalCoordinator.runningKinds() },
            processSnapshotProvider: nil
        )
        self.livenessMonitor = livenessMonitor

        self.panelPinned = loadedPreferences.panelDefaultPinned
        self.hookStatusService = HookStatusService(logger: logger)

        sessionStore.onChange = { [weak self] in
            DispatchQueue.main.async {
                self?.refresh()
            }
        }
        preferencesStore.onChange = { [weak self] value in
            DispatchQueue.main.async {
                self?.applyPreferences(value)
            }
        }

        observeApplicationActivation()
        updateLivenessInterval()

        spoolWatcher.start()
        if !offlineMode {
            DispatchQueue.global(qos: .utility).async {
                backfillService.run()
            }
            DispatchQueue.global(qos: .utility).async {
                historyImporter.run()
                DispatchQueue.main.async {
                    self.refresh()
                }
            }
            livenessMonitor.start()
        }

        refreshStatus()
        self.logEntries = logger.recentEntries
        startLogStream()
        startBackfillTimer()
        startHistoryTimer()
        refreshTokenUsage()
        startTokenUsageTimer()
        logger.info("ui", "Claude Cow 已启动")
    }

    // MARK: - 生命周期

    func shutdown() {
        guard !shuttingDown else { return }
        shuttingDown = true
        logTask?.cancel()
        logTask = nil
        backfillTimer?.invalidate()
        backfillTimer = nil
        historyTimer?.invalidate()
        historyTimer = nil
        tokenUsageTimer?.invalidate()
        tokenUsageTimer = nil
        spoolWatcher.stop()
        livenessMonitor.stop()
        sessionStore.save()
        for observer in activationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        activationObservers.removeAll()
        logger.info("ui", "Claude Cow 退出")
    }

    // MARK: - 刷新

    func refresh() {
        records = sessionStore.records
    }

    /// 重新检查 Hook、运行中的终端与自动化权限（后台执行，避免 osascript 阻塞 UI）。
    func refreshStatus() {
        let service = hookStatusService
        let coordinator = terminalCoordinator
        let logger = logger
        let offline = offlineMode
        DispatchQueue.global(qos: .utility).async {
            let hookStatus = service.status()
            let iTermAutomation = AutomationPermission.currentStatus(for: .iterm2, logger: logger)
            let terminalAutomation = AutomationPermission.currentStatus(for: .appleTerminal, logger: logger)
            let runningKinds = offline ? [] : coordinator.runningKinds()
            DispatchQueue.main.async {
                self.hookInstalled = hookStatus.installed
                self.automationStatuses = [
                    .iterm2: iTermAutomation,
                    .appleTerminal: terminalAutomation,
                ]
                self.availableTerminals = runningKinds
                let iTermOnline = runningKinds.contains(.iterm2)
                let terminalOnline = runningKinds.contains(.appleTerminal)
                logger.debug(
                    "ui",
                    "状态刷新 hook=\(hookStatus.installed) iTerm2=\(iTermOnline) Terminal=\(terminalOnline) "
                        + "automation(iTerm2)=\(iTermAutomation.rawValue) automation(Terminal)=\(terminalAutomation.rawValue)"
                )
            }
        }
    }

    // MARK: - 面板

    func togglePanel() {
        if panelVisible {
            hidePanel()
        } else {
            showPanel()
        }
    }

    func showPanel() {
        guard !panelVisible else { return }
        panelVisible = true
        updateLivenessInterval()
        onPanelVisibilityChange?(true)
        logger.debug("ui", "面板展开")
    }

    func hidePanel() {
        guard panelVisible else { return }
        panelVisible = false
        updateLivenessInterval()
        onPanelVisibilityChange?(false)
        logger.debug("ui", "面板收起")
    }

    func togglePanelPinned() {
        setPanelPinned(!panelPinned)
    }

    func setPanelPinned(_ pinned: Bool) {
        panelPinned = pinned
        preferencesStore.update { $0.panelDefaultPinned = pinned }
        logger.info("ui", pinned ? "面板已钉住" : "面板取消钉住")
    }

    // MARK: - 会话动作

    func markDone(_ record: SessionRecord) {
        sessionStore.markDone(id: record.id, manual: true, reason: .manual)
        refresh()
    }

    func reactivate(_ record: SessionRecord) {
        sessionStore.reactivate(id: record.id)
        refresh()
    }

    func togglePin(_ record: SessionRecord) {
        sessionStore.togglePin(id: record.id)
        refresh()
    }

    func rename(_ record: SessionRecord, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        sessionStore.setTitle(id: record.id, title: trimmed.isEmpty ? nil : trimmed)
        refresh()
    }

    func setCategory(_ record: SessionRecord, to category: String?) {
        let trimmed = category?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = (trimmed?.isEmpty ?? true) ? nil : trimmed
        sessionStore.setCategory(id: record.id, category: value)
        refresh()
    }

    /// 双击会话：活跃会话只聚焦原终端；已完成会话才在新窗口恢复。
    func activate(_ record: SessionRecord) {
        let recordKind = record.terminalKind
        if recordKind.supported {
            activateTerminal(kind: recordKind)
        }

        let canResume = record.canResume
        var resumeTarget: (cwd: String, sessionId: String, model: String?)?
        if canResume,
           let cwd = record.cwd?.trimmingCharacters(in: .whitespacesAndNewlines), !cwd.isEmpty,
           let sessionId = record.sessionId, !sessionId.isEmpty {
            let trimmedModel = record.model?.trimmingCharacters(in: .whitespacesAndNewlines)
            let validModel = trimmedModel.flatMap { model -> String? in
                guard !model.isEmpty,
                      !model.hasPrefix("<"),
                      !model.lowercased().contains("synthetic") else {
                    return nil
                }
                return model
            }
            let resumeModel = validModel ?? preferences.effectiveDefaultModel
            resumeTarget = (cwd, sessionId, resumeModel)
        }

        let coordinator = terminalCoordinator
        let logger = logger
        let status = record.status
        DispatchQueue.global(qos: .userInitiated).async {
            let willResume = TerminalCoordinator.shouldAutoResume(status: status) && resumeTarget != nil
            // 未知终端只在即将自动恢复时才选择并前置目标终端；
            // 活跃会话不恢复，也不跳到错误的终端。
            if !recordKind.supported, willResume {
                let targetKind = coordinator.resumeKind(for: record)
                DispatchQueue.main.async {
                    self.activateTerminal(kind: targetKind)
                }
            }

            var usedResume = false
            var result: TerminalActionResult
            if willResume, let target = resumeTarget {
                usedResume = true
                result = coordinator.resume(record: record, model: target.model)
            } else {
                // 活跃会话找不到窗口时只提示，不自动 resume，避免额外开出重复会话。
                result = coordinator.focus(record: record)
            }

            logger.info("terminal", "激活会话 \(record.id): \(result), resume=\(usedResume)")
            DispatchQueue.main.async {
                if result == .success, status == .done {
                    self.reactivate(record)
                }
                self.handleActivationResult(result, status: status)
            }
        }
    }

    private func handleActivationResult(
        _ result: TerminalActionResult,
        status: SessionStatus
    ) {
        switch result {
        case .success:
            return
        case .permissionDenied:
            presentAlert(
                "需要自动化权限",
                "请在「系统设置 → 隐私与安全性 → 自动化」中允许 Claude Cow 控制终端。"
            )
        case .notFound:
            if status == .active {
                presentAlert(
                    "未找到终端窗口",
                    "该会话仍在运行，但无法定位其终端窗口；请在原终端中操作。"
                )
            } else {
                presentAlert("会话已结束", "该会话的终端窗口已关闭，且没有可恢复的 transcript。")
            }
        case .failed(let message):
            presentAlert("切换会话失败", message)
        }
    }

    private func activateTerminal(kind: TerminalKind) {
        guard let bundleIdentifier = kind.bundleIdentifier else { return }
        NSWorkspace.shared.runningApplications
            .first { $0.bundleIdentifier == bundleIdentifier }?
            .activate(options: [.activateAllWindows])
    }

    // MARK: - 维护动作

    /// 重新回填并消费 spool 中待处理事件。
    func rescan() {
        let backfill = backfillService
        let watcher = spoolWatcher
        logger.info("ui", "手动重扫")
        DispatchQueue.global(qos: .userInitiated).async {
            watcher.drainNow()
            backfill.run()
            DispatchQueue.main.async {
                self.refresh()
                self.refreshStatus()
            }
        }
    }

    /// 安装 / 修复 Hook（只在用户点菜单时调用）。
    func installHooks() {
        let service = hookStatusService
        let logger = logger
        DispatchQueue.global(qos: .userInitiated).async {
            let result = service.installOrRepair()
            DispatchQueue.main.async {
                self.hookInstalled = result.installed
                if result.succeeded {
                    logger.info("settings", "Hook 安装/修复完成")
                    self.presentAlert("Hook 已安装", result.message)
                } else {
                    logger.error("settings", "Hook 安装失败: \(result.message)")
                    self.presentAlert("Hook 安装失败", result.message)
                }
            }
        }
    }

    /// 设置页统一入口：修改偏好并立即落盘。
    ///
    /// `PreferencesStore.onChange` 会把结果写回 `preferences` 并通知 `onPreferencesChanged`，
    /// 因此主题、日志配置与面板行为会实时生效。
    func updatePreferences(_ mutate: (inout Preferences) -> Void) {
        preferencesStore.update(mutate)
    }

    /// 开启 / 关闭 Hook 采集。关闭只移除 settings.json 条目，保留已复制的脚本。
    func setHookCollection(enabled: Bool) {
        let service = hookStatusService
        let logger = logger
        DispatchQueue.global(qos: .userInitiated).async {
            let result = enabled ? service.installOrRepair() : service.uninstall()
            DispatchQueue.main.async {
                self.hookInstalled = result.installed
                self.refreshStatus()
                if result.succeeded {
                    logger.info("settings", enabled ? "Hook 采集已开启" : "Hook 采集已关闭")
                } else {
                    logger.error("settings", "Hook 采集切换失败: \(result.message)")
                    self.presentAlert(
                        enabled ? "Hook 开启失败" : "Hook 关闭失败",
                        result.message
                    )
                }
            }
        }
    }

    /// 立即执行一次日志文件轮转。
    func rotateLogs() {
        logger.rotateNow()
        logger.info("settings", "手动触发日志轮转")
    }

    /// 清空内存日志缓冲（不删除日志文件）。
    func clearLogBuffer() {
        logger.clearInMemory()
        logEntries.removeAll()
    }

    /// 在 Finder 中打开数据目录。
    func openDataDirectory() {
        NSWorkspace.shared.open(paths.baseDirectory)
    }

    /// 切换开机自启（读写 LaunchAgent）。
    func toggleLaunchAtLogin() {
        let enable = !preferences.launchAtLogin
        let logger = logger
        logger.info("settings", enable ? "准备开启开机自启" : "准备关闭开机自启")
        DispatchQueue.global(qos: .userInitiated).async {
            let manager = LoginItemManager(logger: logger)
            let result: Result<Void, LoginItemError> = enable ? manager.install() : manager.uninstall()
            DispatchQueue.main.async {
                switch result {
                case .success:
                    self.preferencesStore.update { $0.launchAtLogin = enable }
                    self.logger.info("settings", enable ? "已开启开机自启" : "已关闭开机自启")
                case .failure(let error):
                    self.logger.error("settings", "开机自启设置失败: \(error.localizedDescription)")
                    self.presentAlert("开机自启设置失败", error.localizedDescription)
                }
            }
        }
    }

    // MARK: - 内部

    /// 消费日志流的唯一消费者，追加进 `logEntries`（上限与 logger 内存缓冲一致）。
    private func startLogStream() {
        let stream = logger.stream
        logTask = Task { [weak self] in
            for await entry in stream {
                guard let self else { break }
                if self.logEntries.count >= AppLogger.memoryCapacity {
                    self.logEntries.removeFirst(
                        self.logEntries.count - AppLogger.memoryCapacity + 1
                    )
                }
                self.logEntries.append(entry)
            }
        }
    }

    /// 每 60 秒在后台回填一次并刷新，弥补 Hook 丢失事件的空档。
    private func startBackfillTimer() {
        guard !offlineMode else { return }
        backfillTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.runScheduledBackfill()
            }
        }
    }

    private func runScheduledBackfill() {
        guard !shuttingDown else { return }
        let backfill = backfillService
        DispatchQueue.global(qos: .utility).async {
            backfill.run()
            DispatchQueue.main.async {
                self.refresh()
            }
        }
    }

    /// 每 600 秒导入一次最近 7 天的历史对话，补齐未经过本 App 的会话。
    private func startHistoryTimer() {
        guard !offlineMode else { return }
        historyTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.runScheduledHistoryImport()
            }
        }
    }

    /// 启动时后台汇总一次今日 Token，之后每 60 秒刷新。
    private func startTokenUsageTimer() {
        tokenUsageTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshTokenUsage()
            }
        }
    }

    private func refreshTokenUsage() {
        guard !shuttingDown else { return }
        let service = tokenUsageService
        DispatchQueue.global(qos: .utility).async {
            let usage = service.todayUsage()
            DispatchQueue.main.async {
                self.todayTokenUsage = usage
            }
        }
    }

    private func runScheduledHistoryImport() {
        guard !shuttingDown else { return }
        let importer = historyImporter
        DispatchQueue.global(qos: .utility).async {
            importer.run()
            DispatchQueue.main.async {
                self.refresh()
            }
        }
    }

    private func applyPreferences(_ value: Preferences) {
        preferences = value
        logger.configure(
            AppLogger.Configuration(
                retentionDays: value.logRetentionDays,
                maxTotalSizeMB: value.logMaxTotalSizeMB,
                minimumLevel: value.logLevel
            )
        )
        updateLivenessInterval()
        onPreferencesChanged?(value)
    }

    private func updateLivenessInterval() {
        let value: TimeInterval
        if panelVisible {
            value = 3
        } else if NSApp.isActive {
            value = 10
        } else {
            value = 15
        }
        livenessInterval.value = value
    }

    private func observeApplicationActivation() {
        let center = NotificationCenter.default
        let activeToken = center.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.async {
                self?.updateLivenessInterval()
            }
        }
        activationObservers.append(activeToken)

        let inactiveToken = center.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.async {
                self?.updateLivenessInterval()
            }
        }
        activationObservers.append(inactiveToken)
    }

    private func presentAlert(_ title: String, _ message: String) {
        onAlert?(title, message)
    }
}

/// 存活检测间隔的线程安全快照（`intervalProvider` 在 liveness 后台队列读取）。
private final class LivenessIntervalBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: TimeInterval = 10

    var value: TimeInterval {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
        set {
            lock.lock()
            storage = newValue
            lock.unlock()
        }
    }
}
