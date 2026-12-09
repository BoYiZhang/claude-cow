import Foundation

/// Shell / AppleScript 转义与标识符校验。
public enum ShellQuoting {
    /// POSIX shell 单引号转义（用于 `cd` / `claude --resume` 参数）。
    public static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// AppleScript 字符串字面量（含外层引号）。
    public static func appleScriptStringLiteral(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    /// Claude Code 的 sessionId 形如 UUID（36 位十六进制与连字符）。
    public static func isValidSessionId(_ value: String) -> Bool {
        guard value.count == 36 else { return false }
        return value.range(of: "^[0-9a-fA-F-]{36}$", options: .regularExpression) != nil
    }

    /// 校验并统一大写 iTerm UUID（格式与 sessionId 相同）。
    public static func normalizedUUID(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidSessionId(trimmed) else { return nil }
        return trimmed.uppercased()
    }

    /// 统一 tty 形式为 `/dev/ttysNNN`；无效值返回 nil。
    public static func normalizedTTY(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed == "??" || trimmed == "?" || trimmed == "-" {
            return nil
        }
        if trimmed.hasPrefix("/dev/") {
            return trimmed
        }
        if trimmed.hasPrefix("/") {
            return trimmed
        }
        if trimmed.hasPrefix("tty") {
            return "/dev/" + trimmed
        }
        return nil
    }
}
