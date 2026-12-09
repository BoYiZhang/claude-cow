import Foundation

/// 会话生命周期状态。
public enum SessionStatus: String, Codable, Sendable, CaseIterable {
    case active
    case done
}

/// 会话结束原因。
public enum CloseReason: String, Codable, Sendable, CaseIterable {
    case sessionEnd
    case windowClosed
    case processExited
    case manual
    /// 同一 iTerm 窗格被新会话接管，旧会话转完成。
    case replaced
}

/// 记录来源：Hook 事件、首次回填、resume 产生。
public enum RecordSource: String, Codable, Sendable, CaseIterable {
    case hook
    case backfill
    case resumed
}

/// 日志级别，级别越高的值越大。
public enum LogLevel: String, Codable, Sendable, CaseIterable, Comparable {
    case debug
    case info
    case warn
    case error

    public var rank: Int {
        switch self {
        case .debug: return 0
        case .info: return 1
        case .warn: return 2
        case .error: return 3
        }
    }

    public static func < (lhs: LogLevel, rhs: LogLevel) -> Bool {
        lhs.rank < rhs.rank
    }
}
