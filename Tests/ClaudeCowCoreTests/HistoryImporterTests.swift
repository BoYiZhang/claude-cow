import Foundation
import Testing
@testable import ClaudeCowCore

@Suite("HistoryImporter")
struct HistoryImporterTests {
    private let sessionId = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"

    @Test("导入最近对话为 done 记录")
    func importsRecentConversationsAsDone() throws {
        let temp = TempPaths()
        let cwd = "/tmp/claude-cow-history-import"
        try writeTranscript(
            projectsRoot: temp.projectsRoot(),
            cwd: cwd,
            sessionId: sessionId,
            title: "History import",
            prompt: "Import this",
            model: "deepseek-v4-flash"
        )
        let store = TestSupport.makeStore(temp.paths)
        let importer = HistoryImporter(
            paths: temp.paths,
            store: store,
            reader: TranscriptReader(projectsRoot: temp.projectsRoot())
        )

        importer.run()

        #expect(store.records.count == 1)
        let record = try #require(store.records.first)
        #expect(record.id == sessionId)
        #expect(record.sessionId == sessionId)
        #expect(record.status == .done)
        #expect(record.closeReason == .sessionEnd)
        #expect(record.source == .backfill)
        #expect(record.autoTitle == "History import")
        #expect(record.lastPrompt == "Import this")
        #expect(record.model == "deepseek-v4-flash")
        #expect(record.cwd == cwd)
        #expect(record.groupKey == "dir:" + cwd)
        #expect(record.groupTitle == "claude-cow-history-import")
        #expect(record.transcriptPath?.hasSuffix("\(sessionId).jsonl") == true)
        #expect(record.lastEventAtMs > 0)
    }

    @Test("活跃会话被跳过")
    func skipsActiveSessions() throws {
        let temp = TempPaths()
        let cwd = "/tmp/claude-cow-history-active"
        try writeTranscript(
            projectsRoot: temp.projectsRoot(),
            cwd: cwd,
            sessionId: sessionId,
            title: "Should stay active",
            prompt: "Keep running"
        )
        let store = TestSupport.makeStore(temp.paths)
        store.upsertBackfill([
            SessionRecord(
                id: sessionId,
                sessionId: sessionId,
                autoTitle: "Existing active",
                createdAt: TestSupport.date(ms: 1_700_000_000_000),
                status: .active,
                source: .hook
            )
        ])
        let importer = HistoryImporter(
            paths: temp.paths,
            store: store,
            reader: TranscriptReader(projectsRoot: temp.projectsRoot())
        )

        importer.run()

        #expect(store.records.count == 1)
        let record = try #require(store.records.first)
        #expect(record.status == .active)
        #expect(record.source == .hook)
        #expect(record.autoTitle == "Existing active")
    }

    @Test("重复导入不产生重复记录")
    func repeatedRunsDoNotDuplicate() throws {
        let temp = TempPaths()
        try writeTranscript(
            projectsRoot: temp.projectsRoot(),
            cwd: "/tmp/claude-cow-history-repeat",
            sessionId: sessionId,
            title: "Repeat import",
            prompt: "Only once"
        )
        let store = TestSupport.makeStore(temp.paths)
        let importer = HistoryImporter(
            paths: temp.paths,
            store: store,
            reader: TranscriptReader(projectsRoot: temp.projectsRoot())
        )

        importer.run()
        importer.run()

        #expect(store.records.count == 1)
        #expect(store.records.first?.sessionId == sessionId)
    }

    @Test("无效 sessionId 的 transcript 被忽略")
    func ignoresInvalidSessionId() throws {
        let temp = TempPaths()
        let directory = temp.projectsRoot()
            .appendingPathComponent(TranscriptReader.slug(for: "/tmp/claude-cow-history-invalid"))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let transcript = directory.appendingPathComponent("not-a-session.jsonl")
        try #"{"type":"ai-title","title":"Invalid id"}"#
            .write(to: transcript, atomically: true, encoding: .utf8)
        let store = TestSupport.makeStore(temp.paths)
        let importer = HistoryImporter(
            paths: temp.paths,
            store: store,
            reader: TranscriptReader(projectsRoot: temp.projectsRoot())
        )

        importer.run()

        #expect(store.records.isEmpty)
    }

    // MARK: - Helpers

    private func writeTranscript(
        projectsRoot: URL,
        cwd: String,
        sessionId: String,
        title: String,
        prompt: String,
        model: String? = nil
    ) throws {
        let directory = projectsRoot.appendingPathComponent(TranscriptReader.slug(for: cwd))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let transcript = directory.appendingPathComponent("\(sessionId).jsonl")
        var lines = [
            #"{"type":"user","timestamp":"2026-12-09T10:00:00.000Z","sessionId":"\#(sessionId)","cwd":"\#(cwd)"}"#,
        ]
        if let model {
            lines.append(
                #"{"type":"assistant","timestamp":"2026-12-09T10:01:00.000Z","sessionId":"\#(sessionId)","cwd":"\#(cwd)","message":{"model":"\#(model)"}}"#
            )
        }
        lines.append(#"{"type":"ai-title","title":"\#(title)","sessionId":"\#(sessionId)"}"#)
        lines.append(#"{"type":"last-prompt","lastPrompt":"\#(prompt)","sessionId":"\#(sessionId)"}"#)
        try lines.joined(separator: "\n").write(to: transcript, atomically: true, encoding: .utf8)
    }
}
