import Foundation

/// 用户偏好设置，持久化为 `preferences.json`。
public struct Preferences: Codable, Equatable, Sendable {
    // 外观
    public var themePreset: String
    public var backgroundColorHex: String
    public var textColorHex: String
    public var accentColorHex: String
    public var opacity: Double
    public var fontFamily: String?
    public var fontSize: Double

    // 行为
    public var panelDefaultPinned: Bool
    public var closeOnOutsideClick: Bool
    public var launchAtLogin: Bool
    /// 会话没有记录模型时，恢复使用的默认模型。
    public var defaultModel: String?
    public var logLevel: LogLevel

    // 日志轮转
    public var logRetentionDays: Int
    public var logMaxTotalSizeMB: Int

    public init(
        themePreset: String = "mint",
        backgroundColorHex: String = "#E6F4EC",
        textColorHex: String = "#254237",
        accentColorHex: String = "#4E9E7E",
        opacity: Double = 0.95,
        fontFamily: String? = nil,
        fontSize: Double = 13,
        panelDefaultPinned: Bool = false,
        closeOnOutsideClick: Bool = true,
        launchAtLogin: Bool = false,
        defaultModel: String? = nil,
        logLevel: LogLevel = .info,
        logRetentionDays: Int = 7,
        logMaxTotalSizeMB: Int = 1024
    ) {
        self.themePreset = themePreset
        self.backgroundColorHex = backgroundColorHex
        self.textColorHex = textColorHex
        self.accentColorHex = accentColorHex
        self.opacity = opacity
        self.fontFamily = fontFamily
        self.fontSize = fontSize
        self.panelDefaultPinned = panelDefaultPinned
        self.closeOnOutsideClick = closeOnOutsideClick
        self.launchAtLogin = launchAtLogin
        self.defaultModel = defaultModel
        self.logLevel = logLevel
        self.logRetentionDays = logRetentionDays
        self.logMaxTotalSizeMB = logMaxTotalSizeMB
    }

    /// 用户未配置时使用的恢复默认模型。
    public static let fallbackModel = "deepseek-v4-flash[1m]"

    /// 恢复用的默认模型：优先用户配置，空值回退内置默认。
    public var effectiveDefaultModel: String {
        if let value = defaultModel?.trimmingCharacters(in: .whitespacesAndNewlines),
           !value.isEmpty {
            return value
        }
        return Self.fallbackModel
    }
}
