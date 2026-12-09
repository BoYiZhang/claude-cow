import AppKit
import ClaudeCowCore
import SwiftUI

extension LogLevel {
    var localizedTitle: String {
        switch self {
        case .debug: return "debug"
        case .info: return "info"
        case .warn: return "warn"
        case .error: return "error"
        }
    }
}

/// 设置窗口：外观 / 行为 / 日志 / 关于。
///
/// 所有修改都通过 `AppModel.updatePreferences` 落盘，主题与日志配置实时生效。
struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var theme: ThemeManager

    var onOpenLogs: () -> Void

    @State private var fontFamilies: [String] = []
    @State private var actualLaunchAtLogin: Bool?

    private static let systemFontLabel = "系统默认"

    var body: some View {
        TabView {
            appearanceTab
                .tabItem { Label("外观", systemImage: "paintpalette") }
            behaviorTab
                .tabItem { Label("行为", systemImage: "slider.horizontal.3") }
            logsTab
                .tabItem { Label("日志", systemImage: "doc.text") }
            aboutTab
                .tabItem { Label("关于", systemImage: "info.circle") }
        }
        .padding(14)
        .frame(width: 460, height: 540)
        .onAppear {
            loadFontFamilies()
            loadLaunchState()
            model.refreshStatus()
        }
    }

    // MARK: - 外观

    private var appearanceTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("配色预设")
                    .font(.headline)
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 88), spacing: 8)],
                    spacing: 8
                ) {
                    ForEach(ThemeManager.Preset.all) { preset in
                        presetButton(preset)
                    }
                }

                Divider()

                colorRow(title: "背景色", selection: backgroundColorBinding)
                colorRow(title: "文字色", selection: textColorBinding)
                colorRow(title: "强调色", selection: accentColorBinding)

                VStack(alignment: .leading, spacing: 4) {
                    Text("透明度：\(Int((model.preferences.opacity * 100).rounded()))%")
                        .font(.caption)
                    Slider(value: opacityBinding, in: 0.6...1.0)
                }

                Divider()

                HStack(spacing: 10) {
                    Text("字体")
                    Spacer()
                    Picker("字体", selection: fontFamilyBinding) {
                        ForEach(fontFamilies, id: \.self) { family in
                            Text(family).tag(family)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 220)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("字号：\(Int(model.preferences.fontSize.rounded()))")
                        .font(.caption)
                    Slider(value: fontSizeBinding, in: 11...18, step: 1)
                }

                contrastWarning
                previewRow
            }
            .padding(.vertical, 4)
        }
    }

    private func presetButton(_ preset: ThemeManager.Preset) -> some View {
        let selected = model.preferences.themePreset == preset.id
        return Button {
            applyPreset(preset)
        } label: {
            VStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(hex: preset.backgroundColorHex) ?? .yellow)
                    .frame(height: 34)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.black.opacity(0.08), lineWidth: 1)
                    )
                    .overlay(alignment: .bottomTrailing) {
                        Circle()
                            .fill(Color(hex: preset.accentColorHex) ?? .orange)
                            .frame(width: 10, height: 10)
                            .padding(4)
                    }
                Text(preset.name)
                    .font(.caption)
                    .lineLimit(1)
            }
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? theme.accent.opacity(0.14) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        selected ? theme.accent : Color.gray.opacity(0.2),
                        lineWidth: selected ? 1.5 : 1
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func colorRow(title: String, selection: Binding<Color>) -> some View {
        HStack {
            Text(title)
            Spacer()
            ColorPicker("", selection: selection)
                .labelsHidden()
        }
    }

    @ViewBuilder
    private var contrastWarning: some View {
        if let ratio = contrastRatio(
            foreground: model.preferences.textColorHex,
            background: model.preferences.backgroundColorHex
        ), ratio < 4.5 {
            Label(
                String(format: "文字与背景对比度 %.1f:1，低于 4.5:1，可能影响可读性", ratio),
                systemImage: "exclamationmark.triangle"
            )
            .font(.caption)
            .foregroundColor(.orange)
        }
    }

    private var previewRow: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(theme.accent)
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text("Claude Code 会话")
                    .font(theme.font(size: 13))
                    .foregroundColor(theme.text)
                Text("这是便签中文字与背景的实时预览")
                    .font(theme.font(size: 10))
                    .foregroundColor(theme.text.opacity(0.6))
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.panelBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(theme.accent.opacity(0.2), lineWidth: 1)
        )
    }

    // MARK: - 行为

    private var behaviorTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Toggle("面板默认钉住", isOn: panelPinnedBinding)
                Toggle("点击面板外部时收起", isOn: closeOutsideBinding)

                Divider()

                VStack(alignment: .leading, spacing: 4) {
                    Text("默认模型")
                        .font(.caption)
                    TextField("deepseek-v4-flash[1m]", text: defaultModelBinding)
                        .textFieldStyle(.roundedBorder)
                    Text("会话没有记录模型时，恢复使用该模型；留空回退 deepseek-v4-flash[1m]。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Divider()

                Toggle("开机启动", isOn: launchAtLoginBinding)
                Text("从 ClaudeCow.app 启动后才能写入 LaunchAgent。")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Divider()

                Toggle("Hook 采集", isOn: hookBinding)
                Text("关闭后仅依赖进程扫描，会话结束时间与恢复精度会下降。")
                    .font(.caption)
                    .foregroundColor(.secondary)

                HStack(spacing: 10) {
                    Button("立即重扫") {
                        model.rescan()
                    }
                    Button("刷新状态") {
                        model.refreshStatus()
                    }
                }

                Divider()

                HStack(spacing: 10) {
                    statusPill(
                        text: model.hookInstalled ? "Hook 已安装" : "Hook 未安装",
                        color: model.hookInstalled ? .green : .orange
                    )
                    statusPill(
                        text: model.availableTerminals.contains(.iterm2) ? "iTerm2 在线" : "iTerm2 未运行",
                        color: model.availableTerminals.contains(.iterm2) ? .green : .gray
                    )
                    statusPill(
                        text: model.availableTerminals.contains(.appleTerminal) ? "Terminal 在线" : "Terminal 未运行",
                        color: model.availableTerminals.contains(.appleTerminal) ? .green : .gray
                    )
                }
                Button {
                    AutomationPermission.openSystemSettings()
                } label: {
                    HStack(spacing: 10) {
                        statusPill(
                            text: "iTerm2 自动化\(automationStatus(for: .iterm2).displayName)",
                            color: color(for: .iterm2)
                        )
                        statusPill(
                            text: "Terminal 自动化\(automationStatus(for: .appleTerminal).displayName)",
                            color: color(for: .appleTerminal)
                        )
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 4)
        }
    }

    private func statusPill(text: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.caption)
        }
    }

    private func automationStatus(for kind: TerminalKind) -> AutomationPermission.Status {
        model.automationStatuses[kind] ?? .notDetermined
    }

    private func color(for kind: TerminalKind) -> Color {
        switch automationStatus(for: kind) {
        case .allowed: return .green
        case .denied: return .red
        case .notDetermined: return .orange
        }
    }

    // MARK: - 日志

    private var logsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("保留天数")
                    Spacer()
                    Stepper(
                        "\(model.preferences.logRetentionDays) 天",
                        value: retentionBinding,
                        in: 1...30
                    )
                    .labelsHidden()
                    Text("\(model.preferences.logRetentionDays) 天")
                        .monospacedDigit()
                        .frame(width: 48, alignment: .trailing)
                }

                HStack {
                    Text("最大容量")
                    Spacer()
                    Stepper(
                        "\(model.preferences.logMaxTotalSizeMB) MB",
                        value: maxSizeBinding,
                        in: 64...2048,
                        step: 64
                    )
                    .labelsHidden()
                    Text("\(model.preferences.logMaxTotalSizeMB) MB")
                        .monospacedDigit()
                        .frame(width: 70, alignment: .trailing)
                }

                HStack {
                    Text("最低级别")
                    Spacer()
                    Picker("最低级别", selection: logLevelBinding) {
                        ForEach(LogLevel.allCases, id: \.self) { level in
                            Text(level.localizedTitle).tag(level)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 120)
                }

                Text("保留天数与总容量同时生效，先到先删；单文件超过 64 MB 也会立即轮转。")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Divider()

                HStack(spacing: 10) {
                    Button("打开日志窗口") {
                        onOpenLogs()
                    }
                    Button("立即轮转") {
                        model.rotateLogs()
                    }
                }

                Text(model.paths.logs.path)
                    .font(.caption.monospaced())
                    .foregroundColor(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: - 关于

    private var aboutTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Image(systemName: "cpu")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundColor(theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Claude Cow")
                            .font(.title3.weight(.semibold))
                        Text("Claude Code 会话便签")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Text(versionText)
                        .font(.caption.monospaced())
                        .foregroundColor(.secondary)
                }

                Divider()

                VStack(alignment: .leading, spacing: 4) {
                    Text("数据目录")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(model.paths.baseDirectory.path)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(3)
                }

                HStack(spacing: 10) {
                    Button("打开数据目录") {
                        model.openDataDirectory()
                    }
                    Button("重置气泡位置") {
                        NotificationCenter.default.post(
                            name: .claudeCowResetBubblePosition,
                            object: nil
                        )
                    }
                }

                Divider()

                Text("Hook 注册写入 ~/.claude/settings.json；开机启动写入 ~/Library/LaunchAgents。日志不记录 prompt 原文。")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .padding(.vertical, 4)
        }
    }

    private var versionText: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        return version ?? "开发版"
    }

    // MARK: - 绑定

    private var backgroundColorBinding: Binding<Color> {
        colorBinding(keyPath: \.backgroundColorHex)
    }

    private var textColorBinding: Binding<Color> {
        colorBinding(keyPath: \.textColorHex)
    }

    private var accentColorBinding: Binding<Color> {
        colorBinding(keyPath: \.accentColorHex)
    }

    private func colorBinding(keyPath: WritableKeyPath<Preferences, String>) -> Binding<Color> {
        Binding(
            get: { Color(hex: model.preferences[keyPath: keyPath]) ?? .yellow },
            set: { newValue in
                let hex = Self.hexString(from: newValue)
                model.updatePreferences {
                    $0.themePreset = "custom"
                    $0[keyPath: keyPath] = hex
                }
            }
        )
    }

    private var opacityBinding: Binding<Double> {
        Binding(
            get: { model.preferences.opacity },
            set: { value in
                model.updatePreferences { $0.opacity = value }
            }
        )
    }

    private var fontFamilyBinding: Binding<String> {
        Binding(
            get: { model.preferences.fontFamily ?? Self.systemFontLabel },
            set: { value in
                model.updatePreferences {
                    $0.fontFamily = value == Self.systemFontLabel ? nil : value
                }
            }
        )
    }

    private var fontSizeBinding: Binding<Double> {
        Binding(
            get: { model.preferences.fontSize },
            set: { value in
                model.updatePreferences { $0.fontSize = value }
            }
        )
    }

    private var defaultModelBinding: Binding<String> {
        Binding(
            get: { model.preferences.effectiveDefaultModel },
            set: { value in
                model.updatePreferences { preferences in
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    preferences.defaultModel = trimmed.isEmpty ? nil : trimmed
                }
            }
        )
    }

    private var panelPinnedBinding: Binding<Bool> {
        Binding(
            get: { model.preferences.panelDefaultPinned },
            set: { value in model.setPanelPinned(value) }
        )
    }

    private var closeOutsideBinding: Binding<Bool> {
        Binding(
            get: { model.preferences.closeOnOutsideClick },
            set: { value in
                model.updatePreferences { $0.closeOnOutsideClick = value }
            }
        )
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { actualLaunchAtLogin ?? model.preferences.launchAtLogin },
            set: { value in
                actualLaunchAtLogin = value
                model.toggleLaunchAtLogin()
            }
        )
    }

    private var hookBinding: Binding<Bool> {
        Binding(
            get: { model.hookInstalled },
            set: { value in model.setHookCollection(enabled: value) }
        )
    }

    private var retentionBinding: Binding<Int> {
        Binding(
            get: { model.preferences.logRetentionDays },
            set: { value in
                model.updatePreferences { $0.logRetentionDays = min(max(value, 1), 30) }
            }
        )
    }

    private var maxSizeBinding: Binding<Int> {
        Binding(
            get: { model.preferences.logMaxTotalSizeMB },
            set: { value in
                model.updatePreferences { $0.logMaxTotalSizeMB = min(max(value, 64), 2048) }
            }
        )
    }

    private var logLevelBinding: Binding<LogLevel> {
        Binding(
            get: { model.preferences.logLevel },
            set: { value in
                model.updatePreferences { $0.logLevel = value }
            }
        )
    }

    // MARK: - 动作 / 工具

    private func applyPreset(_ preset: ThemeManager.Preset) {
        model.updatePreferences { preferences in
            preferences = ThemeManager.applying(preset, to: preferences)
        }
    }

    private func loadFontFamilies() {
        let families = NSFontManager.shared.availableFontFamilies.sorted()
        var options = [Self.systemFontLabel] + families
        if let current = model.preferences.fontFamily,
           !current.isEmpty,
           !options.contains(current) {
            // 字体被删除时仍显示原选择，避免 Picker 空白；实际渲染由 ThemeManager 回退。
            options.append(current)
        }
        fontFamilies = options
    }

    private func loadLaunchState() {
        let logger = model.logger
        DispatchQueue.global(qos: .utility).async {
            let enabled = LoginItemManager(logger: logger).isEnabled()
            DispatchQueue.main.async {
                actualLaunchAtLogin = enabled
                if model.preferences.launchAtLogin != enabled {
                    model.updatePreferences { $0.launchAtLogin = enabled }
                }
            }
        }
    }

    private static func hexString(from color: Color) -> String {
        guard let converted = NSColor(color).usingColorSpace(.sRGB) else {
            return "#FFFFFF"
        }
        let red = Int((converted.redComponent * 255).rounded())
        let green = Int((converted.greenComponent * 255).rounded())
        let blue = Int((converted.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", red, green, blue)
    }

    private func contrastRatio(foreground: String, background: String) -> Double? {
        guard let foregroundLuminance = Self.relativeLuminance(hex: foreground),
              let backgroundLuminance = Self.relativeLuminance(hex: background) else {
            return nil
        }
        let high = max(foregroundLuminance, backgroundLuminance)
        let low = min(foregroundLuminance, backgroundLuminance)
        return (high + 0.05) / (low + 0.05)
    }

    private static func relativeLuminance(hex: String) -> Double? {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") {
            text.removeFirst()
        }
        guard text.count == 6, let value = UInt64(text, radix: 16) else {
            return nil
        }
        let channels = [
            Double((value >> 16) & 0xFF),
            Double((value >> 8) & 0xFF),
            Double(value & 0xFF)
        ].map { $0 / 255.0 }
        let linear = channels.map { channel -> Double in
            channel <= 0.03928
                ? channel / 12.92
                : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }
}
