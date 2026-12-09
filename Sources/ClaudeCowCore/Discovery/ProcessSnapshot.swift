import Foundation

/// 进程快照中的一条记录。
public struct ProcessInfoRecord: Equatable, Sendable {
    public var pid: Int32
    public var ppid: Int32
    /// 统一为 `/dev/ttysNNN`；`??` / `?` 为 nil。
    public var tty: String?
    public var startTime: String
    public var startDate: Date?
    public var command: String
    public var cwd: String?
    public var itermSessionId: String?
    public var itermUUID: String?
    /// 进程环境中的 `TERM_PROGRAM`，用于区分 iTerm 身份是否真实。
    public var termProgram: String?
    public var isClaude: Bool

    public init(
        pid: Int32,
        ppid: Int32 = 0,
        tty: String? = nil,
        startTime: String = "",
        startDate: Date? = nil,
        command: String = "",
        cwd: String? = nil,
        itermSessionId: String? = nil,
        itermUUID: String? = nil,
        termProgram: String? = nil,
        isClaude: Bool = false
    ) {
        self.pid = pid
        self.ppid = ppid
        self.tty = tty
        self.startTime = startTime
        self.startDate = startDate
        self.command = command
        self.cwd = cwd
        self.itermSessionId = itermSessionId
        self.itermUUID = itermUUID ?? HookEvent.uuid(from: itermSessionId)
        self.termProgram = termProgram
        self.isClaude = isClaude
    }
}

/// 进程快照：识别 claude 进程并解析 cwd / ITERM_SESSION_ID。
public struct ProcessSnapshot: Sendable {
    public init() {}

    private static let lstartFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        return formatter
    }()

    /// 全量进程快照；`ps` 失败返回 nil。
    public static func capture(logger: AppLogger? = nil) -> [ProcessInfoRecord]? {
        // 强制 C locale：lstart 会随系统语言本地化（如中文「三 12月/ 9 …」），
        // 导致日期解析失败，进而影响回填打分与 PID 复用判断。
        let result = ProcessRunner.run(
            "/bin/ps",
            arguments: ["-axo", "pid=,ppid=,tty=,lstart=,command="],
            timeout: 5,
            environment: [
                "LC_ALL": "C",
                "LANG": "C",
                "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            ]
        )
        guard result.succeeded else {
            logger?.log(.warn, "liveness", "ps 失败: \(result.stderr)")
            return nil
        }
        return parsePSOutput(result.stdout)
    }

    /// claude 进程列表；`ps` 失败返回 nil。
    ///
    /// - Parameter enrich: 为 true 时额外用 lsof 取 cwd、`ps eww` 取 ITERM_SESSION_ID（回填用）。
    public static func claudeProcesses(enrich: Bool = false, logger: AppLogger? = nil) -> [ProcessInfoRecord]? {
        guard let all = capture(logger: logger) else { return nil }
        var claude = all.filter(\.isClaude)
        if enrich {
            claude = claude.map { enrichProcess($0, logger: logger) }
        }
        return claude
    }

    /// 解析 `ps -axo pid=,ppid=,tty=,lstart=,command=` 输出。
    public static func parsePSOutput(_ output: String) -> [ProcessInfoRecord] {
        var records: [ProcessInfoRecord] = []
        for line in output.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            // 最多切 8 段：pid ppid tty lstart(5 段) command(剩余)
            let columns = trimmed.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: true)
            guard columns.count >= 9 else { continue }
            guard let pid = Int32(columns[0]) else { continue }
            let ppid = Int32(columns[1]) ?? 0
            let tty = String(columns[2])
            let startTime = columns[3..<8].joined(separator: " ")
            let command = String(columns[8])
            records.append(
                ProcessInfoRecord(
                    pid: pid,
                    ppid: ppid,
                    tty: ShellQuoting.normalizedTTY(tty),
                    startTime: startTime,
                    startDate: lstartFormatter.date(from: startTime),
                    command: command,
                    isClaude: isClaudeCommand(command)
                )
            )
        }
        return records
    }

    /// 首 token 为 `claude`，或路径包含 `/claude/versions/`。
    public static func isClaudeCommand(_ command: String) -> Bool {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if trimmed.contains("claude/versions/") {
            return true
        }
        let firstToken = trimmed.split(separator: " ", maxSplits: 1).first.map(String.init) ?? trimmed
        let base = (firstToken as NSString).lastPathComponent
        return base == "claude"
    }

    /// 从命令行中解析 `--model` 的值。
    ///
    /// 同时支持 `--model <value>` 与 `--model=<value>`；值两侧的单/双引号会被去除。
    /// transcript 里记录的 model 可能丢掉 `[1m]` 之类的后缀，因此恢复会话时优先使用进程参数。
    public static func modelArgument(in command: String) -> String? {
        let tokens = commandTokens(command)
        for (index, token) in tokens.enumerated() {
            if token == "--model" {
                guard index + 1 < tokens.count else { return nil }
                let value = unquote(tokens[index + 1]).trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }
            if token.hasPrefix("--model=") {
                let value = unquote(String(token.dropFirst("--model=".count)))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    /// 按 shell 习惯切分命令行，引号内的空白不拆开，并去掉成对引号。
    private static func commandTokens(_ command: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var quote: Character?
        var hasContent = false
        for character in command {
            if let activeQuote = quote {
                if character == activeQuote {
                    quote = nil
                } else {
                    current.append(character)
                }
            } else if character == "\"" || character == "'" {
                quote = character
                hasContent = true
            } else if character == " " || character == "\t" || character == "\n" {
                if hasContent {
                    tokens.append(current)
                    current = ""
                    hasContent = false
                }
            } else {
                current.append(character)
                hasContent = true
            }
        }
        if hasContent {
            tokens.append(current)
        }
        return tokens
    }

    private static func unquote(_ value: String) -> String {
        guard value.count >= 2 else { return value }
        if (value.hasPrefix("\"") && value.hasSuffix("\""))
            || (value.hasPrefix("'") && value.hasSuffix("'")) {
            return String(value.dropFirst().dropLast())
        }
        return value
    }

    /// 解析 `ps eww` 输出中的 ITERM_SESSION_ID 值。
    public static func parseITermSessionID(fromEnvironmentText text: String) -> String? {
        for token in text.components(separatedBy: .whitespacesAndNewlines) {
            if token.hasPrefix("ITERM_SESSION_ID=") {
                let value = String(token.dropFirst("ITERM_SESSION_ID=".count))
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    /// 解析 `ps eww` 输出中的 TERM_PROGRAM 值。
    public static func parseTermProgram(fromEnvironmentText text: String) -> String? {
        for token in text.components(separatedBy: .whitespacesAndNewlines) {
            if token.hasPrefix("TERM_PROGRAM=") {
                let value = String(token.dropFirst("TERM_PROGRAM=".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    /// 解析 `lsof -a -p PID -d cwd -Fn` 输出中的路径。
    public static func parseLsofCwd(_ output: String) -> String? {
        for line in output.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("n") {
                let path = String(line.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
                if !path.isEmpty { return path }
            }
        }
        return nil
    }

    private static func enrichProcess(_ record: ProcessInfoRecord, logger: AppLogger?) -> ProcessInfoRecord {
        var enriched = record
        let lsof = ProcessRunner.run(
            "/usr/sbin/lsof",
            arguments: ["-a", "-p", "\(record.pid)", "-d", "cwd", "-Fn"],
            timeout: 2
        )
        if lsof.succeeded, let cwd = parseLsofCwd(lsof.stdout) {
            enriched.cwd = cwd
        }

        let environmentResult = ProcessRunner.run(
            "/bin/ps",
            arguments: ["eww", "-p", "\(record.pid)"],
            timeout: 2
        )
        if environmentResult.succeeded,
           let sessionId = parseITermSessionID(fromEnvironmentText: environmentResult.stdout) {
            enriched.itermSessionId = sessionId
            enriched.itermUUID = HookEvent.uuid(from: sessionId)
        }
        if environmentResult.succeeded {
            enriched.termProgram = parseTermProgram(fromEnvironmentText: environmentResult.stdout)
        }
        return enriched
    }
}
