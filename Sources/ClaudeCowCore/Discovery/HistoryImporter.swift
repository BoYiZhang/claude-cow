import Foundation

/// 历史对话导入：把 `~/.claude/projects` 下最近若干天的 transcript 补成已完成记录。
///
/// 只读 transcript 尾部；已由 Hook 跟踪的活跃会话会被跳过，避免把正在运行的会话误标为完成。
public final class HistoryImporter: @unchecked Sendable {
    private let store: SessionStore
    private let logger: AppLogger?
    private let reader: TranscriptReader

    public init(
        paths: AppPaths,
        store: SessionStore,
        logger: AppLogger? = nil,
        reader: TranscriptReader = TranscriptReader()
    ) {
        self.store = store
        self.logger = logger
        self.reader = reader
    }

    /// 扫描并导入一次历史对话。
    public func run(days: Int = 7) {
        let conversations = reader.recentConversations(days: days)
        let activeSessionIds = Set(
            store.records
                .filter { $0.status == .active }
                .flatMap { [$0.sessionId, $0.id].compactMap { $0 } }
        )

        var records: [SessionRecord] = []
        for info in conversations {
            guard let rawSessionId = info.sessionId?.trimmingCharacters(in: .whitespacesAndNewlines),
                  ShellQuoting.isValidSessionId(rawSessionId),
                  !activeSessionIds.contains(rawSessionId) else {
                continue
            }

            let createdAt = info.firstTimestamp ?? info.modifiedAt
            let group = ProjectResolver.resolveGroup(cwd: info.cwd)
            records.append(
                SessionRecord(
                    id: rawSessionId,
                    sessionId: rawSessionId,
                    transcriptPath: info.path,
                    terminalKind: .unknown,
                    cwd: info.cwd,
                    groupKey: group?.key,
                    groupTitle: group?.title,
                    autoTitle: info.aiTitle,
                    lastPrompt: info.lastPrompt,
                    model: info.model,
                    createdAt: createdAt,
                    openedAt: createdAt,
                    lastActivityAt: info.modifiedAt,
                    closedAt: info.modifiedAt,
                    status: .done,
                    closeReason: .sessionEnd,
                    source: .backfill,
                    lastEventAtMs: Int64(info.modifiedAt.timeIntervalSince1970 * 1000)
                )
            )
        }

        store.upsertHistorical(records)
        logger?.log(.info, "store", "历史导入：扫描 \(conversations.count)，导入 \(records.count)")
    }
}
