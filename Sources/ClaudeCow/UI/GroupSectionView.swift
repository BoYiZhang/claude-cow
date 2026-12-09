import ClaudeCowCore
import SwiftUI

/// 活跃会话的项目 / 分类分组。
///
/// 组内排序：置顶优先，其余按 `openedAt` 倒序。
/// `grouped` 用「分组标题 + 行」结构；`cards` 用一张浅色卡片承载同样的标题与行。
struct GroupSectionView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var theme: ThemeManager
    let title: String
    let records: [SessionRecord]
    var style: DashboardStyle = .grouped

    private var sortedRecords: [SessionRecord] {
        records.sorted { lhs, rhs in
            if lhs.pinned != rhs.pinned {
                return lhs.pinned
            }
            return lhs.openedAt > rhs.openedAt
        }
    }

    var body: some View {
        if style == .cards {
            cardBody
        } else {
            groupedBody
        }
    }

    private var groupedBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader
                .padding(.horizontal, 10)
                .padding(.top, 4)
                .padding(.bottom, 2)

            ForEach(sortedRecords) { record in
                SessionRowView(
                    model: model,
                    theme: theme,
                    record: record,
                    showsProjectChip: false
                )
            }
        }
    }

    private var cardBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader
                .padding(.horizontal, 8)
                .padding(.top, 7)
                .padding(.bottom, 3)

            ForEach(sortedRecords) { record in
                SessionRowView(
                    model: model,
                    theme: theme,
                    record: record,
                    showsProjectChip: false
                )
            }
        }
        .padding(.horizontal, 3)
        .padding(.bottom, 4)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.background.opacity(0.55))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(theme.text.opacity(0.07), lineWidth: 1)
                )
        )
    }

    private var sectionHeader: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(theme.font(size: 10).weight(.semibold))
                .foregroundColor(theme.text.opacity(style == .cards ? 0.7 : 0.55))
                .lineLimit(1)
            Text("\(records.count)")
                .font(theme.font(size: 9))
                .foregroundColor(theme.text.opacity(0.4))
            Spacer(minLength: 0)
        }
    }
}
