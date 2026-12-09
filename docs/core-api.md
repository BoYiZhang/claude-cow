# ClaudeCowCore 公开 API

`ClaudeCowCore` 只依赖 Foundation，可供 App（AppKit/SwiftUI）直接消费。
所有类型均公开；标注 `Sendable` 的可在后台队列/任务间传递。

---

## 路径与基础模型

### `AppPaths`

```swift
public struct AppPaths: Sendable {
    public init(baseDirectory: URL? = nil)
    public let baseDirectory: URL
    public var base: URL
    public var spool: URL
    public var logs: URL
    public var stateFile: URL          // sessions.json
    public var backupStateFile: URL    // sessions.json.bak
    public var archiveFile: URL        // sessions-archive.jsonl
    public var preferencesFile: URL    // preferences.json
    public var lockFile: URL           // claudecow.lock
    @discardableResult
    public func ensureDirectories(createSpool: Bool = true) -> Bool
}
```

用法：默认指向 `~/Library/Application Support/ClaudeCow`，`CLAUDECOW_APP_SUPPORT_DIR` 可覆盖；测试传入临时目录 `AppPaths(baseDirectory: tempURL)`。

### 枚举

```swift
public enum SessionStatus: String, Codable, Sendable, CaseIterable { case active, done }
public enum CloseReason: String, Codable, Sendable, CaseIterable {
    case sessionEnd, windowClosed, processExited, manual
}
public enum RecordSource: String, Codable, Sendable, CaseIterable { case hook, backfill, resumed }
public enum LogLevel: String, Codable, Sendable, CaseIterable, Comparable {
    case debug, info, warn, error
    public var rank: Int
}
```

用法：`record.status == .active`、`LogLevel.warn > LogLevel.info`。

### `SessionRecord`

```swift
public struct SessionRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var sessionId: String?
    public var transcriptPath: String?
    public var itermUUID: String?
    public var itermSessionKey: String?
    public var terminalKind: TerminalKind       // 旧数据缺字段时解码为 .unknown
    public var tty: String?
    public var claudePID: Int32?
    public var claudeStart: String?
    public var cwd: String?
    public var groupKey: String?
    public var groupTitle: String?
    public var autoTitle: String?
    public var titleOverride: String?
    public var lastPrompt: String?
    public var backfillConfidence: Double?
    public var createdAt: Date
    public var openedAt: Date
    public var lastActivityAt: Date
    public var closedAt: Date?
    public var status: SessionStatus
    public var closeReason: CloseReason?
    public var pinned: Bool
    public var manuallyDone: Bool
    public var source: RecordSource
    public var lastEventAtMs: Int64
    public var missingTicks: Int
    public var resumeCount: Int

    public init(id: String, sessionId: String? = nil, /* 其余字段均有默认值 */ ...)

    public var displayTitle: String            // titleOverride > autoTitle > lastPrompt 首行 > cwd 目录名
    public var effectiveGroupKey: String       // groupKey ?? "dir:<cwd>" ?? "user:default"
    public var effectiveGroupTitle: String     // groupTitle ?? 由 groupKey 推导
    public var canResume: Bool                 // sessionId 非空且 transcript 文件存在
    public var isActive: Bool
}
```

用法：UI 行标题直接用 `record.displayTitle`，恢复按钮用 `record.canResume` 控制可用性。

### `HookEvent`

```swift
public enum HookEventKind: String, Codable, Sendable {
    case sessionStart = "session_start"
    case sessionEnd = "session_end"
}
public enum HookEventParseError: Error, Equatable { ... }

public struct HookEvent: Equatable, Sendable {
    public var schema: Int
    public var event: HookEventKind
    public var eventAtMs: Int64
    public var sessionId: String
    public var transcriptPath: String?
    public var cwd: String?
    public var source: String?          // startup / resume / clear / compact
    public var reason: String?
    public var termProgram: String?
    public var itermSessionId: String?  // "w2t0p0:<UUID>"
    public var itermUUID: String?
    public var tty: String?
    public var claudePID: Int32?
    public var ppid: Int32?

    public init(data: Data) throws       // 解析 spool JSON
    public init(/* 全字段显式构造，测试用 */ ...)
    public var eventDate: Date
    public static func uuid(from itermSessionKey: String?) -> String?
}
```

用法：`let event = try HookEvent(data: Data(contentsOf: spoolFile))`，随后交给 `SessionStore` 合并。

### `Preferences` / `LogEntry`

```swift
public struct Preferences: Codable, Equatable, Sendable {
    public var themePreset: String
    public var backgroundColorHex: String
    public var textColorHex: String
    public var accentColorHex: String
    public var opacity: Double
    public var fontFamily: String?
    public var fontSize: Double
    public var panelDefaultPinned: Bool
    public var closeOnOutsideClick: Bool
    public var launchAtLogin: Bool
    public var logLevel: LogLevel
    public var logRetentionDays: Int
    public var logMaxTotalSizeMB: Int
    public init(/* 全部带默认值 */ ...)
}

public struct LogEntry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let level: LogLevel
    public let subsystem: String
    public let message: String
    public init(id: UUID = UUID(), timestamp: Date = Date(), level:, subsystem:, message:)
}
```

用法：设置页绑定 `PreferencesStore.preferences` 的字段；日志页渲染 `LogEntry`。

---

## 存储与事件

### `SessionStore`

```swift
public final class SessionStore: @unchecked Sendable {
    public init(paths: AppPaths, logger: AppLogger? = nil)
    public var onChange: (() -> Void)?
    public var records: [SessionRecord]       // active 按 openedAt 倒序在前，done 按 closedAt 倒序
    public var isLoaded: Bool
    public func load()
    @discardableResult
    public func processPendingEvents() -> Int
    public func upsertBackfill(_ records: [SessionRecord])
    public func markDone(id: String, manual: Bool, reason: CloseReason? = nil)
    public func reactivate(id: String)
    public func togglePin(id: String)
    public func setTitle(id: String, title: String?)
    public func setCategory(id: String, category: String?)
    public func applyLiveness(_ results: [LivenessResult])
    public func save()
}
```

用法：启动时 `load()` + `processPendingEvents()`；UI 通过 `onChange` 刷新列表（回调在后台线程，需自行切主线程）。
所有公开方法线程安全，并在状态变化后自动落盘（`save()` 用于显式兜底）。

状态机要点：
- 新 `session_start` 插入 active；resume 刷新 `openedAt`、`resumeCount += 1` 并清 done。
- `session_end` 早于 `lastEventAtMs` 忽略；事件按 `eventAtMs` 单调去重。
- `markDone(manual: true)` 设置 `manuallyDone`，轮询不会复活；`reactivate` 恢复。
- 同 tty 的 synthetic 记录在 2 分钟内被真实会话收养，保留 `pinned/titleOverride/manuallyDone`。
- `setCategory` 写入 `groupKey = "user:<category>"`、`groupTitle = category`。

### `PreferencesStore`

```swift
public final class PreferencesStore: @unchecked Sendable {
    public init(paths: AppPaths, logger: AppLogger? = nil)
    public private(set) var preferences: Preferences
    public var onChange: ((Preferences) -> Void)?
    public func load()
    public func update(_ mutate: (inout Preferences) -> Void)
    public func update(_ newValue: Preferences)
    public func save()
}
```

用法：`store.update { $0.fontSize = 15 }`，`onChange` 同步回调新值。

### `SpoolWatcher`

```swift
public final class SpoolWatcher: @unchecked Sendable {
    public init(paths: AppPaths, store: SessionStore, logger: AppLogger? = nil)
    public func start()
    public func stop()
    public func drainNow()
}
```

用法：App 启动后 `watcher.start()`；spool 目录写入时自动 drain，启动时先全量扫描。

### `SingleInstanceLock`

```swift
public final class SingleInstanceLock: @unchecked Sendable {
    public init(path: URL)
    public convenience init(paths: AppPaths)
    public func acquire() -> Bool
    public func release()
    public var isHeld: Bool
}
```

用法：`guard lock.acquire() else { 提示后退出 }`（flock，进程退出自动释放）。

---

## 发现与回填

### `ProcessSnapshot` / `ProcessInfoRecord`

```swift
public struct ProcessInfoRecord: Equatable, Sendable {
    public var pid: Int32
    public var ppid: Int32
    public var tty: String?            // 统一为 /dev/ttysNNN
    public var startTime: String       // ps lstart 原文
    public var startDate: Date?
    public var command: String
    public var cwd: String?
    public var itermSessionId: String?
    public var itermUUID: String?
    public var isClaude: Bool
    public init(/* 全字段带默认值 */ ...)
}

public struct ProcessSnapshot: Sendable {
    public static func capture(logger: AppLogger? = nil) -> [ProcessInfoRecord]?
    public static func claudeProcesses(enrich: Bool = false, logger: AppLogger? = nil) -> [ProcessInfoRecord]?
    public static func parsePSOutput(_ output: String) -> [ProcessInfoRecord]
    public static func isClaudeCommand(_ command: String) -> Bool
    public static func parseITermSessionID(fromEnvironmentText text: String) -> String?
    public static func parseLsofCwd(_ output: String) -> String?
}
```

用法：存活检测用 `claudeProcesses()`（快）；回填用 `claudeProcesses(enrich: true)` 取 cwd 与 `ITERM_SESSION_ID`。返回 `nil` 表示 ps 失败。

### `TranscriptReader` / `TranscriptInfo`

```swift
public struct TranscriptInfo: Equatable, Sendable {
    public var path: String
    public var modifiedAt: Date
    public var aiTitle: String?
    public var lastPrompt: String?
    public var sessionId: String?
    public var firstTimestamp: Date?
    public var fileURL: URL
    public var fileName: String
    public init(path:modifiedAt:...)
}

public struct TranscriptReader: Sendable {
    public init(projectsRoot: URL? = nil, tailBytes: Int = 64 * 1024)
    public static func slug(for cwd: String) -> String
    public func projectDirectory(for cwd: String) -> URL
    public func recentTranscripts(cwd: String, limit: Int = 20) -> [TranscriptInfo]
    public func readTail(at url: URL, modifiedAt: Date? = nil) -> TranscriptInfo
    public func contains(_ needle: String, inTranscriptAt url: URL, maxBytes: Int = 4 * 1024 * 1024) -> Bool
}
```

用法：`reader.recentTranscripts(cwd: record.cwd!)` 取最近 20 个 jsonl，`readTail` 已解析 ai-title / last-prompt / 首时间戳。

### `ProjectResolver`

```swift
public struct ProjectResolver: Sendable {
    public struct Group: Equatable, Sendable {
        public var key: String    // "git:/path" 或 "dir:/path"
        public var title: String
    }
    public init()
    public static func resolveGroup(cwd: String?) -> Group?
    public static func gitRoot(for cwd: String) -> String?
}
```

用法：`ProjectResolver.resolveGroup(cwd: record.cwd)` 得到分组键与标题；git 失败自动回退 cwd。

### `BackfillService`

```swift
public final class BackfillService: @unchecked Sendable {
    public static let adoptionThreshold = 60
    public static let timeProximityWindow: TimeInterval = 300
    public static let promptPrefixLength = 40
    public static let maxRecentTranscripts = 20

    public init(paths: AppPaths, store: SessionStore, logger: AppLogger? = nil)
    public func run()
    public static func score(name: String, aiTitle: String?, transcriptContainsPrompt: Bool,
                             transcriptModTime: Date?, firstTimestamp: Date?,
                             processStart: Date?) -> Int
    public static func normalizedTitle(_ value: String) -> String
    public static func promptPrefix(_ prompt: String?) -> String?
}
```

用法：启动/每 60 秒对账时调用 `run()`；结果通过 `store.upsertBackfill` 去重合并，低置信固定为 `tty:/dev/ttysNNN` synthetic。

---

## 存活检测

### `LivenessResult`

```swift
public struct LivenessResult: Equatable, Sendable {
    public var recordId: String
    public var snapshotAvailable: Bool       // 记录所属终端的快照是否可用
    public var sessionFound: Bool?           // 快照中能否找到该会话
    public var processRunning: Bool?
    public init(recordId:snapshotAvailable:sessionFound:processRunning:)
}
```

用法：`store.applyLiveness([...])`；未知终端只按进程判断；已知终端快照不可用（终端未运行或快照失败）时保持活跃。

### `LivenessMonitor`

```swift
public final class LivenessMonitor: @unchecked Sendable {
    public init(paths: AppPaths, store: SessionStore, logger: AppLogger? = nil,
                intervalProvider: (() -> TimeInterval)? = nil,
                snapshotProvider: ((TerminalKind) -> TerminalSnapshot?)? = nil,
                runningKindsProvider: (() -> Set<TerminalKind>)? = nil,
                processSnapshotProvider: (() -> [ProcessInfoRecord]?)? = nil)
    public var intervalProvider: () -> TimeInterval
    public var snapshotProvider: (TerminalKind) -> TerminalSnapshot?
    public var runningKindsProvider: () -> Set<TerminalKind>
    public var processSnapshotProvider: () -> [ProcessInfoRecord]?
    public func start()
    public func stop()
    public func pollNow()
}
```

用法：面板展开时 `intervalProvider = { 3 }`，仅气泡 `{ 10 }`，失活 `{ 15 }`；`start()` 后按返回值自适应调度。
规则：只对「运行中且存在活跃会话」的终端取快照，每轮每个终端最多一次；未知终端只按 `claude` 进程判断；已知终端快照不可用时保持活跃；快照连续 2 次缺失 → `windowClosed`；claude 进程连续 2 次不存在 → `processExited`；pid 结合 lstart 防复用；手动完成不轮询。

---

## 终端控制

### `TerminalKind`

```swift
public enum TerminalKind: String, Codable, Sendable, CaseIterable {
    case iterm2, appleTerminal, unknown
    public init?(termProgram: String?)       // iTerm.app / Apple_Terminal，其他返回 nil
    public var bundleIdentifier: String?
    public var displayName: String
    public var supported: Bool               // != .unknown
}
```

用法：Hook 的 `TERM_PROGRAM` 映射为 `iterm2` / `appleTerminal`，其他或缺失为 `unknown`；`supported` 决定是否可用 AppleScript 探测与聚焦。

### `ITermController`

```swift
public final class ITermController: @unchecked Sendable {
    public init(logger: AppLogger? = nil,
                osascriptPath: String = "/usr/bin/osascript",
                timeout: TimeInterval = 3,
                resumeTimeout: TimeInterval = 8)
    public func snapshot() -> TerminalSnapshot?              // 不可用返回 nil
    public func focus(uuid: String?, tty: String?) -> TerminalActionResult
    public func resume(cwd: String, sessionId: String, model: String? = nil) -> TerminalActionResult
}
```

用法：聚焦 `focus(uuid: record.itermUUID, tty: record.tty)`；恢复 `resume(cwd:sessionId:model:)`。
`resume` 在 Swift 侧用 `ResumeCommandBuilder` 生成 shell 命令，只向 AppleScript 传 argv item 1；会校验 UUID（`^[0-9a-fA-F-]{36}$`）并做 3 秒行锁防双击；TCC 拒绝返回 `.permissionDenied`。

### `AppleTerminalController`

```swift
public final class AppleTerminalController: @unchecked Sendable {
    public init(logger: AppLogger? = nil,
                osascriptPath: String = "/usr/bin/osascript",
                timeout: TimeInterval = 3,
                resumeTimeout: TimeInterval = 8)
    public func snapshot() -> TerminalSnapshot?
    public func focus(tty: String?) -> TerminalActionResult
    public func resume(cwd: String, sessionId: String, model: String? = nil) -> TerminalActionResult
}
```

用法：与 `ITermController` 对称；Terminal.app 没有 session UUID，只按 tty 聚焦，恢复在 Terminal.app 新窗口执行 `do script`。

### `TerminalAppDetector`

```swift
public struct TerminalAppDetector: Sendable {
    public static func runningKinds(from processes: [ProcessInfoRecord]) -> Set<TerminalKind>
    public static func runningKinds(logger: AppLogger? = nil) -> Set<TerminalKind>
}
```

用法：从 `ps` 进程快照识别运行中的 iTerm2 / Terminal.app；未运行的终端不调用 AppleScript。

### `TerminalCoordinator`

```swift
public final class TerminalCoordinator: @unchecked Sendable {
    public init(iterm: ITermController? = nil,
                appleTerminal: AppleTerminalController? = nil,
                logger: AppLogger? = nil,
                runningKindsProvider: (() -> Set<TerminalKind>)? = nil)
    public func runningKinds() -> Set<TerminalKind>
    public func snapshot(for kind: TerminalKind) -> TerminalSnapshot?
    public func focus(record: SessionRecord) -> TerminalActionResult
    public func resume(record: SessionRecord, model: String?) -> TerminalActionResult
    public func resumeKind(for record: SessionRecord) -> TerminalKind
}
```

用法：按 `record.terminalKind` 分发；已知终端未运行时聚焦直接返回 `.notFound`，不启动终端；恢复允许启动目标终端；未知终端优先使用运行中的 iTerm2，其次 Terminal.app。

### `ResumeCommandBuilder`

```swift
public enum ResumeCommandBuilder {
    public static func shellCommand(cwd: String, sessionId: String, model: String?) -> String
}
```

用法：生成 `cd <cwd> && [模型环境变量] claude --resume <sessionId> [--model <model>]`，所有值经 shell 单引号转义。

### 终端快照类型

```swift
public struct TerminalSession: Codable, Equatable, Sendable {
    public var uuid: String?                 // Terminal.app 为 nil
    public var tty: String?
    public var name: String
    public init(uuid:tty:name:)
}
public struct TerminalSnapshot: Equatable, Sendable {
    public var kind: TerminalKind
    public var sessions: [TerminalSession]
    public var capturedAt: Date
    public init(kind:sessions:capturedAt:)
    public static func parseITermOutput(_ output: String, capturedAt: Date = Date()) -> TerminalSnapshot
    public static func parseAppleTerminalOutput(_ output: String, capturedAt: Date = Date()) -> TerminalSnapshot
    public func contains(uuid: String?, tty: String?) -> Bool?
}
public enum TerminalActionResult: Equatable, Sendable {
    case success, notFound, permissionDenied
    case failed(String)
}
```

用法：iTerm2 优先按 UUID、其次 tty 匹配；Terminal.app 只按 tty；`unknown` 无法判断返回 nil。`.success == result` 用于判断聚焦/恢复成功。

### `ShellQuoting` / 脚本构建

```swift
public enum ShellQuoting {
    public static func shellQuote(_ value: String) -> String
    public static func appleScriptStringLiteral(_ value: String) -> String
    public static func isValidSessionId(_ value: String) -> Bool
    public static func normalizedUUID(_ value: String?) -> String?
    public static func normalizedTTY(_ value: String?) -> String?
}
public enum ITermScriptBuilder {
    public static func snapshotScript() -> String
    public static func focusScript() -> String
    public static func resumeScript() -> String
}
public enum AppleTerminalScriptBuilder {
    public static func snapshotScript() -> String
    public static func focusScript() -> String
    public static func resumeScript() -> String
}
```

用法：脚本统一通过 argv 传参；`resumeScript` 内部使用 `quoted form of`，无需调用方拼接用户输入。

---

## 日志

### `AppLogger`

```swift
public final class AppLogger: @unchecked Sendable {
    public struct Configuration: Equatable, Sendable {
        public var retentionDays: Int        // 默认 7
        public var maxTotalSizeMB: Int       // 默认 1024
        public var minimumLevel: LogLevel    // 默认 .info
        public init(retentionDays:maxTotalSizeMB:minimumLevel:)
    }
    public init(paths: AppPaths)
    public var configuration: Configuration
    public func configure(_ configuration: Configuration)
    public func configure(retentionDays:maxTotalSizeMB:minimumLevel:)
    public func log(_ level: LogLevel, _ subsystem: String, _ message: String)
    public func log(level: LogLevel, subsystem: String, message: String)
    public func debug(_ subsystem: String, _ message: String)
    public func info(_ subsystem: String, _ message: String)
    public func warn(_ subsystem: String, _ message: String)
    public func error(_ subsystem: String, _ message: String)
    public var stream: AsyncStream<LogEntry>
    public var recentEntries: [LogEntry]
    public func clearInMemory()
    public func rotateNow()
}
```

用法：`logger.log(.info, "store", "…")`；日志页 `for await entry in logger.stream` 实时追加，`recentEntries` 首次填充。
单文件 `logs/claudecow-YYYY-MM-DD.log`；内存环形缓冲 5000 条；不要记录 prompt 原文或文件内容。

### `LogRotator`

```swift
public struct LogRotator: Sendable {
    public init(retentionDays: Int = 7, maxTotalSizeMB: Int = 1024, now: Date = Date())
    @discardableResult
    public func rotate(in directory: URL) -> [URL]
    public static func fileDate(fromFileName name: String) -> Date?
    public static func isLogFile(_ name: String) -> Bool
}
```

用法：`LogRotator(...).rotate(in: paths.logs)`；保留天数与目录总大小同时生效，从最旧文件开始删。

### 子进程支撑

```swift
public struct ProcessRunResult: Equatable, Sendable {
    public var status: Int32
    public var stdout: String
    public var stderr: String
    public var timedOut: Bool
    public var succeeded: Bool
}
public enum ProcessRunner {
    @discardableResult
    public static func run(_ executable: String, arguments: [String],
                           timeout: TimeInterval = 5,
                           environment: [String: String]? = nil,
                           standardInput: Data? = nil) -> ProcessRunResult
}
```

用法：`ProcessRunner.run("/usr/bin/osascript", arguments: [...], timeout: 3)`，超时自动 terminate/SIGKILL。

---

## 测试

测试位于 `Tests/ClaudeCowCoreTests`，使用 Swift Testing（`import Testing`）。

当前机器仅安装 Command Line Tools，未随附 XCTest；且 CLT 的 `Testing.framework` 不在
SwiftPM 默认的编译/链接搜索路径内，因此**裸跑 `swift test` 会因 `no such module 'Testing'` 失败**，
这不是代码问题。可复现的测试命令：

```bash
DYLD_FRAMEWORK_PATH=/Library/Developer/CommandLineTools/Library/Developer/Frameworks \
DYLD_LIBRARY_PATH=/Library/Developer/CommandLineTools/Library/Developer/usr/lib \
swift test -Xswiftc -F -Xswiftc /Library/Developer/CommandLineTools/Library/Developer/Frameworks
```

覆盖：合并状态机（乱序 SessionEnd、手动完成不复活、synthetic 收养、去重）、持久化损坏恢复与 done 归档、
slug 映射与 transcript 尾部解析、Shell/AppleScript 转义与 UUID 校验、回填打分边界、日志轮转、单实例锁。
