import AppKit
import ApplicationServices
import ClaudeCowCore
import Foundation

/// 查询 / 跳转终端的 Apple Events 自动化权限。
///
/// 使用 `AEDeterminePermissionToAutomateTarget`（`askUserIfNeeded = false`），不会主动弹权限框。
enum AutomationPermission {
    enum Status: String, Sendable {
        case allowed
        case denied
        case notDetermined

        var displayName: String {
            switch self {
            case .allowed: return "已授权"
            case .denied: return "已拒绝"
            case .notDetermined: return "未授权"
            }
        }
    }

    static let iTermBundleIdentifier = "com.googlecode.iterm2"
    static let appleTerminalBundleIdentifier = "com.apple.Terminal"

    /// 查询指定终端类型的自动化授权状态。
    static func currentStatus(for kind: TerminalKind, logger: AppLogger? = nil) -> Status {
        guard let bundleIdentifier = kind.bundleIdentifier else {
            return .notDetermined
        }
        return currentStatus(for: bundleIdentifier, logger: logger)
    }

    /// 查询指定 bundle identifier 的自动化授权状态。
    static func currentStatus(for bundleIdentifier: String, logger: AppLogger? = nil) -> Status {
        let bundleData = Data(bundleIdentifier.utf8)
        var address = AEAddressDesc()
        let createStatus = bundleData.withUnsafeBytes { rawBuffer -> OSErr in
            guard let baseAddress = rawBuffer.baseAddress else { return OSErr(-50) }
            return AECreateDesc(
                DescType(typeApplicationBundleID),
                baseAddress,
                bundleData.count,
                &address
            )
        }
        guard createStatus == noErr else {
            logger?.log(.debug, "ui", "无法创建 \(bundleIdentifier) AppleEvent 目标: \(createStatus)")
            return .notDetermined
        }
        defer { AEDisposeDesc(&address) }

        let status = AEDeterminePermissionToAutomateTarget(
            &address,
            AEEventClass(kCoreEventClass),
            AEEventID(kAEOpenApplication),
            false
        )
        switch status {
        case noErr:
            return .allowed
        case OSStatus(errAEEventNotPermitted):
            return .denied
        case OSStatus(errAEEventWouldRequireUserConsent):
            return .notDetermined
        case OSStatus(procNotFound):
            // 终端未运行时无法判断授权状态。
            return .notDetermined
        default:
            logger?.log(.debug, "ui", "\(bundleIdentifier) 自动化权限查询返回 \(status)")
            return .notDetermined
        }
    }

    /// 打开「系统设置 → 隐私与安全性 → 自动化」。
    static func openSystemSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}
