import ClaudeCowCore
import Foundation

struct HookStatus {
    var settingsConfigured: Bool
    var scriptInstalled: Bool

    var installed: Bool { settingsConfigured && scriptInstalled }
}

struct HookInstallResult {
    var succeeded: Bool
    var installed: Bool
    var message: String
}

/// 检查 / 安装 Claude Code 的 SessionStart、SessionEnd Hook。
///
/// 安装动作只在用户显式点击菜单时调用；资源来自 `Bundle.main.resourceURL`。
struct HookStatusService {
    static let hookMarker = "claude-cow-hook.py"

    private let logger: AppLogger?

    init(logger: AppLogger? = nil) {
        self.logger = logger
    }

    private var configDirectory: URL {
        if let override = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"],
           !override.isEmpty {
            return URL(
                fileURLWithPath: (override as NSString).expandingTildeInPath,
                isDirectory: true
            )
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude", isDirectory: true)
    }

    private var settingsURL: URL {
        configDirectory.appendingPathComponent("settings.json")
    }

    private var installedHookURL: URL {
        configDirectory.appendingPathComponent("hooks/claude-cow-hook.py")
    }

    func status() -> HookStatus {
        HookStatus(
            settingsConfigured: settingsContainsHook(),
            scriptInstalled: FileManager.default.fileExists(atPath: installedHookURL.path)
        )
    }

    func installOrRepair() -> HookInstallResult {
        guard let resourceURL = Bundle.main.resourceURL else {
            return failure("无法定位 App 资源目录。")
        }
        let hookSource = resourceURL.appendingPathComponent("claude-cow-hook.py")
        let managerSource = resourceURL.appendingPathComponent("hook_manager.py")
        let fileManager = FileManager.default

        guard fileManager.fileExists(atPath: hookSource.path),
              fileManager.fileExists(atPath: managerSource.path) else {
            return failure("缺少 Hook 资源文件（claude-cow-hook.py / hook_manager.py），请重新构建 App。")
        }

        do {
            try fileManager.createDirectory(
                at: installedHookURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try Data(contentsOf: hookSource)
            try data.write(to: installedHookURL, options: .atomic)
            try? fileManager.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: installedHookURL.path
            )
        } catch {
            return failure("复制 Hook 脚本失败：\(error.localizedDescription)")
        }

        let result = ProcessRunner.run(
            "/usr/bin/python3",
            arguments: [managerSource.path, "install"],
            timeout: 20
        )
        let currentStatus = status()
        guard result.succeeded, currentStatus.installed else {
            let detail = result.stderr.isEmpty ? result.stdout : result.stderr
            let message = "Hook 安装失败（退出码 \(result.status)）：\(detail.isEmpty ? "未知错误" : detail)"
            logger?.log(.error, "settings", message)
            return HookInstallResult(
                succeeded: false,
                installed: currentStatus.installed,
                message: message
            )
        }

        logger?.log(.info, "settings", "Hook 安装/修复成功")
        return HookInstallResult(
            succeeded: true,
            installed: true,
            message: "SessionStart / SessionEnd Hook 已安装。"
        )
    }

    /// 从 settings.json 移除本 App 的 Hook 条目。
    ///
    /// 保留已复制的 `claude-cow-hook.py`，便于用户随时重新开启采集。
    func uninstall() -> HookInstallResult {
        guard let resourceURL = Bundle.main.resourceURL else {
            return failure("无法定位 App 资源目录。")
        }
        let managerSource = resourceURL.appendingPathComponent("hook_manager.py")
        guard FileManager.default.fileExists(atPath: managerSource.path) else {
            return failure("缺少 Hook 资源文件（hook_manager.py），请重新构建 App。")
        }

        let result = ProcessRunner.run(
            "/usr/bin/python3",
            arguments: [managerSource.path, "uninstall"],
            timeout: 20
        )
        let currentStatus = status()
        guard result.succeeded else {
            let detail = result.stderr.isEmpty ? result.stdout : result.stderr
            let message = "Hook 卸载失败（退出码 \(result.status)）：\(detail.isEmpty ? "未知错误" : detail)"
            logger?.log(.error, "settings", message)
            return HookInstallResult(
                succeeded: false,
                installed: currentStatus.installed,
                message: message
            )
        }

        if currentStatus.installed {
            logger?.log(.warn, "settings", "Hook 卸载命令已执行，但 settings.json 仍包含 Hook 条目")
        } else {
            logger?.log(.info, "settings", "Hook 已从 settings.json 移除，脚本保留")
        }
        return HookInstallResult(
            succeeded: true,
            installed: currentStatus.installed,
            message: "已移除 Hook 注册，hook 脚本仍保留以便随时重新开启。"
        )
    }

    private func failure(_ message: String) -> HookInstallResult {
        logger?.log(.error, "settings", message)
        return HookInstallResult(
            succeeded: false,
            installed: status().installed,
            message: message
        )
    }

    private func settingsContainsHook() -> Bool {
        guard let data = try? Data(contentsOf: settingsURL),
              let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any],
              let hooks = root["hooks"] as? [String: Any] else {
            return false
        }

        for event in ["SessionStart", "SessionEnd"] {
            guard let groups = hooks[event] as? [[String: Any]] else {
                return false
            }
            let found = groups.contains { group in
                guard let entries = group["hooks"] as? [[String: Any]] else { return false }
                return entries.contains { entry in
                    (entry["command"] as? String)?.contains(Self.hookMarker) == true
                }
            }
            if !found {
                return false
            }
        }
        return true
    }
}
