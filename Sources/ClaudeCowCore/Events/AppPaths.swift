import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// 应用数据目录布局。
///
/// 默认 `~/Library/Application Support/ClaudeCow`；
/// 环境变量 `CLAUDECOW_APP_SUPPORT_DIR` 可覆盖（测试用）。
public struct AppPaths: Sendable {
    public let baseDirectory: URL

    public init(baseDirectory: URL? = nil) {
        if let baseDirectory {
            self.baseDirectory = baseDirectory.standardizedFileURL
        } else if let override = Self.environmentValue("CLAUDECOW_APP_SUPPORT_DIR") {
            self.baseDirectory = URL(fileURLWithPath: override, isDirectory: true).standardizedFileURL
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
            self.baseDirectory = support.appendingPathComponent("ClaudeCow", isDirectory: true)
        }
    }

    public var base: URL { baseDirectory }
    public var spool: URL { baseDirectory.appendingPathComponent("spool", isDirectory: true) }
    public var logs: URL { baseDirectory.appendingPathComponent("logs", isDirectory: true) }
    public var stateFile: URL { baseDirectory.appendingPathComponent("sessions.json") }
    public var backupStateFile: URL { baseDirectory.appendingPathComponent("sessions.json.bak") }
    public var archiveFile: URL { baseDirectory.appendingPathComponent("sessions-archive.jsonl") }
    public var preferencesFile: URL { baseDirectory.appendingPathComponent("preferences.json") }
    public var lockFile: URL { baseDirectory.appendingPathComponent("claudecow.lock") }

    /// 创建 base / spool / logs 目录并收紧权限。返回是否全部成功。
    @discardableResult
    public func ensureDirectories(createSpool: Bool = true) -> Bool {
        let manager = FileManager.default
        var ok = true
        let directories: [(URL, Int)] = createSpool
            ? [(baseDirectory, 0o700), (spool, 0o700), (logs, 0o700)]
            : [(baseDirectory, 0o700), (logs, 0o700)]
        for (url, mode) in directories {
            do {
                try manager.createDirectory(at: url, withIntermediateDirectories: true)
                try? manager.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
            } catch {
                ok = false
            }
        }
        return ok
    }

    private static func environmentValue(_ key: String) -> String? {
        guard let pointer = getenv(key) else { return nil }
        let value = String(cString: pointer).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
