import ClaudeCowCore
import Foundation
#if canImport(Darwin)
import Darwin
#endif

enum LoginItemError: LocalizedError {
    case notRunningFromAppBundle
    case templateMissing(String)
    case invalidTemplate
    case writeFailed(String)
    case launchctlFailed(String)

    var errorDescription: String? {
        switch self {
        case .notRunningFromAppBundle:
            return "必须从 ClaudeCow.app 启动后才能配置开机自启。"
        case .templateMissing(let path):
            return "缺少 LaunchAgent 模板：\(path)"
        case .invalidTemplate:
            return "LaunchAgent 模板内容无效。"
        case .writeFailed(let detail):
            return "写入 LaunchAgent 失败：\(detail)"
        case .launchctlFailed(let detail):
            return "launchctl 执行失败：\(detail)"
        }
    }
}

/// 通过 `~/Library/LaunchAgents/com.claudecow.app.plist` 管理开机自启。
///
/// 模板位于 `Bundle.main.resourceURL/com.claudecow.app.plist`；安装时先 bootout 再 bootstrap。
struct LoginItemManager {
    static let label = "com.claudecow.app"

    private let logger: AppLogger?
    private let fileManager = FileManager.default

    init(logger: AppLogger? = nil) {
        self.logger = logger
    }

    var plistURL: URL {
        fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(Self.label).plist")
    }

    private var serviceTarget: String {
        "gui/\(getuid())/\(Self.label)"
    }

    func isEnabled() -> Bool {
        ProcessRunner.run(
            "/bin/launchctl",
            arguments: ["print", serviceTarget],
            timeout: 5
        ).succeeded
    }

    func install() -> Result<Void, LoginItemError> {
        guard Bundle.main.bundlePath.hasSuffix(".app") else {
            return .failure(.notRunningFromAppBundle)
        }
        guard let resourceURL = Bundle.main.resourceURL else {
            return .failure(.templateMissing("Bundle.main.resourceURL"))
        }
        let templateURL = resourceURL.appendingPathComponent("\(Self.label).plist")
        guard let template = try? String(contentsOf: templateURL, encoding: .utf8) else {
            return .failure(.templateMissing(templateURL.path))
        }

        let plistText = template.replacingOccurrences(of: "__HOME__", with: NSHomeDirectory())
        guard let plistData = plistText.data(using: .utf8),
              let propertyList = try? PropertyListSerialization.propertyList(
                from: plistData,
                options: [],
                format: nil
              ),
              var plist = propertyList as? [String: Any] else {
            return .failure(.invalidTemplate)
        }

        let executablePath = Bundle.main.executableURL?.path
            ?? "\(Bundle.main.bundlePath)/Contents/MacOS/ClaudeCow"
        plist["ProgramArguments"] = [executablePath]

        guard let outputData = try? PropertyListSerialization.data(
            fromPropertyList: plist,
            format: .xml,
            options: 0
        ) else {
            return .failure(.invalidTemplate)
        }

        do {
            try fileManager.createDirectory(
                at: plistURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try outputData.write(to: plistURL, options: .atomic)
            try? fileManager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: plistURL.path)
        } catch {
            return .failure(.writeFailed(error.localizedDescription))
        }

        _ = ProcessRunner.run(
            "/bin/launchctl",
            arguments: ["bootout", serviceTarget],
            timeout: 5
        )
        let bootstrap = ProcessRunner.run(
            "/bin/launchctl",
            arguments: ["bootstrap", "gui/\(getuid())", plistURL.path],
            timeout: 5
        )
        guard bootstrap.succeeded else {
            let detail = bootstrap.stderr.isEmpty ? bootstrap.stdout : bootstrap.stderr
            logger?.log(.error, "settings", "LaunchAgent bootstrap 失败: \(detail)")
            return .failure(.launchctlFailed(detail.isEmpty ? "退出码 \(bootstrap.status)" : detail))
        }

        logger?.log(.info, "settings", "已安装开机自启 LaunchAgent")
        return .success(())
    }

    func uninstall() -> Result<Void, LoginItemError> {
        _ = ProcessRunner.run(
            "/bin/launchctl",
            arguments: ["bootout", serviceTarget],
            timeout: 5
        )
        do {
            if fileManager.fileExists(atPath: plistURL.path) {
                try fileManager.removeItem(at: plistURL)
            }
        } catch {
            return .failure(.writeFailed(error.localizedDescription))
        }
        logger?.log(.info, "settings", "已卸载开机自启 LaunchAgent")
        return .success(())
    }
}
