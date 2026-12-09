import AppKit
import ClaudeCowCore
import SwiftUI

/// 暖色便签主题：把 `Preferences` 中的颜色、透明度与字体解析成 SwiftUI 可用的值。
///
/// 下一阶段的列表 / 设置 / 日志界面复用该对象：`background`、`text`、`accent`、`font(size:)`。
@MainActor
final class ThemeManager: ObservableObject {
    /// 内置的 5 套配色预设。
    struct Preset: Identifiable, Equatable {
        let id: String
        let name: String
        let backgroundColorHex: String
        let textColorHex: String
        let accentColorHex: String

        static let warmYellow = Preset(
            id: "warmYellow",
            name: "暖黄",
            backgroundColorHex: "#FFF4D6",
            textColorHex: "#3A2E1A",
            accentColorHex: "#E8A33D"
        )
        static let creamWhite = Preset(
            id: "creamWhite",
            name: "米白",
            backgroundColorHex: "#FAF6EF",
            textColorHex: "#332E28",
            accentColorHex: "#C98B5E"
        )
        static let palePink = Preset(
            id: "palePink",
            name: "淡粉",
            backgroundColorHex: "#FBE9E7",
            textColorHex: "#4A2F33",
            accentColorHex: "#D98A8A"
        )
        static let mint = Preset(
            id: "mint",
            name: "薄荷",
            backgroundColorHex: "#E6F4EC",
            textColorHex: "#254237",
            accentColorHex: "#4E9E7E"
        )
        static let graphite = Preset(
            id: "graphite",
            name: "石墨暗色",
            backgroundColorHex: "#2B2B2E",
            textColorHex: "#EDEAE3",
            accentColorHex: "#D97757"
        )

        static let all: [Preset] = [warmYellow, creamWhite, palePink, mint, graphite]
    }

    static let fallbackBackgroundHex = Preset.mint.backgroundColorHex
    static let fallbackTextHex = Preset.mint.textColorHex
    static let fallbackAccentHex = Preset.mint.accentColorHex

    @Published private(set) var preferences: Preferences

    init(preferences: Preferences) {
        self.preferences = preferences
    }

    func update(_ preferences: Preferences) {
        self.preferences = preferences
    }

    /// 背景色（不含透明度）。
    var background: Color {
        Color(hex: preferences.backgroundColorHex) ?? Color(hex: Self.fallbackBackgroundHex) ?? .yellow
    }

    /// 文字色。
    var text: Color {
        Color(hex: preferences.textColorHex) ?? Color(hex: Self.fallbackTextHex) ?? .primary
    }

    /// 强调色（角标、按钮、状态点）。
    var accent: Color {
        Color(hex: preferences.accentColorHex) ?? Color(hex: Self.fallbackAccentHex) ?? .orange
    }

    /// 面板用的半透明背景色。
    var panelBackground: Color {
        background.opacity(min(max(preferences.opacity, 0.2), 1.0))
    }

    /// 解析字体家族，不存在时回退 PingFang SC / 系统字体（SF Pro）。
    func font(size: CGFloat? = nil) -> Font {
        let pointSize = size ?? CGFloat(preferences.fontSize)
        if let family = preferences.fontFamily?.trimmingCharacters(in: .whitespacesAndNewlines),
           !family.isEmpty,
           let members = NSFontManager.shared.availableMembers(ofFontFamily: family),
           let member = members.first,
           let fontName = member.first as? String,
           let font = NSFont(name: fontName, size: pointSize) {
            return Font(font)
        }
        if let pingFang = NSFont(name: "PingFangSC-Regular", size: pointSize) {
            return Font(pingFang)
        }
        return .system(size: pointSize)
    }

    static func preset(id: String) -> Preset? {
        Preset.all.first { $0.id == id }
    }

    /// 把预设应用到一份偏好副本上（设置页保存时使用）。
    static func applying(_ preset: Preset, to preferences: Preferences) -> Preferences {
        var value = preferences
        value.themePreset = preset.id
        value.backgroundColorHex = preset.backgroundColorHex
        value.textColorHex = preset.textColorHex
        value.accentColorHex = preset.accentColorHex
        return value
    }
}

extension Color {
    /// 支持 `#RGB` / `#RRGGBB` / `RRGGBB`（可选 `#`）。
    init?(hex value: String) {
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") {
            text.removeFirst()
        }
        if text.count == 3 {
            text = text.map { "\($0)\($0)" }.joined()
        }
        guard text.count == 6, let number = UInt64(text, radix: 16) else {
            return nil
        }
        let red = Double((number >> 16) & 0xFF) / 255.0
        let green = Double((number >> 8) & 0xFF) / 255.0
        let blue = Double(number & 0xFF) / 255.0
        self.init(red: red, green: green, blue: blue)
    }
}
