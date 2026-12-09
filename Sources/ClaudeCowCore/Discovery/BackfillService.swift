import Foundation

/// 首次回填：扫描 iTerm2 / Terminal.app 与 claude 进程，匹配 transcript 并写入会话记录。
///
/// 打分规则（设计文档模块 4）：
/// - iTerm name（去后缀）与 aiTitle 完全相同 +100
/// - 互相包含 +60
/// - lastPrompt 前 40 字出现在 transcript contents +50
/// - transcript mtime 接近进程启动 +20
/// - transcript 首时间戳接近进程启动 +10
/// - ≥60 采用；只有一个候选且时间接近则低置信采用；否则建 synthetic 记录。
public final class BackfillService: @unchecked Sendable {
    public static let adoptionThreshold = 60
    public static let timeProximityWindow: TimeInterval = 300
    public static let promptPrefixLength = 40
    public static let maxRecentTranscripts = 20

    private let paths: AppPaths
    private let store: SessionStore
    private let logger: AppLogger?
    private let snapshotProvider: (TerminalKind) -> TerminalSnapshot?
    private let processSnapshotProvider: () -> [ProcessInfoRecord]?
    private let runningKindsProvider: () -> Set<TerminalKind>
    private let reader: TranscriptReader
    private let runStateLock = NSLock()
    private var runInFlight = false

    public init(
        paths: AppPaths,
        store: SessionStore,
        logger: AppLogger? = nil,
        snapshotProvider: ((TerminalKind) -> TerminalSnapshot?)? = nil,
        processSnapshotProvider: (() -> [ProcessInfoRecord]?)? = nil,
        runningKindsProvider: (() -> Set<TerminalKind>)? = nil
    ) {
        self.paths = paths
        self.store = store
        self.logger = logger
        let coordinator = TerminalCoordinator(logger: logger)
        self.snapshotProvider = snapshotProvider ?? { coordinator.snapshot(for: $0) }
        self.processSnapshotProvider = processSnapshotProvider ?? {
            ProcessSnapshot.claudeProcesses(enrich: true, logger: logger)
        }
        self.runningKindsProvider = runningKindsProvider ?? { coordinator.runningKinds() }
        self.reader = TranscriptReader()
    }

    /// 执行一次全量回填。
    public func run() {
        runStateLock.lock()
        if runInFlight {
            runStateLock.unlock()
            return
        }
        runInFlight = true
        runStateLock.unlock()
        defer {
            runStateLock.lock()
            runInFlight = false
            runStateLock.unlock()
        }

        guard let processes = processSnapshotProvider() else {
            logger?.log(.info, "store", "回填跳过：进程快照不可用")
            return
        }

        let runningKinds = runningKindsProvider()
        var records: [SessionRecord] = []
        var sessionCounts: [TerminalKind: Int] = [:]
        for kind in [TerminalKind.iterm2, .appleTerminal] where runningKinds.contains(kind) {
            guard let snapshot = snapshotProvider(kind) else {
                logger?.log(.debug, "store", "回填跳过：\(kind.displayName) 快照不可用")
                continue
            }
            sessionCounts[kind] = snapshot.sessions.count
            for session in snapshot.sessions {
                guard let process = processes.first(where: {
                    matches($0, session: session, kind: kind)
                }) else {
                    continue
                }
                records.append(makeRecord(session: session, kind: kind, process: process))
            }
        }
        let summary = [TerminalKind.iterm2, .appleTerminal]
            .map { "\($0.displayName) \(sessionCounts[$0] ?? 0) 个 session" }
            .joined(separator: "、")
        logger?.log(.info, "store", "回填完成：\(summary)，生成 \(records.count) 条记录")
        store.upsertBackfill(records)
    }

    /// 纯函数打分，便于测试边界。
    public static func score(
        name: String,
        aiTitle: String?,
        transcriptContainsPrompt: Bool,
        transcriptModTime: Date?,
        firstTimestamp: Date?,
        processStart: Date?
    ) -> Int {
        var score = 0
        let normalizedName = normalizedTitle(name)
        if let aiTitle, !aiTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let normalizedTitle = normalizedTitle(aiTitle)
            if !normalizedName.isEmpty && normalizedName == normalizedTitle {
                score += 100
            } else if !normalizedName.isEmpty,
                      normalizedName.contains(normalizedTitle) || normalizedTitle.contains(normalizedName) {
                score += 60
            }
        }
        if transcriptContainsPrompt {
            score += 50
        }
        if let transcriptModTime, let processStart,
           abs(transcriptModTime.timeIntervalSince(processStart)) <= timeProximityWindow {
            score += 20
        }
        if let firstTimestamp, let processStart,
           abs(firstTimestamp.timeIntervalSince(processStart)) <= timeProximityWindow {
            score += 10
        }
        return score
    }

    /// iTerm 名称去后缀（" — claude" 等）并去除状态符号。
    public static func normalizedTitle(_ value: String) -> String {
        var title = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffixes = [" — claude code", " - claude code", " — claude", " - claude"]
        let lowercased = title.lowercased()
        for suffix in suffixes where lowercased.hasSuffix(suffix) {
            title = String(title.dropLast(suffix.count))
            break
        }
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: "✳✻✽∗*•●○◐◓◑◒⏺⠂⠐ "))
        return title.lowercased()
    }

    /// 从 lastPrompt 取前 40 字。
    public static func promptPrefix(_ prompt: String?) -> String? {
        guard let prompt = prompt?.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty else {
            return nil
        }
        return String(prompt.prefix(promptPrefixLength))
    }

    // MARK: - 内部实现

    private func matches(_ process: ProcessInfoRecord, session: TerminalSession, kind: TerminalKind) -> Bool {
        switch kind {
        case .iterm2:
            // tty 是窗格身份的强证据，优先匹配。
            if ttyMatches(process, session: session) {
                return true
            }
            // Terminal 从 iTerm 启动时可能继承 ITERM_SESSION_ID；只有进程
            // 确实运行在 iTerm2 中（或终端类型未知）才允许按 UUID 匹配。
            let termProgram = process.termProgram?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !termProgram.isEmpty, termProgram != "iTerm.app" {
                return false
            }
            guard let processUUID = ShellQuoting.normalizedUUID(process.itermUUID),
                  let sessionUUID = ShellQuoting.normalizedUUID(session.uuid) else {
                return false
            }
            return processUUID == sessionUUID
        case .appleTerminal:
            // Terminal.app 没有 session UUID，只能按 tty 精确匹配。
            return ttyMatches(process, session: session)
        case .unknown:
            return false
        }
    }

    private func ttyMatches(_ process: ProcessInfoRecord, session: TerminalSession) -> Bool {
        guard let processTTY = ShellQuoting.normalizedTTY(process.tty),
              let sessionTTY = ShellQuoting.normalizedTTY(session.tty) else {
            return false
        }
        return processTTY == sessionTTY
    }

    private func makeRecord(session: TerminalSession, kind: TerminalKind, process: ProcessInfoRecord) -> SessionRecord {
        let now = Date()
        let cwd = process.cwd
        let tty = ShellQuoting.normalizedTTY(session.tty) ?? ShellQuoting.normalizedTTY(process.tty)
        let group = ProjectResolver.resolveGroup(cwd: cwd)
        let transcripts = cwd.map { reader.recentTranscripts(cwd: $0, limit: Self.maxRecentTranscripts) } ?? []
        // transcript 的 model 可能不含 `[1m]` 之类后缀，进程参数的模型更完整。
        let processModel = ProcessSnapshot.modelArgument(in: process.command)
        // Terminal.app 没有稳定 UUID，只有 iTerm2 记录 itermUUID。
        let itermUUID = kind == .iterm2 ? session.uuid : nil

        var best: (info: TranscriptInfo, score: Int)?
        for (index, info) in transcripts.enumerated() {
            // 全文匹配只对最近 3 个候选做，避免历史大文件拖慢回填。
            let promptPrefix = index < 3 ? Self.promptPrefix(info.lastPrompt) : nil
            let containsPrompt = promptPrefix.map {
                reader.contains($0, inTranscriptAt: info.fileURL)
            } ?? false
            let value = Self.score(
                name: session.name,
                aiTitle: info.aiTitle,
                transcriptContainsPrompt: containsPrompt,
                transcriptModTime: info.modifiedAt,
                firstTimestamp: info.firstTimestamp,
                processStart: process.startDate
            )
            if best == nil || value > best!.score {
                best = (info, value)
            }
        }

        let singleCandidateClose = transcripts.count == 1
            && process.startDate.map { abs(transcripts[0].modifiedAt.timeIntervalSince($0)) <= Self.timeProximityWindow } == true
        let shouldAdopt = (best?.score ?? 0) >= Self.adoptionThreshold || singleCandidateClose

        if shouldAdopt, let best {
            let confidence = singleCandidateClose && best.score < Self.adoptionThreshold
                ? max(0.1, Double(best.score) / 160.0)
                : min(1.0, Double(best.score) / 160.0)
            let sessionId = best.info.sessionId.flatMap { value in
                ShellQuoting.isValidSessionId(value) ? value : nil
            }
            return SessionRecord(
                id: sessionId ?? syntheticID(tty: tty, uuid: session.uuid),
                sessionId: sessionId,
                transcriptPath: best.info.path,
                itermUUID: itermUUID,
                itermSessionKey: nil,
                terminalKind: kind,
                tty: tty,
                claudePID: process.pid,
                claudeStart: process.startTime,
                cwd: cwd,
                groupKey: group?.key,
                groupTitle: group?.title,
                autoTitle: best.info.aiTitle,
                lastPrompt: best.info.lastPrompt,
                model: processModel ?? best.info.model,
                backfillConfidence: confidence,
                createdAt: now,
                openedAt: process.startDate ?? now,
                lastActivityAt: now,
                source: .backfill
            )
        }

        return SessionRecord(
            id: syntheticID(tty: tty, uuid: session.uuid),
            sessionId: nil,
            transcriptPath: nil,
            itermUUID: itermUUID,
            itermSessionKey: nil,
            terminalKind: kind,
            tty: tty,
            claudePID: process.pid,
            claudeStart: process.startTime,
            cwd: cwd,
            groupKey: group?.key,
            groupTitle: group?.title,
            autoTitle: session.name,
            lastPrompt: nil,
            model: processModel,
            backfillConfidence: 0,
            createdAt: now,
            openedAt: process.startDate ?? now,
            lastActivityAt: now,
            source: .backfill
        )
    }

    private func syntheticID(tty: String?, uuid: String?) -> String {
        if let tty {
            return "tty:" + tty
        }
        return "iterm:" + (uuid ?? "")
    }
}
