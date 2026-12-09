import Foundation

/// 按会话所属终端分发快照、聚焦与恢复，并暴露当前运行中的终端集合。
public final class TerminalCoordinator: @unchecked Sendable {
    /// 只有已完成的会话允许自动恢复；活跃会话找不到窗口时不应另开窗口。
    public static func shouldAutoResume(status: SessionStatus) -> Bool {
        status == .done
    }

    private let iterm: ITermController
    private let appleTerminal: AppleTerminalController
    private let logger: AppLogger?
    private let runningKindsProvider: () -> Set<TerminalKind>

    public init(
        iterm: ITermController? = nil,
        appleTerminal: AppleTerminalController? = nil,
        logger: AppLogger? = nil,
        runningKindsProvider: (() -> Set<TerminalKind>)? = nil
    ) {
        self.iterm = iterm ?? ITermController(logger: logger)
        self.appleTerminal = appleTerminal ?? AppleTerminalController(logger: logger)
        self.logger = logger
        self.runningKindsProvider = runningKindsProvider ?? {
            TerminalAppDetector.runningKinds(logger: logger)
        }
    }

    /// 当前运行中的受支持终端。
    public func runningKinds() -> Set<TerminalKind> {
        runningKindsProvider()
    }

    /// 取指定终端的快照；未知终端返回 nil。
    public func snapshot(for kind: TerminalKind) -> TerminalSnapshot? {
        switch kind {
        case .iterm2:
            return iterm.snapshot()
        case .appleTerminal:
            return appleTerminal.snapshot()
        case .unknown:
            return nil
        }
    }

    /// 聚焦记录所在的终端窗口。
    ///
    /// 已知终端不在运行时直接返回 notFound，不调用 osascript，
    /// 避免双击活跃会话时把已关闭的终端 App 顺带启动。
    /// 未知终端按 iTerm2、Terminal.app 的顺序尝试运行中的终端；
    /// 成功或权限拒绝立即返回，其余情况返回 notFound。
    public func focus(record: SessionRecord) -> TerminalActionResult {
        let kind = record.terminalKind
        switch kind {
        case .iterm2:
            guard runningKinds().contains(.iterm2) else { return .notFound }
            return iterm.focus(uuid: record.itermUUID, tty: record.tty)
        case .appleTerminal:
            guard runningKinds().contains(.appleTerminal) else { return .notFound }
            return appleTerminal.focus(tty: record.tty)
        case .unknown:
            let running = runningKinds()
            for runningKind in [TerminalKind.iterm2, .appleTerminal] where running.contains(runningKind) {
                let result: TerminalActionResult
                switch runningKind {
                case .iterm2:
                    result = iterm.focus(uuid: record.itermUUID, tty: record.tty)
                case .appleTerminal:
                    result = appleTerminal.focus(tty: record.tty)
                case .unknown:
                    continue
                }
                if result == .success || result == .permissionDenied {
                    return result
                }
            }
            return .notFound
        }
    }

    /// 在记录所属终端中恢复会话；终端未运行也会启动它。
    public func resume(record: SessionRecord, model: String?) -> TerminalActionResult {
        guard let cwd = record.cwd?.trimmingCharacters(in: .whitespacesAndNewlines),
              !cwd.isEmpty else {
            return .failed("cwd is empty")
        }
        guard let sessionId = record.sessionId, !sessionId.isEmpty else {
            return .failed("session ID is empty")
        }
        switch resumeKind(for: record) {
        case .iterm2:
            return iterm.resume(cwd: cwd, sessionId: sessionId, model: model)
        case .appleTerminal:
            return appleTerminal.resume(cwd: cwd, sessionId: sessionId, model: model)
        case .unknown:
            return .failed("unsupported terminal")
        }
    }

    /// 恢复使用的终端：已知终端保持不变；未知终端优先运行中的 iTerm2，
    /// 其次运行中的 Terminal.app，都未运行则使用 iTerm2。
    public func resumeKind(for record: SessionRecord) -> TerminalKind {
        let kind = record.terminalKind
        guard !kind.supported else { return kind }
        let running = runningKinds()
        if running.contains(.iterm2) {
            return .iterm2
        }
        if running.contains(.appleTerminal) {
            return .appleTerminal
        }
        return .iterm2
    }
}
