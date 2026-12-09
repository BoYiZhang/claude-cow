import SwiftUI

/// 会话面板列表风格。
///
/// 经 M1 定稿后只保留一种扁平列表：置顶优先、其余按 `openedAt` 倒序，
/// 行内为「标题 + 右侧创建时间」与「模型胶囊 + 缩略路径」两行布局。
enum DashboardStyle: Equatable {
    case meta
}

extension DashboardStyle {
    /// 遗留兼容：未再被引用的 `GroupSectionView` 仍引用旧风格名。
    /// 两个名字统一映射到唯一风格，仅用于保证该遗留文件可编译。
    static var grouped: DashboardStyle { .meta }
    static var cards: DashboardStyle { .meta }
}
