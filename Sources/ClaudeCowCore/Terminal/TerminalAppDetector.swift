import Foundation

/// 从进程快照识别当前运行中的受支持终端。
///
/// 未运行的终端不应被 AppleScript 探测，避免 osascript 顺带启动应用。
public struct TerminalAppDetector: Sendable {
    public init() {}

    /// 从进程列表识别运行中的终端类型。
    ///
    /// 只看命令行第一个 token（argv[0]）的可执行文件名，避免把参数里的
    /// `Terminal.app/...` 路径误判为运行中的终端。
    public static func runningKinds(from processes: [ProcessInfoRecord]) -> Set<TerminalKind> {
        var kinds: Set<TerminalKind> = []
        for process in processes {
            guard let executable = firstToken(of: process.command) else { continue }
            switch (executable as NSString).lastPathComponent {
            case "iTerm2":
                kinds.insert(.iterm2)
            case "Terminal":
                kinds.insert(.appleTerminal)
            default:
                break
            }
        }
        return kinds
    }

    /// 抓取一次进程快照并识别运行中的终端；快照失败返回空集合。
    public static func runningKinds(logger: AppLogger? = nil) -> Set<TerminalKind> {
        guard let processes = ProcessSnapshot.capture(logger: logger) else {
            return []
        }
        return runningKinds(from: processes)
    }

    private static func firstToken(of command: String) -> String? {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.split(
            whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }
        ).first.map(String.init)
    }
}
