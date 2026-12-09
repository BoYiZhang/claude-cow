import Foundation

/// 终端中的一个 session。
public struct TerminalSession: Codable, Equatable, Sendable {
    /// iTerm2 的 session UUID；Terminal.app 没有稳定 UUID，为 nil。
    public var uuid: String?
    /// 统一为 `/dev/ttysNNN`。
    public var tty: String?
    public var name: String

    public init(uuid: String?, tty: String?, name: String) {
        self.uuid = uuid
        self.tty = ShellQuoting.normalizedTTY(tty)
        self.name = name
    }
}

/// 一次终端 session 快照。
public struct TerminalSnapshot: Equatable, Sendable {
    public var kind: TerminalKind
    public var sessions: [TerminalSession]
    public var capturedAt: Date

    public init(kind: TerminalKind, sessions: [TerminalSession], capturedAt: Date = Date()) {
        self.kind = kind
        self.sessions = sessions
        self.capturedAt = capturedAt
    }

    /// 解析 iTerm2 osascript 输出：每行 `uuid\ttty\tname`。
    public static func parseITermOutput(_ output: String, capturedAt: Date = Date()) -> TerminalSnapshot {
        var sessions: [TerminalSession] = []
        for line in output.split(whereSeparator: \.isNewline) {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard columns.count >= 3 else { continue }
            let uuid = String(columns[0]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !uuid.isEmpty else { continue }
            let tty = String(columns[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            let name = String(columns[2]).trimmingCharacters(in: .whitespacesAndNewlines)
            sessions.append(TerminalSession(uuid: uuid, tty: tty, name: name))
        }
        return TerminalSnapshot(kind: .iterm2, sessions: sessions, capturedAt: capturedAt)
    }

    /// 解析 Terminal.app osascript 输出：每行 `tty\tname`。
    public static func parseAppleTerminalOutput(_ output: String, capturedAt: Date = Date()) -> TerminalSnapshot {
        var sessions: [TerminalSession] = []
        for line in output.split(whereSeparator: \.isNewline) {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard columns.count >= 2 else { continue }
            let tty = String(columns[0]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let normalizedTTY = ShellQuoting.normalizedTTY(tty) else { continue }
            let name = String(columns[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            sessions.append(TerminalSession(uuid: nil, tty: normalizedTTY, name: name))
        }
        return TerminalSnapshot(kind: .appleTerminal, sessions: sessions, capturedAt: capturedAt)
    }

    /// 快照中能否找到目标会话。
    ///
    /// - iTerm2 优先按合法 UUID 匹配，没有 UUID 时再按 tty；
    /// - Terminal.app 只有 tty，忽略 UUID；
    /// - 未知终端无法判断，返回 nil。
    public func contains(uuid: String?, tty: String?) -> Bool? {
        switch kind {
        case .iterm2:
            if let normalizedUUID = ShellQuoting.normalizedUUID(uuid) {
                return sessions.contains {
                    ShellQuoting.normalizedUUID($0.uuid) == normalizedUUID
                }
            }
            if let normalizedTTY = ShellQuoting.normalizedTTY(tty) {
                return sessions.contains {
                    ShellQuoting.normalizedTTY($0.tty) == normalizedTTY
                }
            }
            return nil
        case .appleTerminal:
            guard let normalizedTTY = ShellQuoting.normalizedTTY(tty) else { return nil }
            return sessions.contains {
                ShellQuoting.normalizedTTY($0.tty) == normalizedTTY
            }
        case .unknown:
            return nil
        }
    }
}

/// 终端操作结果。
public enum TerminalActionResult: Equatable, Sendable {
    case success
    case notFound
    case permissionDenied
    case failed(String)
}

/// 把 osascript 子进程结果归一为终端操作结果。
enum AppleScriptResultClassifier {
    static func classify(_ result: ProcessRunResult) -> TerminalActionResult {
        if result.timedOut {
            return .failed("osascript timeout")
        }
        let combined = result.stdout + "\n" + result.stderr
        if result.status != 0 {
            if combined.contains("-1743")
                || combined.lowercased().contains("not authorized")
                || combined.localizedCaseInsensitiveContains("not permitted") {
                return .permissionDenied
            }
            let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failed(message.isEmpty ? "osascript exited \(result.status)" : message)
        }
        let output = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if output == "OK" || output.hasPrefix("OK") {
            return .success
        }
        if output.contains("NOT_FOUND") {
            return .notFound
        }
        return .failed(output.isEmpty ? "unexpected osascript output" : output)
    }
}
