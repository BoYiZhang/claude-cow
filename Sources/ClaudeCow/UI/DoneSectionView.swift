import ClaudeCowCore
import SwiftUI

/// 底部「已完成 (n)」折叠区，展开后按天分组（今天 / 昨天 / M月d日）。
struct DoneSectionView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var theme: ThemeManager
    let records: [SessionRecord]
    /// 仅用于离屏预览时强制展开。
    var forcedExpanded: Bool? = nil

    @AppStorage("doneExpanded") private var expanded = false

    private var isExpanded: Bool {
        forcedExpanded ?? expanded
    }

    private struct DayGroup: Identifiable {
        let day: Date
        let records: [SessionRecord]

        var id: TimeInterval { day.timeIntervalSince1970 }
    }

    private var dayGroups: [DayGroup] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: records) { record in
            calendar.startOfDay(for: record.closedAt ?? record.lastActivityAt)
        }
        return grouped.map { day, items in
            DayGroup(
                day: day,
                records: items.sorted { lhs, rhs in
                    let left = lhs.closedAt ?? lhs.lastActivityAt
                    let right = rhs.closedAt ?? rhs.lastActivityAt
                    return left > right
                }
            )
        }
        .sorted { $0.day > $1.day }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    expanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                    Text("已完成 (\(records.count))")
                        .font(theme.font(size: 10).weight(.semibold))
                    Spacer(minLength: 0)
                }
                .foregroundColor(theme.text.opacity(0.55))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                ForEach(dayGroups) { group in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(dayLabel(group.day))
                                .font(theme.font(size: 9).weight(.semibold))
                                .foregroundColor(theme.text.opacity(0.42))
                            Text("\(group.records.count)")
                                .font(theme.font(size: 9))
                                .foregroundColor(theme.text.opacity(0.3))
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 7)
                        .padding(.bottom, 1)

                        ForEach(group.records) { record in
                            SessionRowView(
                                model: model,
                                theme: theme,
                                record: record
                            )
                        }
                    }
                }
            }
        }
    }

    private func dayLabel(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) {
            return "今天"
        }
        if calendar.isDateInYesterday(day) {
            return "昨天"
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 EEE"
        return formatter.string(from: day)
    }
}
