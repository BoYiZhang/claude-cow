import Foundation

/// 今日 Token 文案格式化。
public enum TokenUsageFormatter {
    /// `<1000` 原样；`<1M` 一位小数 + k；其余一位小数 + m。
    public static func formatCount(_ value: Int) -> String {
        if value < 1_000 {
            return "\(value)"
        }
        if value < 1_000_000 {
            return String(format: "%.1fk", Double(value) / 1_000)
        }
        return String(format: "%.1fm", Double(value) / 1_000_000)
    }

    /// 单行展示今日用量。
    ///
    /// 例：`Token   in 12.3k · out 4.6k · total 99.9k · cache 84%`
    public static func singleLine(_ usage: TokenUsage) -> String {
        let hitRate = Int((usage.cacheHitRate * 100).rounded())
        return "Token   in \(formatCount(usage.inputTokens))"
            + " · out \(formatCount(usage.outputTokens))"
            + " · total \(formatCount(usage.totalTokens))"
            + " · cache \(hitRate)%"
    }
}
