import ClaudeCowCore
import SwiftUI

/// 会话面板主体：标题栏、活跃分组、已完成折叠区与底部状态条。
struct SessionDashboardView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var theme: ThemeManager

    var onOpenSettings: () -> Void
    /// 预览渲染时可关闭滚动容器（ImageRenderer 不渲染 ScrollView 内容）。
    var scrolls: Bool = true
    /// 仅用于离屏预览时强制展开完成区。
    var donePreviewExpanded: Bool? = nil

    @State private var headerPinHovered = false

    private var activeRecords: [SessionRecord] {
        model.records.filter { $0.status == .active }
    }

    private var doneRecords: [SessionRecord] {
        model.records.filter { $0.status == .done }
    }

    /// 唯一列表排序：置顶整体优先，其余按 `openedAt` 倒序。
    private var activeSorted: [SessionRecord] {
        activeRecords.sorted { lhs, rhs in
            if lhs.pinned != rhs.pinned {
                return lhs.pinned
            }
            return lhs.openedAt > rhs.openedAt
        }
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(theme.panelBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(theme.accent.opacity(0.14), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                .padding(8)

            VStack(spacing: 0) {
                header

                Divider()
                    .opacity(0.2)
                    .padding(.horizontal, 16)

                if scrolls {
                    ScrollView(.vertical, showsIndicators: false) {
                        listContent
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    listContent
                    Spacer(minLength: 0)
                }

                statusBar
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 标题栏

    private var listContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            if activeRecords.isEmpty {
                emptyActiveState
            }

            activeList

            DoneSectionView(
                model: model,
                theme: theme,
                records: doneRecords,
                forcedExpanded: donePreviewExpanded
            )
                .padding(.top, 8)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
    }

    private var activeList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(activeSorted) { record in
                SessionRowView(
                    model: model,
                    theme: theme,
                    record: record
                )
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            ClawdSprite(activeCount: 0, animated: false, accent: theme.accent)
                .frame(width: 20, height: 20)

            VStack(alignment: .leading, spacing: 1) {
                Text("Claude Code")
                    .font(theme.font(size: 15).weight(.semibold))
                    .foregroundColor(theme.text)
                Text("\(activeRecords.count) 个活跃会话")
                    .font(theme.font(size: 9))
                    .foregroundColor(theme.text.opacity(0.55))
            }

            Spacer(minLength: 0)

            Button {
                model.togglePanelPinned()
            } label: {
                Image(systemName: model.panelPinned ? "pin.fill" : "pin")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(model.panelPinned ? theme.accent : theme.text.opacity(0.6))
                    .frame(width: 24, height: 24)
                    .background(
                        Circle().fill(
                            model.panelPinned
                                ? theme.accent.opacity(0.16)
                                : (headerPinHovered ? theme.text.opacity(0.08) : Color.clear)
                        )
                    )
                    .rotationEffect(.degrees(model.panelPinned ? -20 : 0))
                    .scaleEffect(headerPinHovered ? 1.08 : 1)
            }
            .buttonStyle(.plain)
            .onHover { headerPinHovered = $0 }
            .animation(.spring(response: 0.28, dampingFraction: 0.7), value: model.panelPinned)
            .animation(.easeOut(duration: 0.12), value: headerPinHovered)
            .help(model.panelPinned ? "取消钉住面板" : "钉住面板")

            headerButton(systemName: "arrow.clockwise", help: "立即重扫") {
                model.rescan()
            }

            headerButton(systemName: "gearshape", help: "设置…") {
                onOpenSettings()
            }

            headerButton(systemName: "xmark", help: "关闭面板") {
                model.hidePanel()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private func headerButton(
        systemName: String,
        help: String,
        tint: Color? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(tint ?? theme.text.opacity(0.6))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - 空状态 / 状态条

    private var emptyActiveState: some View {
        VStack(spacing: 6) {
            Image(systemName: "moon.zzz")
                .font(.system(size: 20, weight: .light))
                .foregroundColor(theme.accent.opacity(0.6))
            Text("暂无活跃会话")
                .font(theme.font(size: 12).weight(.medium))
                .foregroundColor(theme.text.opacity(0.65))
            Text("启动 Claude Code 会话后会自动出现在这里")
                .font(theme.font(size: 10))
                .foregroundColor(theme.text.opacity(0.45))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
    }

    private var statusBar: some View {
        let usage = model.todayTokenUsage
        return VStack(alignment: .leading, spacing: 4) {
            Text(TokenUsageFormatter.singleLine(usage))
                .font(theme.font(size: 9))
                .foregroundColor(theme.text.opacity(0.6))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .help(exactUsageDescription(usage))

            if showsStatusWarning {
                HStack(spacing: 8) {
                    if !model.hookInstalled {
                        Text("Hook 未安装：仅进程扫描，恢复精度下降")
                            .font(theme.font(size: 9))
                            .foregroundColor(.orange.opacity(0.9))
                        Button("安装") {
                            model.installHooks()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .font(theme.font(size: 9))
                    }
                    if hasAutomationWarning {
                        Text("终端自动化权限未就绪")
                            .font(theme.font(size: 9))
                            .foregroundColor(.orange.opacity(0.9))
                        Button("设置") {
                            AutomationPermission.openSystemSettings()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .font(theme.font(size: 9))
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(theme.background.opacity(0.35))
    }

    private func exactUsageDescription(_ usage: TokenUsage) -> String {
        let hitRate = Int((usage.cacheHitRate * 100).rounded())
        return "in \(usage.inputTokens) · out \(usage.outputTokens) · total \(usage.totalTokens)"
            + " · cache 读 \(usage.cacheReadTokens) / 写 \(usage.cacheWriteTokens) · 命中 \(hitRate)%"
    }

    private var showsStatusWarning: Bool {
        !model.hookInstalled || hasAutomationWarning
    }

    /// 只对运行中的终端检查授权状态；未运行终端不显示警告。
    private var hasAutomationWarning: Bool {
        [TerminalKind.iterm2, .appleTerminal].contains { kind in
            guard model.availableTerminals.contains(kind),
                  let status = model.automationStatuses[kind] else {
                return false
            }
            return status == .denied || status == .notDetermined
        }
    }
}
