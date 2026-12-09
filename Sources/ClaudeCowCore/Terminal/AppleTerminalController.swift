import Foundation

/// 通过 `/usr/bin/osascript` 子进程控制 Terminal.app。
///
/// 快照/聚焦默认 3 秒超时；resume 要新建窗口，单独给更长的 8 秒。
public final class AppleTerminalController: @unchecked Sendable {
    private let logger: AppLogger?
    private let osascriptPath: String
    private let timeout: TimeInterval
    private let resumeTimeout: TimeInterval
    private let lock = NSLock()
    /// resume 行锁：sessionId -> 最近一次尝试时间，3 秒内拒绝重复。
    private var recentResumes: [String: Date] = [:]
    private static let resumeLockInterval: TimeInterval = 3

    public init(
        logger: AppLogger? = nil,
        osascriptPath: String = "/usr/bin/osascript",
        timeout: TimeInterval = 3,
        resumeTimeout: TimeInterval = 8
    ) {
        self.logger = logger
        self.osascriptPath = osascriptPath
        self.timeout = timeout
        self.resumeTimeout = resumeTimeout
    }

    /// 一次遍历返回全部 Terminal.app 标签页；Terminal 未运行、超时或出错返回 nil。
    public func snapshot() -> TerminalSnapshot? {
        let result = ProcessRunner.run(
            osascriptPath,
            arguments: ["-e", AppleTerminalScriptBuilder.snapshotScript()],
            timeout: timeout
        )
        guard result.succeeded else {
            logger?.log(.debug, "terminal", "Terminal.app 快照不可用: \(Self.describe(result))")
            return nil
        }
        let snapshot = TerminalSnapshot.parseAppleTerminalOutput(result.stdout)
        logger?.log(.debug, "terminal", "Terminal.app 快照 \(snapshot.sessions.count) 个标签页")
        return snapshot
    }

    /// 按 tty 聚焦 Terminal.app 标签页。
    public func focus(tty: String?) -> TerminalActionResult {
        guard let targetTTY = ShellQuoting.normalizedTTY(tty) else {
            return .notFound
        }
        let result = ProcessRunner.run(
            osascriptPath,
            arguments: ["-e", AppleTerminalScriptBuilder.focusScript(), targetTTY],
            timeout: timeout
        )
        let outcome = AppleScriptResultClassifier.classify(result)
        logger?.log(outcome == .success ? .info : .warn, "terminal", "Terminal.app 聚焦 result=\(outcome) tty=\(targetTTY)")
        return outcome
    }

    /// 在指定 cwd 新窗口执行 `claude --resume <sessionId>`。
    ///
    /// `model` 非空时同时设置模型环境变量并追加 `--model`，保持恢复后的模型一致。
    public func resume(cwd: String, sessionId: String, model: String? = nil) -> TerminalActionResult {
        guard ShellQuoting.isValidSessionId(sessionId) else {
            return .failed("invalid session ID: \(sessionId)")
        }
        let path = cwd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else {
            return .failed("cwd is empty")
        }

        lock.lock()
        let now = Date()
        recentResumes = recentResumes.filter { now.timeIntervalSince($0.value) < Self.resumeLockInterval }
        if let last = recentResumes[sessionId], now.timeIntervalSince(last) < Self.resumeLockInterval {
            lock.unlock()
            return .failed("resume already in progress for \(sessionId)")
        }
        recentResumes[sessionId] = now
        lock.unlock()

        let shellCommand = ResumeCommandBuilder.shellCommand(
            cwd: path,
            sessionId: sessionId,
            model: model
        )
        let result = ProcessRunner.run(
            osascriptPath,
            arguments: ["-e", AppleTerminalScriptBuilder.resumeScript(), shellCommand],
            timeout: resumeTimeout
        )
        let outcome = AppleScriptResultClassifier.classify(result)
        logger?.log(outcome == .success ? .info : .warn, "terminal", "Terminal.app resume result=\(outcome) session=\(sessionId)")
        return outcome
    }

    private static func describe(_ result: ProcessRunResult) -> String {
        if result.timedOut { return "timeout" }
        let stderr = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return "exit=\(result.status) \(stderr)"
    }
}
