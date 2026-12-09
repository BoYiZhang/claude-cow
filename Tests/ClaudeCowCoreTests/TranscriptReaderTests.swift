import Foundation
import Testing
@testable import ClaudeCowCore

@Suite("TranscriptReader")
struct TranscriptReaderTests {
    @Test("cwd -> slug 映射")
    func slugMapping() {
        #expect(TranscriptReader.slug(for: "/Users/example/My.Project") == "-Users-example-My-Project")
        #expect(TranscriptReader.slug(for: "/workspace/claude-cow") == "-workspace-claude-cow")
        #expect(TranscriptReader.slug(for: "/workspace/") == "-workspace")
    }

    @Test("尾部解析 ai-title / last-prompt / 首时间戳")
    func tailParsesAiTitleAndLastPrompt() throws {
        let temp = TempPaths()
        let root = temp.projectsRoot()
        let cwd = "/Users/tester/Demo.Project"
        let directory = root.appendingPathComponent(TranscriptReader.slug(for: cwd))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let transcript = directory.appendingPathComponent("abc.jsonl")
        let content = """
        {"type":"user","timestamp":"2026-12-09T10:00:00.000Z","sessionId":"aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"}
        {"type":"assistant","timestamp":"2026-12-09T10:01:00.000Z"}
        {"type":"ai-title","title":"Refactor the parser"}
        {"type":"last-prompt","lastPrompt":"Fix the bug in parser"}
        """
        try content.write(to: transcript, atomically: true, encoding: .utf8)

        let reader = TranscriptReader(projectsRoot: root)
        let recent = reader.recentTranscripts(cwd: cwd)
        #expect(recent.count == 1)
        let info = try #require(recent.first)
        #expect(info.aiTitle == "Refactor the parser")
        #expect(info.lastPrompt == "Fix the bug in parser")
        #expect(info.sessionId == "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee")
        let first = try #require(info.firstTimestamp)
        let expected = try #require(ISO8601DateFormatter().date(from: "2026-12-09T10:00:00Z"))
        #expect(abs(first.timeIntervalSince1970 - expected.timeIntervalSince1970) < 0.001)
        #expect(reader.contains("Fix the bug", inTranscriptAt: transcript))
    }

    @Test("尾部解析 assistant 记录的 message.model")
    func tailParsesAssistantModel() throws {
        let temp = TempPaths()
        let root = temp.projectsRoot()
        let cwd = "/Users/tester/Model.Project"
        let directory = root.appendingPathComponent(TranscriptReader.slug(for: cwd))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let transcript = directory.appendingPathComponent("model.jsonl")
        let content = """
        {"type":"user","timestamp":"2026-12-09T10:00:00.000Z","sessionId":"aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"}
        {"type":"assistant","message":{"model":"deepseek-v4-flash"}}
        {"type":"ai-title","title":"Model test"}
        {"type":"last-prompt","lastPrompt":"show model"}
        """
        try content.write(to: transcript, atomically: true, encoding: .utf8)

        let reader = TranscriptReader(projectsRoot: root)
        let info = try #require(reader.recentTranscripts(cwd: cwd).first)
        #expect(info.model == "deepseek-v4-flash")
    }

    @Test("尾部没有 assistant 记录时 model 为 nil")
    func tailWithoutAssistantHasNoModel() throws {
        let temp = TempPaths()
        let root = temp.projectsRoot()
        let cwd = "/Users/tester/NoModel.Project"
        let directory = root.appendingPathComponent(TranscriptReader.slug(for: cwd))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let transcript = directory.appendingPathComponent("no-model.jsonl")
        let content = """
        {"type":"user","timestamp":"2026-12-09T10:00:00.000Z","sessionId":"aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"}
        {"type":"ai-title","title":"No model"}
        {"type":"last-prompt","lastPrompt":"no model here"}
        """
        try content.write(to: transcript, atomically: true, encoding: .utf8)

        let reader = TranscriptReader(projectsRoot: root)
        let info = try #require(reader.recentTranscripts(cwd: cwd).first)
        #expect(info.model == nil)
    }

    @Test("按修改时间倒序并限制数量")
    func recentTranscriptsSortedByModificationDateAndLimited() throws {
        let temp = TempPaths()
        let root = temp.projectsRoot()
        let cwd = "/Users/tester/Ordered"
        let directory = root.appendingPathComponent(TranscriptReader.slug(for: cwd))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let older = directory.appendingPathComponent("older.jsonl")
        let newer = directory.appendingPathComponent("newer.jsonl")
        try #"{"type":"ai-title","title":"Old"}"#.write(to: older, atomically: true, encoding: .utf8)
        try #"{"type":"ai-title","title":"New"}"#.write(to: newer, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_000_000)],
            ofItemAtPath: older.path
        )
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 2_000_000)],
            ofItemAtPath: newer.path
        )

        let reader = TranscriptReader(projectsRoot: root)
        let limited = reader.recentTranscripts(cwd: cwd, limit: 1)
        #expect(limited.count == 1)
        #expect(limited.first?.aiTitle == "New")
    }

    @Test("不存在的项目目录返回空")
    func missingProjectDirectoryReturnsEmpty() {
        let temp = TempPaths()
        let reader = TranscriptReader(projectsRoot: temp.projectsRoot())
        #expect(reader.recentTranscripts(cwd: "/does/not/exist").isEmpty)
    }

    @Test("忽略 synthetic 模型，使用最近的真实模型")
    func ignoresSyntheticModel() throws {
        let temp = TempPaths()
        let root = temp.projectsRoot()
        let cwd = "/Users/tester/Synthetic.Project"
        let directory = root.appendingPathComponent(TranscriptReader.slug(for: cwd))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let transcript = directory.appendingPathComponent("synthetic.jsonl")
        let content = """
        {"type":"user","timestamp":"2026-12-09T10:00:00.000Z","sessionId":"aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"}
        {"type":"assistant","message":{"model":"deepseek-v4-flash"}}
        {"type":"assistant","message":{"model":"<synthetic>"}}
        {"type":"ai-title","title":"Synthetic"}
        {"type":"last-prompt","lastPrompt":"synthetic test"}
        """
        try content.write(to: transcript, atomically: true, encoding: .utf8)

        let reader = TranscriptReader(projectsRoot: root)
        let info = try #require(reader.recentTranscripts(cwd: cwd).first)
        #expect(info.model == "deepseek-v4-flash")
    }

    @Test("contains 严格限制读取字节数")
    func containsRespectsMaxBytes() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("transcript-\(UUID().uuidString).jsonl")
        let content = String(repeating: "a", count: 10_000) + "\nNEEDLE\n"
        try content.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }

        let reader = TranscriptReader()
        #expect(reader.contains("NEEDLE", inTranscriptAt: url, maxBytes: 1_000) == false)
        #expect(reader.contains("NEEDLE", inTranscriptAt: url, maxBytes: 20_000) == true)
    }

    @Test("recentConversations 只返回时间窗口内的有效对话")
    func recentConversationsFiltersByWindowAndContent() throws {
        let temp = TempPaths()
        let root = temp.projectsRoot()
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let insideCwd = "/Users/tester/Inside"
        let insideDir = root.appendingPathComponent(TranscriptReader.slug(for: insideCwd))
        let outsideDir = root.appendingPathComponent(TranscriptReader.slug(for: "/Users/tester/Outside"))
        try FileManager.default.createDirectory(at: insideDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)

        let sessionId = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
        let inside = insideDir.appendingPathComponent("\(sessionId).jsonl")
        try """
        {"type":"user","timestamp":"2027-01-14T10:00:00.000Z","sessionId":"\(sessionId)"}
        {"type":"assistant","timestamp":"2027-01-14T10:01:00.000Z","cwd":"\(insideCwd)","message":{"model":"deepseek-v4-flash"}}
        {"type":"ai-title","title":"Inside title","sessionId":"\(sessionId)"}
        {"type":"last-prompt","lastPrompt":"Inside prompt","sessionId":"\(sessionId)"}
        """.write(to: inside, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-86_400)],
            ofItemAtPath: inside.path
        )

        let outside = outsideDir.appendingPathComponent("bbbbbbbb-cccc-dddd-eeee-ffffffffffff.jsonl")
        try #"{"type":"ai-title","title":"Too old"}"#.write(to: outside, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-10 * 86_400)],
            ofItemAtPath: outside.path
        )

        // 空壳文件（无标题 / 无 prompt）不应导入。
        let empty = insideDir.appendingPathComponent("cccccccc-dddd-eeee-ffff-000000000000.jsonl")
        try #"{"type":"user","timestamp":"2027-01-14T10:00:00.000Z"}"#
            .write(to: empty, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-3_600)],
            ofItemAtPath: empty.path
        )

        let reader = TranscriptReader(projectsRoot: root)
        let results = reader.recentConversations(days: 7, now: now)
        #expect(results.count == 1)
        let info = try #require(results.first)
        #expect(info.sessionId == sessionId)
        #expect(info.cwd == insideCwd)
        #expect(info.model == "deepseek-v4-flash")
        #expect(info.aiTitle == "Inside title")
        #expect(info.lastPrompt == "Inside prompt")
    }

    @Test("recentConversations 按 mtime 倒序并限制数量")
    func recentConversationsSortedAndLimited() throws {
        let temp = TempPaths()
        let root = temp.projectsRoot()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let directory = root.appendingPathComponent(TranscriptReader.slug(for: "/Users/tester/Ordered"))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let fixtures: [(name: String, title: String, age: TimeInterval)] = [
            ("newest", "Newest", -3_600),
            ("middle", "Middle", -7_200),
            ("oldest", "Oldest", -10_800),
        ]
        for fixture in fixtures {
            let url = directory.appendingPathComponent("\(fixture.name).jsonl")
            try #"{"type":"ai-title","title":"\#(fixture.title)"}"#
                .write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.modificationDate: now.addingTimeInterval(fixture.age)],
                ofItemAtPath: url.path
            )
        }

        let reader = TranscriptReader(projectsRoot: root)
        let all = reader.recentConversations(days: 7, now: now)
        #expect(all.map(\.aiTitle) == ["Newest", "Middle", "Oldest"])

        let limited = reader.recentConversations(days: 7, limit: 2, now: now)
        #expect(limited.map(\.aiTitle) == ["Newest", "Middle"])
    }

    @Test("recentConversations 缺少 cwd 时从项目目录 slug 兜底")
    func recentConversationsFallsBackToSlugCWD() throws {
        let temp = TempPaths()
        let root = temp.projectsRoot()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let cwd = "/workspace/demo"
        let directory = root.appendingPathComponent(TranscriptReader.slug(for: cwd))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let transcript = directory.appendingPathComponent("dddddddd-eeee-ffff-0000-111111111111.jsonl")
        try #"{"type":"ai-title","title":"Slug fallback"}"#
            .write(to: transcript, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-60)],
            ofItemAtPath: transcript.path
        )

        let reader = TranscriptReader(projectsRoot: root)
        let info = try #require(reader.recentConversations(days: 7, now: now).first)
        #expect(info.cwd == cwd)
        #expect(info.sessionId == "dddddddd-eeee-ffff-0000-111111111111")
    }
}
