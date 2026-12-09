import Foundation

/// 会话所属的终端类型。
///
/// 由 Hook 事件中的 `TERM_PROGRAM` 自动映射，无需用户配置。
public enum TerminalKind: String, Codable, Sendable, CaseIterable {
    /// iTerm2。
    case iterm2
    /// macOS 自带 Terminal.app。
    case appleTerminal
    /// 未适配的终端（Warp、VS Code 等），只能按进程存活判断。
    case unknown

    /// 按 `TERM_PROGRAM` 映射终端类型；缺失或不认识的值返回 nil。
    public init?(termProgram: String?) {
        guard let value = termProgram?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else {
            return nil
        }
        switch value.lowercased() {
        case "iterm.app":
            self = .iterm2
        case "apple_terminal":
            self = .appleTerminal
        default:
            return nil
        }
    }

    /// 终端 App 的 bundle identifier；未知终端为 nil。
    public var bundleIdentifier: String? {
        switch self {
        case .iterm2: return "com.googlecode.iterm2"
        case .appleTerminal: return "com.apple.Terminal"
        case .unknown: return nil
        }
    }

    /// 展示名称。
    public var displayName: String {
        switch self {
        case .iterm2: return "iTerm2"
        case .appleTerminal: return "Terminal"
        case .unknown: return "未知终端"
        }
    }

    /// 是否为已适配终端（可用 AppleScript 探测与聚焦）。
    public var supported: Bool {
        self != .unknown
    }
}
