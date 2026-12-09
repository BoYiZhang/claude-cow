import Foundation
import Testing
@testable import ClaudeCowCore

@Suite("回填打分")
struct BackfillScoringTests {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    @Test("名称与 aiTitle 完全相同 +100")
    func exactTitleMatchGives100() {
        let score = BackfillService.score(
            name: "✳ Refactor the parser",
            aiTitle: "Refactor the parser",
            transcriptContainsPrompt: false,
            transcriptModTime: nil,
            firstTimestamp: nil,
            processStart: start
        )
        #expect(score == 100)
    }

    @Test("名称包含 aiTitle +60")
    func titleContainsGives60() {
        let score = BackfillService.score(
            name: "Working on parser — Claude",
            aiTitle: "parser",
            transcriptContainsPrompt: false,
            transcriptModTime: nil,
            firstTimestamp: nil,
            processStart: start
        )
        #expect(score == 60)
    }

    @Test("lastPrompt 命中 +50")
    func promptMatchAdds50() {
        let score = BackfillService.score(
            name: "unrelated",
            aiTitle: nil,
            transcriptContainsPrompt: true,
            transcriptModTime: nil,
            firstTimestamp: nil,
            processStart: start
        )
        #expect(score == 50)
    }

    @Test("时间接近的边界值")
    func timeProximityBoundaries() {
        let atLimit = start.addingTimeInterval(BackfillService.timeProximityWindow)
        let exactly = BackfillService.score(
            name: "x", aiTitle: nil, transcriptContainsPrompt: false,
            transcriptModTime: atLimit, firstTimestamp: nil, processStart: start
        )
        #expect(exactly == 20)

        let overLimit = start.addingTimeInterval(BackfillService.timeProximityWindow + 1)
        let over = BackfillService.score(
            name: "x", aiTitle: nil, transcriptContainsPrompt: false,
            transcriptModTime: overLimit, firstTimestamp: nil, processStart: start
        )
        #expect(over == 0)

        let firstAtLimit = BackfillService.score(
            name: "x", aiTitle: nil, transcriptContainsPrompt: false,
            transcriptModTime: nil, firstTimestamp: atLimit, processStart: start
        )
        #expect(firstAtLimit == 10)

        let firstOverLimit = BackfillService.score(
            name: "x", aiTitle: nil, transcriptContainsPrompt: false,
            transcriptModTime: nil, firstTimestamp: overLimit, processStart: start
        )
        #expect(firstOverLimit == 0)
    }

    @Test("多信号组合达到阈值")
    func combinedSignalsCrossThreshold() {
        // prompt 50 + mtime 20 + first 10 = 80。
        let score = BackfillService.score(
            name: "unrelated",
            aiTitle: nil,
            transcriptContainsPrompt: true,
            transcriptModTime: start.addingTimeInterval(1),
            firstTimestamp: start.addingTimeInterval(2),
            processStart: start
        )
        #expect(score == 80)
        #expect(score >= BackfillService.adoptionThreshold)
    }

    @Test("prompt 前缀截断到 40 字")
    func promptPrefixTruncatesToFortyCharacters() {
        let prompt = String(repeating: "a", count: 60)
        #expect(BackfillService.promptPrefix(prompt)?.count == 40)
        #expect(BackfillService.promptPrefix("   ") == nil)
    }

    @Test("标题归一化去除后缀与状态符号")
    func normalizedTitleStripsSuffixAndStatusGlyph() {
        #expect(BackfillService.normalizedTitle("✳ Claude Code") == "claude code")
        #expect(BackfillService.normalizedTitle("My task — Claude") == "my task")
    }
}
