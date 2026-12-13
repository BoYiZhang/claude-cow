import SwiftUI

/// 56×56 悬浮气泡内容：机器人图标 + 活跃角标 + 右键菜单。
///
/// 点击与拖动由宿主视图 BubbleHostingView 处理；这里只监听点击次数做弹跳动画。
struct BubbleView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var theme: ThemeManager
    @ObservedObject var interaction: BubbleInteraction

    var onOpenSettings: () -> Void
    var onOpenLogs: () -> Void
    var onQuit: () -> Void

    @State private var hovered = false
    @State private var bounceTrigger = 0
    @State private var lastActiveCount = 0

    private var activeCount: Int {
        model.records.reduce(0) { $0 + ($1.status == .active ? 1 : 0) }
    }

    var body: some View {
        RobotIcon(
            activeCount: activeCount,
            bounceTrigger: bounceTrigger,
            hovered: hovered,
            // 角标固定用 Clawd 橙，不跟随主题绿色，避免和“活跃”状态色混淆。
            accent: Color(red: 0.851, green: 0.467, blue: 0.341)
        )
        .frame(width: 56, height: 56)
        .onHover { hovered = $0 }
        .contextMenu { contextMenu }
        .onAppear { lastActiveCount = activeCount }
        // 单击（含首次点击）时先弹一下，再由 AppDelegate 切换面板。
        .onChange(of: interaction.clickCount) { _ in
            bounceTrigger += 1
        }
        .onChange(of: activeCount) { value in
            if value > lastActiveCount {
                bounceTrigger += 1
            }
            lastActiveCount = value
        }
    }

    @ViewBuilder
    private var contextMenu: some View {
        Button(model.panelVisible ? "收起面板" : "展开面板") {
            model.togglePanel()
        }
        Button(model.panelPinned ? "取消钉住面板" : "钉住面板") {
            model.togglePanelPinned()
        }
        Button(model.preferences.launchAtLogin ? "关闭开机启动" : "开启开机启动") {
            model.toggleLaunchAtLogin()
        }
        Divider()
        Button("设置…") { onOpenSettings() }
        Button("日志…") { onOpenLogs() }
        Divider()
        Button("退出 Claude Cow") { onQuit() }
    }
}
