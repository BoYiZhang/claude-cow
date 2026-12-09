import Foundation

/// 一条 Claude Code 会话记录。
///
/// 主键为 `id`：真实会话使用 sessionId，回填兜底使用 `tty:/dev/ttysNNN`。
public struct SessionRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var sessionId: String?
    public var transcriptPath: String?
    public var itermUUID: String?
    public var itermSessionKey: String?
    /// 持久化用的终端原始值；旧数据缺字段时为 nil，对外统一按 unknown 处理。
    private var terminalKindRaw: String?
    /// 会话所属终端。
    public var terminalKind: TerminalKind {
        get { terminalKindRaw.flatMap(TerminalKind.init(rawValue:)) ?? .unknown }
        set { terminalKindRaw = newValue.rawValue }
    }
    public var tty: String?
    public var claudePID: Int32?
    public var claudeStart: String?
    public var cwd: String?
    public var groupKey: String?
    public var groupTitle: String?
    public var autoTitle: String?
    public var titleOverride: String?
    public var lastPrompt: String?
    public var model: String?
    public var backfillConfidence: Double?
    public var createdAt: Date
    public var openedAt: Date
    public var lastActivityAt: Date
    public var closedAt: Date?
    public var status: SessionStatus
    public var closeReason: CloseReason?
    /// 最近一次收到 SessionEnd 的时间，用于展示；不改变窗口仍存在时的活跃状态。
    public var sessionEndedAt: Date?
    public var pinned: Bool
    public var manuallyDone: Bool
    public var source: RecordSource
    public var lastEventAtMs: Int64
    public var missingTicks: Int
    public var resumeCount: Int

    private enum CodingKeys: String, CodingKey {
        case id
        case sessionId
        case transcriptPath
        case itermUUID
        case itermSessionKey
        case terminalKindRaw = "terminalKind"
        case tty
        case claudePID
        case claudeStart
        case cwd
        case groupKey
        case groupTitle
        case autoTitle
        case titleOverride
        case lastPrompt
        case model
        case backfillConfidence
        case createdAt
        case openedAt
        case lastActivityAt
        case closedAt
        case status
        case closeReason
        case sessionEndedAt
        case pinned
        case manuallyDone
        case source
        case lastEventAtMs
        case missingTicks
        case resumeCount
    }

    public init(
        id: String,
        sessionId: String? = nil,
        transcriptPath: String? = nil,
        itermUUID: String? = nil,
        itermSessionKey: String? = nil,
        terminalKind: TerminalKind = .unknown,
        tty: String? = nil,
        claudePID: Int32? = nil,
        claudeStart: String? = nil,
        cwd: String? = nil,
        groupKey: String? = nil,
        groupTitle: String? = nil,
        autoTitle: String? = nil,
        titleOverride: String? = nil,
        lastPrompt: String? = nil,
        model: String? = nil,
        backfillConfidence: Double? = nil,
        createdAt: Date = Date(),
        openedAt: Date? = nil,
        lastActivityAt: Date? = nil,
        closedAt: Date? = nil,
        status: SessionStatus = .active,
        closeReason: CloseReason? = nil,
        sessionEndedAt: Date? = nil,
        pinned: Bool = false,
        manuallyDone: Bool = false,
        source: RecordSource = .hook,
        lastEventAtMs: Int64 = 0,
        missingTicks: Int = 0,
        resumeCount: Int = 0
    ) {
        self.id = id
        self.sessionId = sessionId
        self.transcriptPath = transcriptPath
        self.itermUUID = itermUUID
        self.itermSessionKey = itermSessionKey
        self.terminalKindRaw = terminalKind.rawValue
        self.tty = tty
        self.claudePID = claudePID
        self.claudeStart = claudeStart
        self.cwd = cwd
        self.groupKey = groupKey
        self.groupTitle = groupTitle
        self.autoTitle = autoTitle
        self.titleOverride = titleOverride
        self.lastPrompt = lastPrompt
        self.model = model
        self.backfillConfidence = backfillConfidence
        self.createdAt = createdAt
        self.openedAt = openedAt ?? createdAt
        self.lastActivityAt = lastActivityAt ?? openedAt ?? createdAt
        self.closedAt = closedAt
        self.status = status
        self.closeReason = closeReason
        self.sessionEndedAt = sessionEndedAt
        self.pinned = pinned
        self.manuallyDone = manuallyDone
        self.source = source
        self.lastEventAtMs = lastEventAtMs
        self.missingTicks = missingTicks
        self.resumeCount = resumeCount
    }

    // MARK: - 派生属性

    /// 是否携带显式终端类型；旧数据缺字段时为 false。
    public var hasExplicitTerminalKind: Bool {
        terminalKindRaw != nil
    }

    /// 旧数据推断：缺少显式类型时，按 iTerm 身份补为 `.iterm2`。
    public mutating func inferTerminalKindIfMissing() {
        guard terminalKindRaw == nil else { return }
        if itermUUID != nil || itermSessionKey != nil {
            terminalKindRaw = TerminalKind.iterm2.rawValue
        }
    }

    /// 展示标题：titleOverride > autoTitle > lastPrompt 首行 > cwd 目录名。
    public var displayTitle: String {
        if let value = Self.nonEmpty(titleOverride) {
            return value
        }
        if let value = Self.nonEmpty(autoTitle) {
            return value
        }
        if let prompt = lastPrompt {
            for line in prompt.split(whereSeparator: \.isNewline) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }
        if let cwd = Self.nonEmpty(cwd) {
            let name = URL(fileURLWithPath: cwd).lastPathComponent
            if !name.isEmpty {
                return name
            }
            return cwd
        }
        return id
    }

    /// 有效分组键：优先显式 groupKey，其次由 cwd 推导。
    public var effectiveGroupKey: String {
        if let value = Self.nonEmpty(groupKey) {
            return value
        }
        if let cwd = Self.nonEmpty(cwd) {
            return "dir:" + cwd
        }
        return "user:default"
    }

    /// 有效分组标题：优先显式 groupTitle，其次从分组键推导目录名。
    public var effectiveGroupTitle: String {
        if let value = Self.nonEmpty(groupTitle) {
            return value
        }
        let key = effectiveGroupKey
        if key.hasPrefix("git:") || key.hasPrefix("dir:") {
            let path = String(key.dropFirst(4))
            let name = URL(fileURLWithPath: path).lastPathComponent
            if !name.isEmpty {
                return name
            }
            return path
        }
        if key.hasPrefix("user:") {
            let value = String(key.dropFirst(5))
            return value.isEmpty ? displayTitle : value
        }
        return key
    }

    /// 可恢复：sessionId 非空且 transcript 文件存在。
    public var canResume: Bool {
        guard let sessionId = Self.nonEmpty(sessionId),
              let transcriptPath = Self.nonEmpty(transcriptPath) else {
            return false
        }
        return !sessionId.isEmpty && FileManager.default.fileExists(atPath: transcriptPath)
    }

    public var isActive: Bool {
        status == .active
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
