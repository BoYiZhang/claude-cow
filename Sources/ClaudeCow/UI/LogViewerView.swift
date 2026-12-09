import AppKit
import ClaudeCowCore
import SwiftUI

/// 实时日志查看器：消费 `AppModel.logEntries`，支持级别过滤、搜索、暂停与导出。
struct LogViewerView: View {
    @ObservedObject var model: AppModel

    @State private var minimumLevel: LogLevel = .debug
    @State private var searchText = ""
    @State private var autoScroll = true
    @State private var paused = false
    @State private var frozenEntries: [LogEntry]?

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    private var sourceEntries: [LogEntry] {
        paused ? (frozenEntries ?? model.logEntries) : model.logEntries
    }

    private var filteredEntries: [LogEntry] {
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return sourceEntries.filter { entry in
            guard entry.level >= minimumLevel else { return false }
            guard !keyword.isEmpty else { return true }
            return entry.message.localizedCaseInsensitiveContains(keyword)
                || entry.subsystem.localizedCaseInsensitiveContains(keyword)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            logList
        }
        .frame(minWidth: 640, minHeight: 360)
        .background(Color(nsColor: .textBackgroundColor))
    }

    // MARK: - 工具栏

    private var toolbar: some View {
        HStack(spacing: 8) {
            Picker("级别", selection: $minimumLevel) {
                ForEach(LogLevel.allCases, id: \.self) { level in
                    Text(level.localizedTitle).tag(level)
                }
            }
            .labelsHidden()
            .frame(width: 100)
            .help("最低日志级别")

            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                TextField("搜索关键字", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .frame(width: 200)

            Toggle("自动滚到底部", isOn: $autoScroll)
                .toggleStyle(.checkbox)
                .font(.system(size: 11))

            Spacer(minLength: 0)

            Button(paused ? "继续" : "暂停") {
                togglePause()
            }
            Button("复制全部") {
                copyAll()
            }
            Button("导出…") {
                export()
            }
            Button("清空") {
                clearBuffer()
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    // MARK: - 列表

    private var logList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if filteredEntries.isEmpty {
                        Text("暂无日志")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    } else {
                        ForEach(filteredEntries) { entry in
                            logRow(entry)
                                .id(entry.id)
                        }
                    }
                }
                .padding(8)
            }
            .onChange(of: filteredEntries.count) { _ in
                guard autoScroll, !paused, let last = filteredEntries.last else { return }
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
    }

    private func logRow(_ entry: LogEntry) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(Self.timeFormatter.string(from: entry.timestamp))
                .foregroundColor(.secondary)
            Text("[\(entry.level.rawValue)]")
                .foregroundColor(color(for: entry.level))
            Text("[\(entry.subsystem)]")
                .foregroundColor(.secondary)
            Text(entry.message)
                .foregroundColor(.primary)
        }
        .font(.system(size: 11, design: .monospaced))
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func color(for level: LogLevel) -> Color {
        switch level {
        case .debug: return .secondary
        case .info: return .primary
        case .warn: return .orange
        case .error: return .red
        }
    }

    // MARK: - 动作

    private func togglePause() {
        if paused {
            paused = false
            frozenEntries = nil
        } else {
            frozenEntries = model.logEntries
            paused = true
        }
    }

    private func copyAll() {
        let text = exportText()
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = defaultExportName()
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let text = exportText()
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func clearBuffer() {
        model.clearLogBuffer()
        frozenEntries = nil
        paused = false
    }

    private func exportText() -> String {
        filteredEntries.map { entry in
            "[\(Self.timeFormatter.string(from: entry.timestamp))] [\(entry.level.rawValue)] [\(entry.subsystem)] \(entry.message)"
        }
        .joined(separator: "\n")
    }

    private func defaultExportName() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "claudecow-log-\(formatter.string(from: Date())).log"
    }
}
