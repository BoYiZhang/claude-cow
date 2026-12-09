import AppKit
import ClaudeCowCore
import SwiftUI

/// 单个会话行（M1 定稿的唯一行布局）。
///
/// 第一行：状态点、标题、置顶图钉、相对时间与悬停快捷动作；
/// 第二行：模型胶囊在前，缩略路径在后。活跃会话与已完成会话共用该布局。
struct SessionRowView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var theme: ThemeManager
    let record: SessionRecord
    /// 遗留参数：仅为 `GroupSectionView` 的成员初始化保持可编译，已不再渲染项目 chip。
    var showsProjectChip = false

    @State private var hovered = false
    @State private var showPathTooltip = false
    @State private var showRename = false
    @State private var showCategory = false
    @State private var renameText = ""
    @State private var categoryText = ""

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()

    var body: some View {
        rowContent
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(hovered ? theme.accent.opacity(0.08) : Color.clear)
            )
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .zIndex(showPathTooltip ? 10 : 0)
            .onTapGesture(count: 2) {
                model.activate(record)
            }
            .contextMenu { contextMenu }
            .sheet(isPresented: $showRename) {
                editorSheet(
                    title: "重命名会话",
                    placeholder: "输入新标题",
                    text: $renameText,
                    isPresented: $showRename
                ) {
                    model.rename(record, to: renameText)
                }
            }
            .sheet(isPresented: $showCategory) {
                editorSheet(
                    title: "修改分类",
                    placeholder: "输入分类名称，留空恢复按目录分组",
                    text: $categoryText,
                    isPresented: $showCategory
                ) {
                    model.setCategory(record, to: categoryText)
                }
            }
    }

    // MARK: - 行布局

    private var rowContent: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 7, height: 7)

                Text(record.displayTitle)
                    .font(theme.font(size: 13).weight(.semibold))
                    .foregroundColor(theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(record.displayTitle)

                Spacer(minLength: 4)

                if record.pinned && record.status == .active {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 8))
                        .foregroundColor(theme.accent)
                        .frame(width: 14, height: 14)
                        .background(
                            Circle().fill(theme.accent.opacity(0.16))
                        )
                        .help("已置顶")
                }

                trailingActions
            }

            HStack(spacing: 6) {
                modelCapsule

                Text(abbreviatedPath(record.cwd))
                    .font(theme.font(size: 9))
                    .foregroundColor(theme.text.opacity(0.5))
                    .lineLimit(1)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onHover { hovering in
                        showPathTooltip = hovering && !(record.cwd?.isEmpty ?? true)
                    }

                Text(metaTimeText)
                    .font(theme.font(size: 9))
                    .foregroundColor(theme.text.opacity(0.45))
                    .lineLimit(1)
                    .fixedSize()
                    .help(metaTimeFullText)
            }
            .padding(.leading, 13)
            .overlay(alignment: .topLeading) {
                if showPathTooltip, let fullPath = record.cwd, !fullPath.isEmpty {
                    pathTooltip(fullPath)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(minHeight: 58)
    }

    /// 路径 hover 浮层：直接显示完整路径，不依赖系统 .help 的延迟弹窗。
    private func pathTooltip(_ fullPath: String) -> some View {
        Text(fullPath)
            .font(.system(size: 10).monospaced())
            .foregroundColor(theme.text)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .frame(maxWidth: 270, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(theme.panelBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(theme.accent.opacity(0.25), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
            )
            .offset(y: 20)
            .zIndex(20)
            .allowsHitTesting(false)
    }

    /// 模型胶囊：固定宽度不参与压缩，始终排在路径之前。
    /// 历史记录可能没有模型（早期 hook 未采集且 transcript 已不存在），此时不渲染胶囊，
    /// 避免显示「未知模型」这种看起来像模型名的兜底文案。
    @ViewBuilder
    private var modelCapsule: some View {
        if let model = modelText {
            Text(model)
                .font(theme.font(size: 9).monospaced())
                .foregroundColor(theme.accent)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(theme.accent.opacity(0.14))
                )
        }
    }

    // MARK: - 路径与时间

    /// 路径缩写：`~` 替换 home 前缀；
    /// 组件数超过 4 时保留首段 + `…` + 最后 2 段，确保项目名可见。
    private func abbreviatedPath(_ raw: String?) -> String {
        guard var path = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !path.isEmpty else {
            return "—"
        }
        while path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if !home.isEmpty, path == home {
            path = "~"
        } else if !home.isEmpty, path.hasPrefix(home + "/") {
            path = "~" + path.dropFirst(home.count)
        }

        let components = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard components.count > 4 else {
            return path
        }
        let leadingSlash = path.hasPrefix("/") ? "/" : ""
        return leadingSlash + components[0] + "/…/" + components.suffix(2).joined(separator: "/")
    }

    private var modelText: String? {
        guard let model = record.model?.trimmingCharacters(in: .whitespacesAndNewlines),
              !model.isEmpty,
              !model.hasPrefix("<"),
              !model.lowercased().contains("synthetic") else {
            return nil
        }
        return model
    }

    /// 活跃会话展示创建时间，已完成会话展示完成时间。
    private var metaTimeDate: Date {
        record.status == .done ? (record.closedAt ?? record.lastActivityAt) : record.createdAt
    }

    /// 第二行右侧的短时间：31m ago / 2h ago / 3d ago。
    private var metaTimeText: String {
        let seconds = max(0, Int(Date().timeIntervalSince(metaTimeDate)))
        if seconds < 60 { return "now" }
        if seconds < 3_600 { return "\(seconds / 60)m ago" }
        if seconds < 86_400 { return "\(seconds / 3_600)h ago" }
        return "\(seconds / 86_400)d ago"
    }

    /// 悬停时显示完整时间。
    private var metaTimeFullText: String {
        let prefix = record.status == .done ? "完成于 " : "创建于 "
        return prefix + relativeString(for: metaTimeDate)
    }

    private var statusColor: Color {
        if record.status == .done {
            return .gray.opacity(0.5)
        }
        return record.pinned ? theme.accent : .green
    }

    private func relativeString(for date: Date) -> String {
        Self.relativeFormatter.localizedString(for: date, relativeTo: Date())
    }

    // MARK: - 悬停动作与右键菜单

    @ViewBuilder
    private var trailingActions: some View {
        if record.status == .done {
            Button {
                model.activate(record)
            } label: {
                Image(systemName: "arrow.uturn.backward.circle")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(theme.accent)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(theme.accent.opacity(0.12)))
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
            .disabled(!record.canResume)
            .help(record.canResume ? "恢复会话" : "该会话缺少 transcript，无法恢复")
        } else if hovered {
            Button {
                model.togglePin(record)
            } label: {
                Image(systemName: record.pinned ? "pin.slash" : "pin")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(record.pinned ? theme.accent : theme.text.opacity(0.72))
                    .frame(width: 26, height: 26)
                    .background(
                        Circle().fill(
                            record.pinned
                                ? theme.accent.opacity(0.18)
                                : theme.text.opacity(0.08)
                        )
                    )
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
            .help(record.pinned ? "取消置顶" : "置顶")
        }
    }

    @ViewBuilder
    private var contextMenu: some View {
        Button("重命名…") {
            renameText = record.displayTitle
            showRename = true
        }
        Button("改分类…") {
            categoryText = record.groupTitle ?? record.effectiveGroupTitle
            showCategory = true
        }
        Divider()
        Button(record.pinned ? "取消置顶" : "置顶") {
            model.togglePin(record)
        }
        if record.status == .done {
            Button("恢复会话") {
                model.activate(record)
            }
            .disabled(!record.canResume)
        }
        Divider()
        Button("复制 session id") {
            copySessionID()
        }
    }

    private func copySessionID() {
        let value = record.sessionId ?? record.id
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
    }

    private func editorSheet(
        title: String,
        placeholder: String,
        text: Binding<String>,
        isPresented: Binding<Bool>,
        onCommit: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    onCommit()
                    isPresented.wrappedValue = false
                }
            HStack {
                Spacer()
                Button("取消") {
                    isPresented.wrappedValue = false
                }
                Button("确定") {
                    onCommit()
                    isPresented.wrappedValue = false
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 340)
    }
}
