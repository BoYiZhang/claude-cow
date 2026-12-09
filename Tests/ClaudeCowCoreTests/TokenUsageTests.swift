import Foundation
import Testing
@testable import ClaudeCowCore

@Suite("Token 用量")
struct TokenUsageServiceTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private var now: Date {
        date("2026-03-10T12:00:00.000Z")
    }

    @Test("汇总当天四类 token，跨项目与模型累加")
    func aggregatesFourCategoriesAcrossProjectsAndModels() throws {
        let root = try makeRoot()
        _ = try writeTranscript(
            root: root,
            project: "project-a",
            name: "a.jsonl",
            lines: [
                assistantLine(input: 100, output: 20, cacheWrite: 30, cacheRead: 40, model: "model-a"),
                userLine(),
            ]
        )
        _ = try writeTranscript(
            root: root,
            project: "project-b",
            name: "b.jsonl",
            lines: [
                assistantLine(input: 10, output: 2, cacheWrite: 3, cacheRead: 4, model: "model-b")
            ]
        )

        let usage = TokenUsageService(transcriptRoot: root, calendar: calendar).todayUsage(now: now)

        #expect(usage.inputTokens == 110)
        #expect(usage.outputTokens == 22)
        #expect(usage.cacheWriteTokens == 33)
        #expect(usage.cacheReadTokens == 44)
        #expect(usage.totalTokens == 209)
        #expect(abs(usage.cacheHitRate - 44.0 / 187.0) < 0.0001)
    }

    @Test("只统计当天 timestamp，并按文件修改时间跳过历史文件")
    func filtersByTimestampAndFileModificationDate() throws {
        let root = try makeRoot()
        _ = try writeTranscript(
            root: root,
            project: "project-a",
            name: "today.jsonl",
            lines: [
                assistantLine(input: 100, output: 10, cacheWrite: 1, cacheRead: 2, timestamp: "2026-03-10T01:00:00.000Z"),
                assistantLine(input: 200, output: 20, cacheWrite: 2, cacheRead: 4, timestamp: "2026-03-09T23:59:59.000Z"),
            ]
        )
        // 文件本身是昨天修改的，即使内部有今天的时间戳也不扫描。
        _ = try writeTranscript(
            root: root,
            project: "project-b",
            name: "stale.jsonl",
            lines: [
                assistantLine(input: 300, output: 30, cacheWrite: 3, cacheRead: 6, timestamp: "2026-03-10T02:00:00.000Z")
            ],
            modified: date("2026-03-09T12:00:00.000Z")
        )

        let usage = TokenUsageService(transcriptRoot: root, calendar: calendar).todayUsage(now: now)

        #expect(usage.inputTokens == 100)
        #expect(usage.outputTokens == 10)
        #expect(usage.cacheWriteTokens == 1)
        #expect(usage.cacheReadTokens == 2)
    }

    @Test("缺失 usage 字段按 0 处理")
    func treatsMissingFieldsAsZero() throws {
        let root = try makeRoot()
        _ = try writeTranscript(
            root: root,
            project: "project-a",
            name: "partial.jsonl",
            lines: [
                """
                {"type":"assistant","timestamp":"2026-03-10T03:00:00.000Z","message":{"model":"m","usage":{"input_tokens":7}}}
                """
            ]
        )

        let usage = TokenUsageService(transcriptRoot: root, calendar: calendar).todayUsage(now: now)

        #expect(usage.inputTokens == 7)
        #expect(usage.outputTokens == 0)
        #expect(usage.cacheWriteTokens == 0)
        #expect(usage.cacheReadTokens == 0)
    }

    @Test("目录不存在或没有数据返回全 0")
    func returnsZeroWithoutData() throws {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("missing-\(UUID().uuidString)", isDirectory: true)
        #expect(
            TokenUsageService(transcriptRoot: missing, calendar: calendar).todayUsage(now: now)
                == .zero
        )

        let root = try makeRoot()
        #expect(
            TokenUsageService(transcriptRoot: root, calendar: calendar).todayUsage(now: now)
                == .zero
        )
    }

    // MARK: - 辅助

    private func makeRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("TokenUsageTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    private func writeTranscript(
        root: URL,
        project: String,
        name: String,
        lines: [String],
        modified: Date? = nil
    ) throws -> URL {
        let directory = root.appendingPathComponent(project, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        try FileManager.default.setAttributes(
            [.modificationDate: modified ?? now],
            ofItemAtPath: url.path
        )
        return url
    }

    private func assistantLine(
        input: Int,
        output: Int,
        cacheWrite: Int,
        cacheRead: Int,
        model: String = "model",
        timestamp: String = "2026-03-10T04:00:00.000Z"
    ) -> String {
        """
        {"type":"assistant","timestamp":"\(timestamp)","message":{"model":"\(model)","usage":{"input_tokens":\(input),"output_tokens":\(output),"cache_creation_input_tokens":\(cacheWrite),"cache_read_input_tokens":\(cacheRead)}}}
        """
    }

    private func userLine() -> String {
        """
        {"type":"user","timestamp":"2026-03-10T04:00:01.000Z","message":{"role":"user","content":"hello"}}
        """
    }

    private func date(_ value: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value)!
    }
}

@Suite("Token 格式化")
struct TokenUsageFormatterTests {
    @Test("数量单位格式化")
    func formatsCounts() {
        #expect(TokenUsageFormatter.formatCount(0) == "0")
        #expect(TokenUsageFormatter.formatCount(999) == "999")
        #expect(TokenUsageFormatter.formatCount(1_000) == "1.0k")
        #expect(TokenUsageFormatter.formatCount(12_345) == "12.3k")
        #expect(TokenUsageFormatter.formatCount(999_999) == "1000.0k")
        #expect(TokenUsageFormatter.formatCount(1_000_000) == "1.0m")
        #expect(TokenUsageFormatter.formatCount(2_500_000) == "2.5m")
    }

    @Test("单行展示用量与缓存命中率")
    func formatsSingleLineWithAndWithoutCacheWrite() {
        let withWrite = TokenUsage(
            inputTokens: 150,
            outputTokens: 10,
            cacheWriteTokens: 10,
            cacheReadTokens: 400
        )
        #expect(
            TokenUsageFormatter.singleLine(withWrite)
                == "Token   in 150 · out 10 · total 570 · cache 71%"
        )

        let withoutWrite = TokenUsage(
            inputTokens: 150,
            outputTokens: 10,
            cacheWriteTokens: 0,
            cacheReadTokens: 400
        )
        #expect(
            TokenUsageFormatter.singleLine(withoutWrite)
                == "Token   in 150 · out 10 · total 560 · cache 73%"
        )

        let formatted = TokenUsage(
            inputTokens: 12_300,
            outputTokens: 4_600,
            cacheWriteTokens: 3_000,
            cacheReadTokens: 80_000
        )
        #expect(
            TokenUsageFormatter.singleLine(formatted)
                == "Token   in 12.3k · out 4.6k · total 99.9k · cache 84%"
        )
    }

    @Test("空用量命中率为 0")
    func zeroUsageHasZeroHitRate() {
        #expect(TokenUsage.zero.cacheHitRate == 0)
        #expect(
            TokenUsageFormatter.singleLine(.zero)
                == "Token   in 0 · out 0 · total 0 · cache 0%"
        )
    }
}
