import Foundation

/// 一段用量汇总（四类 token 均为累加值）。
public struct TokenUsage: Equatable, Sendable {
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheWriteTokens: Int
    public var cacheReadTokens: Int

    public init(
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        cacheWriteTokens: Int = 0,
        cacheReadTokens: Int = 0
    ) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.cacheReadTokens = cacheReadTokens
    }

    public var totalTokens: Int {
        inputTokens + outputTokens + cacheWriteTokens + cacheReadTokens
    }

    /// 缓存命中率：读缓存 /（输入 + 写缓存 + 读缓存），分母为 0 时返回 0。
    public var cacheHitRate: Double {
        let denominator = inputTokens + cacheWriteTokens + cacheReadTokens
        guard denominator > 0 else { return 0 }
        return Double(cacheReadTokens) / Double(denominator)
    }

    public static let zero = TokenUsage()
}
