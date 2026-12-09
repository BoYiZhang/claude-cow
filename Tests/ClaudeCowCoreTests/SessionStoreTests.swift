import Foundation
import Testing
@testable import ClaudeCowCore

@Suite("SessionStore 状态机")
struct SessionStoreTests {
    private let sid = "11111111-2222-3333-4444-555555555555"
    private let t0: Int64 = 1_700_000_000_000

    @Test("新会话插入 active")
    func newSessionStartInsertsActiveRecord() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0, sessionId: sid,
            source: "startup", tty: "ttys001", cwd: "/tmp/project",
            transcriptPath: "/tmp/project/\(sid).jsonl"
        )

        #expect(store.processPendingEvents() == 1)
        let records = store.records
        #expect(records.count == 1)
        let record = try #require(records.first)
        #expect(record.id == sid)
        #expect(record.sessionId == sid)
        #expect(record.status == .active)
        #expect(record.source == .hook)
        #expect(record.tty == "/dev/ttys001")
        #expect(record.cwd == "/tmp/project")
        #expect(record.lastEventAtMs == t0)
        #expect(abs(record.openedAt.timeIntervalSince1970 - Double(t0) / 1000) < 0.001)
        #expect(TestSupport.spoolFiles(paths).isEmpty)
    }

    @Test("Hook 事件映射终端类型")
    func appliesTerminalKindFromHookEvent() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        let itermId = "22222222-2222-4222-8222-222222222222"
        let unknownId = "33333333-3333-4333-8333-333333333333"

        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0, sessionId: sid,
            source: "startup", termProgram: "Apple_Terminal"
        )
        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0, sessionId: itermId,
            source: "startup", termProgram: "iTerm.app"
        )
        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0, sessionId: unknownId,
            source: "startup", termProgram: "vscode"
        )
        #expect(store.processPendingEvents() == 3)

        let appleTerminal = try #require(store.records.first { $0.id == sid })
        #expect(appleTerminal.terminalKind == .appleTerminal)

        let iterm = try #require(store.records.first { $0.id == itermId })
        #expect(iterm.terminalKind == .iterm2)

        let unknown = try #require(store.records.first { $0.id == unknownId })
        #expect(unknown.terminalKind == .unknown)
    }

    @Test("重启后保留终端类型")
    func persistsTerminalKindAcrossLoad() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0, sessionId: sid,
            source: "startup", termProgram: "Apple_Terminal"
        )
        #expect(store.processPendingEvents() == 1)
        store.save()

        let reloaded = TestSupport.makeStore(paths)
        let record = try #require(reloaded.records.first { $0.id == sid })
        #expect(record.terminalKind == .appleTerminal)
    }

    @Test("跨终端继承的 ITERM_SESSION_ID 不触发窗格接管")
    func crossTerminalLeakedITermIDDoesNotTakeOver() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        let uuid = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
        let pane = "w2t0p0:\(uuid)"
        let itermSession = "aaaaaaaa-1111-4111-8111-111111111111"
        let terminalSession = "bbbbbbbb-2222-4222-8222-222222222222"

        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0, sessionId: itermSession,
            source: "startup", tty: "ttys002", cwd: "/tmp/project",
            itermSessionId: pane, termProgram: "iTerm.app"
        )
        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0 + 1000, sessionId: terminalSession,
            source: "startup", tty: "ttys006", cwd: "/tmp/project",
            itermSessionId: pane, termProgram: "Apple_Terminal"
        )
        #expect(store.processPendingEvents() == 2)

        let records = store.records
        #expect(records.count == 2)
        let itermRecord = try #require(records.first { $0.id == itermSession })
        let terminalRecord = try #require(records.first { $0.id == terminalSession })
        #expect(itermRecord.status == .active)
        #expect(itermRecord.terminalKind == .iterm2)
        #expect(terminalRecord.status == .active)
        #expect(terminalRecord.closeReason == nil)
        #expect(terminalRecord.terminalKind == .appleTerminal)
        #expect(terminalRecord.itermUUID == nil)
        #expect(terminalRecord.itermSessionKey == nil)
        #expect(!records.contains { $0.closeReason == .replaced })
    }

    @Test("终端切换到未适配终端时降级为 unknown 并清除 iTerm 身份")
    func terminalProgramChangeDowngradesToUnknown() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        let uuid = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
        let pane = "w2t0p0:\(uuid)"

        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0, sessionId: sid,
            source: "startup", tty: "ttys002",
            itermSessionId: pane, termProgram: "iTerm.app"
        )
        #expect(store.processPendingEvents() == 1)
        let initial = try #require(store.records.first)
        #expect(initial.terminalKind == .iterm2)
        #expect(initial.itermUUID != nil)
        #expect(initial.itermSessionKey != nil)

        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0 + 1000, sessionId: sid,
            source: "startup", tty: "ttys002",
            itermSessionId: pane, termProgram: "vscode"
        )
        #expect(store.processPendingEvents() == 1)

        let record = try #require(store.records.first)
        #expect(record.terminalKind == .unknown)
        #expect(record.itermUUID == nil)
        #expect(record.itermSessionKey == nil)
    }

    @Test("回填为缺少终端类型的 Hook 记录补齐 iTerm2")
    func backfillRepairsUnknownTerminalKind() throws {
        let temp = TempPaths()
        let paths = temp.paths
        paths.ensureDirectories(createSpool: false)
        let uuid = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
        // 旧版持久化数据缺少 terminalKind 字段，解码后 raw 为 nil。
        let json = """
        {
          "version": 1,
          "records": [
            {
              "id": "\(sid)",
              "sessionId": "\(sid)",
              "tty": "/dev/ttys001",
              "autoTitle": "Legacy hook session",
              "createdAt": 1700000000000,
              "openedAt": 1700000000000,
              "lastActivityAt": 1700000000000,
              "status": "active",
              "pinned": false,
              "manuallyDone": false,
              "source": "hook",
              "lastEventAtMs": 1700000000000,
              "missingTicks": 0,
              "resumeCount": 0
            }
          ]
        }
        """
        try Data(json.utf8).write(to: paths.stateFile)
        let store = TestSupport.makeStore(paths)
        let legacy = try #require(store.records.first)
        #expect(legacy.terminalKind == .unknown)
        #expect(!legacy.hasExplicitTerminalKind)

        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                itermUUID: uuid,
                terminalKind: .iterm2,
                source: .backfill
            )
        ])

        let record = try #require(store.records.first)
        #expect(record.terminalKind == .iterm2)
    }

    @Test("回填不覆盖显式 unknown")
    func backfillDoesNotOverrideExplicitUnknown() throws {
        let temp = TempPaths()
        let store = TestSupport.makeStore(temp.paths)
        let uuid = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"

        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                itermUUID: uuid,
                terminalKind: .unknown,
                tty: "/dev/ttys001",
                autoTitle: "Explicit unknown",
                source: .hook
            )
        ])
        #expect(store.records.first?.hasExplicitTerminalKind == true)

        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                itermUUID: uuid,
                terminalKind: .iterm2,
                tty: "/dev/ttys001",
                source: .backfill
            )
        ])

        let record = try #require(store.records.first)
        #expect(record.terminalKind == .unknown)
    }

    @Test("非 Hook 回填不覆盖显式 unknown")
    func backfillDoesNotOverrideExplicitUnknownForNonHookRecord() throws {
        let temp = TempPaths()
        let store = TestSupport.makeStore(temp.paths)
        let uuid = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"

        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                terminalKind: .unknown,
                tty: "/dev/ttys001",
                autoTitle: "Explicit unknown",
                source: .backfill
            )
        ])
        #expect(store.records.first?.hasExplicitTerminalKind == true)

        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                itermUUID: uuid,
                terminalKind: .iterm2,
                tty: "/dev/ttys001",
                source: .backfill
            )
        ])

        let record = try #require(store.records.first)
        #expect(record.terminalKind == .unknown)
    }

    @Test("SessionEnd 按事件补全终端类型")
    func sessionEndLearnsTerminalKindFromEvent() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)

        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0, sessionId: sid,
            source: "startup"
        )
        #expect(store.processPendingEvents() == 1)
        let started = try #require(store.records.first)
        #expect(started.terminalKind == .unknown)
        #expect(started.tty == nil)

        try TestSupport.writeEvent(
            paths: paths, event: "session_end", eventAtMs: t0 + 1000, sessionId: sid,
            tty: "ttys006", termProgram: "Apple_Terminal"
        )
        #expect(store.processPendingEvents() == 1)

        let record = try #require(store.records.first)
        #expect(record.terminalKind == .appleTerminal)
        #expect(record.tty == "/dev/ttys006")
        #expect(record.itermUUID == nil)
        #expect(record.itermSessionKey == nil)
        #expect(record.status == .active)
    }

    @Test("resume 刷新 openedAt / resumeCount 并清 done")
    func resumeRefreshesOpenedAtAndClearsDone() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        try TestSupport.writeEvent(paths: paths, event: "session_start", eventAtMs: t0, sessionId: sid, source: "startup")
        #expect(store.processPendingEvents() == 1)
        // 保留标题，避免会话完成时被当作空壳清理。
        store.setTitle(id: sid, title: "Keep")

        try TestSupport.writeEvent(paths: paths, event: "session_start", eventAtMs: t0 + 1000, sessionId: sid, source: "resume")
        #expect(store.processPendingEvents() == 1)
        var record = try #require(store.records.first)
        #expect(record.resumeCount == 1)
        #expect(abs(record.openedAt.timeIntervalSince1970 - Double(t0 + 1000) / 1000) < 0.001)

        try TestSupport.writeEvent(paths: paths, event: "session_end", eventAtMs: t0 + 2000, sessionId: sid, reason: "prompt_input_exit")
        #expect(store.processPendingEvents() == 1)
        record = try #require(store.records.first)
        #expect(record.status == .done)
        #expect(record.closeReason == .sessionEnd)

        try TestSupport.writeEvent(paths: paths, event: "session_start", eventAtMs: t0 + 3000, sessionId: sid, source: "resume")
        #expect(store.processPendingEvents() == 1)
        record = try #require(store.records.first)
        #expect(record.status == .active)
        #expect(record.closedAt == nil)
        #expect(record.closeReason == nil)
        #expect(record.resumeCount == 2)
    }

    @Test("乱序的旧 SessionEnd 被忽略")
    func staleSessionEndIsIgnored() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        try TestSupport.writeEvent(paths: paths, event: "session_start", eventAtMs: t0, sessionId: sid, source: "startup")
        #expect(store.processPendingEvents() == 1)

        try TestSupport.writeEvent(paths: paths, event: "session_end", eventAtMs: t0 - 5000, sessionId: sid)
        #expect(store.processPendingEvents() == 1)

        let record = try #require(store.records.first)
        #expect(record.status == .active)
        #expect(record.closedAt == nil)
    }

    @Test("未知会话的 SessionEnd 被忽略")
    func sessionEndForUnknownSessionIsIgnored() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        try TestSupport.writeEvent(paths: paths, event: "session_end", eventAtMs: t0, sessionId: sid)
        #expect(store.processPendingEvents() == 1)
        #expect(store.records.isEmpty)
    }

    @Test("事件按 eventAtMs 单调去重")
    func eventDedupByMonotonicTimestamp() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        try TestSupport.writeEvent(paths: paths, event: "session_start", eventAtMs: t0, sessionId: sid, source: "resume")
        #expect(store.processPendingEvents() == 1)
        let firstRecord = try #require(store.records.first)
        #expect(firstRecord.resumeCount == 1)

        // 同一时间戳的重复事件被忽略（不会重复累加 resumeCount）。
        try TestSupport.writeEvent(paths: paths, event: "session_start", eventAtMs: t0, sessionId: sid, source: "resume")
        #expect(store.processPendingEvents() == 1)
        let replayed = try #require(store.records.first)
        #expect(replayed.resumeCount == 1)

        try TestSupport.writeEvent(paths: paths, event: "session_start", eventAtMs: t0 + 1, sessionId: sid, source: "resume")
        #expect(store.processPendingEvents() == 1)
        let advanced = try #require(store.records.first)
        #expect(advanced.resumeCount == 2)
    }

    @Test("手动完成不被轮询复活")
    func manualDoneIsNotRevivedByPolling() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        try TestSupport.writeEvent(paths: paths, event: "session_start", eventAtMs: t0, sessionId: sid, source: "startup")
        #expect(store.processPendingEvents() == 1)

        store.markDone(id: sid, manual: true)
        let marked = try #require(store.records.first)
        #expect(marked.closeReason == .manual)

        for _ in 0..<3 {
            store.applyLiveness([
                LivenessResult(recordId: sid, snapshotAvailable: true, sessionFound: false, processRunning: false)
            ])
        }
        let record = try #require(store.records.first)
        #expect(record.status == .done)
        #expect(record.closeReason == .manual)
        #expect(record.manuallyDone)
        #expect(record.missingTicks == 0)
    }

    @Test("连续 2 次缺失才判 windowClosed")
    func pollingClosesAfterTwoMissingTicks() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0, sessionId: sid,
            source: "startup", tty: "ttys001", termProgram: "iTerm.app"
        )
        #expect(store.processPendingEvents() == 1)
        // 保留标题，避免会话完成时被当作空壳清理。
        store.setTitle(id: sid, title: "Keep")

        store.applyLiveness([
            LivenessResult(recordId: sid, snapshotAvailable: true, sessionFound: false, processRunning: true)
        ])
        let firstTick = try #require(store.records.first)
        #expect(firstTick.status == .active)
        #expect(firstTick.missingTicks == 1)

        store.applyLiveness([
            LivenessResult(recordId: sid, snapshotAvailable: true, sessionFound: false, processRunning: true)
        ])
        let closed = try #require(store.records.first)
        #expect(closed.status == .done)
        #expect(closed.closeReason == .windowClosed)
    }

    @Test("iTerm 快照不可用时不按缺失判 done")
    func unavailableSnapshotDoesNotCloseByMissingITerm() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        try TestSupport.writeEvent(paths: paths, event: "session_start", eventAtMs: t0, sessionId: sid, source: "startup")
        #expect(store.processPendingEvents() == 1)
        // 保留标题，避免会话完成时被当作空壳清理。
        store.setTitle(id: sid, title: "Keep")

        for _ in 0..<2 {
            store.applyLiveness([
                LivenessResult(recordId: sid, snapshotAvailable: false, sessionFound: nil, processRunning: true)
            ])
        }
        let stillActive = try #require(store.records.first)
        #expect(stillActive.status == .active)

        for _ in 0..<2 {
            store.applyLiveness([
                LivenessResult(recordId: sid, snapshotAvailable: false, sessionFound: nil, processRunning: false)
            ])
        }
        let record = try #require(store.records.first)
        #expect(record.status == .done)
        #expect(record.closeReason == .processExited)
    }

    @Test("SessionEnd 到达但窗口仍在时保持活跃")
    func sessionEndWithITermIdentityKeepsActive() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0, sessionId: sid,
            source: "startup", tty: "ttys001", termProgram: "iTerm.app"
        )
        #expect(store.processPendingEvents() == 1)

        try TestSupport.writeEvent(
            paths: paths, event: "session_end", eventAtMs: t0 + 2000, sessionId: sid,
            reason: "prompt_input_exit"
        )
        #expect(store.processPendingEvents() == 1)

        let record = try #require(store.records.first)
        #expect(record.status == .active)
        #expect(record.closedAt == nil)
        #expect(record.closeReason == nil)
        #expect(record.sessionEndedAt != nil)
        #expect(abs((record.sessionEndedAt?.timeIntervalSince1970 ?? 0) - Double(t0 + 2000) / 1000) < 0.001)
        #expect(record.lastEventAtMs == t0 + 2000)
    }

    @Test("无 iTerm 身份的 SessionEnd 仍标记完成")
    func sessionEndWithoutITermIdentityMarksDone() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        try TestSupport.writeEvent(paths: paths, event: "session_start", eventAtMs: t0, sessionId: sid, source: "startup")
        #expect(store.processPendingEvents() == 1)
        // 保留标题，避免会话完成时被当作空壳清理。
        store.setTitle(id: sid, title: "Keep")

        try TestSupport.writeEvent(paths: paths, event: "session_end", eventAtMs: t0 + 2000, sessionId: sid)
        #expect(store.processPendingEvents() == 1)

        let record = try #require(store.records.first)
        #expect(record.status == .done)
        #expect(record.closeReason == .sessionEnd)
        #expect(record.closedAt != nil)
        #expect(record.sessionEndedAt == nil)
    }

    @Test("SessionEnd 不复活手动完成的会话")
    func sessionEndDoesNotReviveManuallyDoneRecord() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0, sessionId: sid,
            source: "startup", tty: "ttys001", termProgram: "iTerm.app"
        )
        #expect(store.processPendingEvents() == 1)

        store.markDone(id: sid, manual: true)
        let marked = try #require(store.records.first)
        let closedAt = marked.closedAt

        try TestSupport.writeEvent(paths: paths, event: "session_end", eventAtMs: t0 + 2000, sessionId: sid)
        #expect(store.processPendingEvents() == 1)

        let record = try #require(store.records.first)
        #expect(record.status == .done)
        #expect(record.closeReason == .manual)
        #expect(record.manuallyDone)
        #expect(record.closedAt == closedAt)
        #expect(record.sessionEndedAt == nil)
    }

    @Test("iTerm 窗口存在时进程退出仍保持活跃")
    func iTermSessionPresentKeepsActiveDespiteProcessExit() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0, sessionId: sid,
            source: "startup", tty: "ttys001", termProgram: "iTerm.app"
        )
        #expect(store.processPendingEvents() == 1)

        for _ in 0..<3 {
            store.applyLiveness([
                LivenessResult(recordId: sid, snapshotAvailable: true, sessionFound: true, processRunning: false)
            ])
        }

        let record = try #require(store.records.first)
        #expect(record.status == .active)
        #expect(record.closeReason == nil)
        #expect(record.missingTicks == 0)
    }

    @Test("快照不可用且有 iTerm 身份时不因进程退出判定完成")
    func unavailableSnapshotWithITermIdentityStaysActive() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0, sessionId: sid,
            source: "startup", tty: "ttys001", termProgram: "iTerm.app"
        )
        #expect(store.processPendingEvents() == 1)

        for _ in 0..<3 {
            store.applyLiveness([
                LivenessResult(recordId: sid, snapshotAvailable: false, sessionFound: nil, processRunning: false)
            ])
        }

        let record = try #require(store.records.first)
        #expect(record.status == .active)
        #expect(record.closeReason == nil)
        #expect(record.missingTicks == 0)
    }

    @Test("同 tty synthetic 记录 2 分钟内被真实会话收养")
    func syntheticRecordIsAdoptedWithinTwoMinutes() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        store.upsertBackfill([
            SessionRecord(
                id: "tty:/dev/ttys009",
                tty: "/dev/ttys009",
                titleOverride: "Keep me",
                createdAt: TestSupport.date(ms: t0),
                openedAt: TestSupport.date(ms: t0),
                pinned: true,
                source: .backfill
            )
        ])
        #expect(store.records.count == 1)

        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0 + 60_000,
            sessionId: sid, source: "startup", tty: "/dev/ttys009"
        )
        #expect(store.processPendingEvents() == 1)

        let records = store.records
        #expect(records.count == 1)
        let record = try #require(records.first)
        #expect(record.id == sid)
        #expect(record.sessionId == sid)
        #expect(record.source == .hook)
        #expect(record.pinned)
        #expect(record.titleOverride == "Keep me")
        #expect(record.status == .active)
    }

    @Test("超过 2 分钟的 synthetic 记录不被收养")
    func syntheticRecordIsNotAdoptedAfterTwoMinutes() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        store.upsertBackfill([
            SessionRecord(
                id: "tty:/dev/ttys009",
                tty: "/dev/ttys009",
                autoTitle: "Old synthetic",
                createdAt: TestSupport.date(ms: t0),
                openedAt: TestSupport.date(ms: t0),
                source: .backfill
            )
        ])

        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0 + 180_000,
            sessionId: sid, source: "startup", tty: "/dev/ttys009"
        )
        #expect(store.processPendingEvents() == 1)
        #expect(store.records.count == 2)
    }

    @Test("无法解析的 spool 文件被清理")
    func malformedSpoolFileIsRemoved() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        paths.ensureDirectories()
        try Data("not json".utf8).write(to: paths.spool.appendingPathComponent("0000000000001-bad.json"))

        #expect(store.processPendingEvents() == 0)
        #expect(store.records.isEmpty)
        #expect(TestSupport.spoolFiles(paths).isEmpty)
    }

    @Test("置顶 / 标题 / 分组")
    func togglePinTitleAndCategory() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        try TestSupport.writeEvent(paths: paths, event: "session_start", eventAtMs: t0, sessionId: sid, source: "startup")
        #expect(store.processPendingEvents() == 1)

        store.togglePin(id: sid)
        let pinnedRecord = try #require(store.records.first)
        #expect(pinnedRecord.pinned)

        store.setTitle(id: sid, title: "  My title  ")
        let titled = try #require(store.records.first)
        #expect(titled.titleOverride == "My title")
        #expect(titled.displayTitle == "My title")

        store.setCategory(id: sid, category: "work")
        let grouped = try #require(store.records.first)
        #expect(grouped.groupKey == "user:work")
        #expect(grouped.effectiveGroupTitle == "work")
    }

    @Test("session_start 的 model 写入记录")
    func sessionStartWritesModel() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0, sessionId: sid,
            source: "startup", model: "test-model"
        )
        #expect(store.processPendingEvents() == 1)

        let record = try #require(store.records.first)
        #expect(record.model == "test-model")
    }

    @Test("回填补齐并刷新 model，保留手动字段")
    func backfillMergesModelAndKeepsManualFields() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                tty: "/dev/ttys009",
                titleOverride: "Keep me",
                model: "old-model",
                pinned: true,
                source: .backfill
            )
        ])

        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                tty: "/dev/ttys009",
                model: "new-model",
                source: .backfill
            )
        ])

        let record = try #require(store.records.first)
        #expect(record.model == "new-model")
        #expect(record.titleOverride == "Keep me")
        #expect(record.pinned)
    }

    @Test("回填不覆盖已有的非空 model 为空")
    func backfillWithoutModelKeepsExisting() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                model: "existing-model",
                source: .backfill
            )
        ])
        store.upsertBackfill([
            SessionRecord(id: sid, sessionId: sid, source: .backfill)
        ])

        let record = try #require(store.records.first)
        #expect(record.model == "existing-model")
    }

    @Test("置顶状态跨重启保留")
    func pinnedSurvivesReload() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        let id = "pinned-session"
        store.upsertBackfill([
            SessionRecord(id: id, sessionId: id, pinned: true, source: .backfill)
        ])
        store.save()

        let reloaded = TestSupport.makeStore(paths)
        reloaded.load()
        let record = try #require(reloaded.records.first { $0.id == id })
        #expect(record.pinned)
    }

    @Test("回填更新同一会话的新标签页身份并重新激活")
    func backfillUpdatesResumedTabIdentity() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        let oldUUID = "11111111-1111-4111-8111-111111111111"
        let newUUID = "22222222-2222-4222-8222-222222222222"
        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                itermUUID: oldUUID,
                tty: "/dev/ttys002",
                closedAt: TestSupport.date(ms: t0),
                status: .done,
                closeReason: .windowClosed,
                source: .hook
            )
        ])

        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                itermUUID: newUUID,
                tty: "/dev/ttys001",
                status: .active,
                source: .backfill
            )
        ])

        let record = try #require(store.records.first)
        #expect(record.status == .active)
        #expect(record.itermUUID == newUUID)
        #expect(record.tty == "/dev/ttys001")
    }

    @Test("回填把自动完成的同会话重新激活")
    func backfillReactivatesAutoDoneSession() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        let closedAt = TestSupport.date(ms: t0)
        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                tty: "/dev/ttys009",
                closedAt: closedAt,
                status: .done,
                closeReason: .sessionEnd,
                source: .hook
            )
        ])

        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                tty: "/dev/ttys009",
                status: .active,
                source: .backfill
            )
        ])

        let record = try #require(store.records.first)
        #expect(record.status == .active)
        #expect(record.closedAt == nil)
        #expect(record.closeReason == nil)
        #expect(record.sessionEndedAt == nil)
    }

    @Test("回填确认窗口仍开时手动完成也回到活跃")
    func backfillReactivatesManualDoneWhenWindowOpen() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                tty: "/dev/ttys009",
                closedAt: TestSupport.date(ms: t0),
                status: .done,
                closeReason: .manual,
                manuallyDone: true,
                source: .hook
            )
        ])

        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                tty: "/dev/ttys009",
                status: .active,
                source: .backfill
            )
        ])

        let record = try #require(store.records.first)
        #expect(record.status == .active)
        #expect(!record.manuallyDone)
        #expect(record.closeReason == nil)
    }

    @Test("同 tty 不同 sessionId 的回填不合并到旧记录")
    func backfillWithDifferentSessionIdDoesNotMergeByTTY() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        let otherId = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
        store.upsertBackfill([
            SessionRecord(
                id: otherId,
                sessionId: otherId,
                tty: "/dev/ttys009",
                closedAt: TestSupport.date(ms: t0),
                status: .done,
                closeReason: .sessionEnd,
                source: .hook
            )
        ])

        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                tty: "/dev/ttys009",
                status: .active,
                source: .backfill
            )
        ])

        #expect(store.records.count == 2)
        let old = try #require(store.records.first { $0.id == otherId })
        let new = try #require(store.records.first { $0.id == sid })
        #expect(old.status == .done)
        #expect(new.status == .active)
    }

    @Test("历史导入：新会话按 done 原样插入")
    func upsertHistoricalInsertsDoneRecord() throws {
        let temp = TempPaths()
        let store = TestSupport.makeStore(temp.paths)
        let created = TestSupport.date(ms: t0)

        store.upsertHistorical([
            SessionRecord(
                id: sid,
                sessionId: sid,
                transcriptPath: "/tmp/history/\(sid).jsonl",
                cwd: "/tmp/history",
                groupKey: "dir:/tmp/history",
                groupTitle: "history",
                autoTitle: "History title",
                lastPrompt: "History prompt",
                model: "deepseek-v4-flash",
                createdAt: created,
                openedAt: created,
                lastActivityAt: created,
                closedAt: created,
                status: .done,
                closeReason: .sessionEnd,
                source: .backfill,
                lastEventAtMs: t0
            )
        ])

        #expect(store.records.count == 1)
        let record = try #require(store.records.first)
        #expect(record.id == sid)
        #expect(record.sessionId == sid)
        #expect(record.status == .done)
        #expect(record.closeReason == .sessionEnd)
        #expect(record.source == .backfill)
        #expect(record.autoTitle == "History title")
        #expect(record.lastPrompt == "History prompt")
        #expect(record.model == "deepseek-v4-flash")
        #expect(record.cwd == "/tmp/history")
        #expect(record.groupKey == "dir:/tmp/history")
    }

    @Test("历史导入：活跃记录只更新元数据且保持活跃")
    func upsertHistoricalUpdatesMetadataKeepsActiveAndUserFields() throws {
        let temp = TempPaths()
        let store = TestSupport.makeStore(temp.paths)
        let existingCreated = TestSupport.date(ms: t0)
        let incomingCreated = TestSupport.date(ms: t0 + 60_000)
        let incomingActivity = TestSupport.date(ms: t0 + 120_000)
        let incomingClosed = TestSupport.date(ms: t0 + 180_000)

        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                groupKey: "user:work",
                groupTitle: "work",
                autoTitle: "Old title",
                titleOverride: "My title",
                model: "old-model",
                createdAt: existingCreated,
                openedAt: existingCreated,
                lastActivityAt: existingCreated,
                status: .active,
                pinned: true,
                source: .hook
            )
        ])

        store.upsertHistorical([
            SessionRecord(
                id: sid,
                sessionId: sid,
                transcriptPath: "/tmp/history/\(sid).jsonl",
                cwd: "/tmp/history",
                groupKey: "dir:/tmp/history",
                groupTitle: "history",
                autoTitle: "New title",
                lastPrompt: "New prompt",
                model: "new-model",
                createdAt: incomingCreated,
                openedAt: incomingCreated,
                lastActivityAt: incomingActivity,
                closedAt: incomingClosed,
                status: .done,
                closeReason: .sessionEnd,
                source: .backfill
            )
        ])

        let record = try #require(store.records.first)
        #expect(record.status == .active)
        #expect(record.closeReason == nil)
        #expect(record.autoTitle == "New title")
        #expect(record.lastPrompt == "New prompt")
        #expect(record.model == "new-model")
        #expect(record.cwd == "/tmp/history")
        #expect(record.transcriptPath == "/tmp/history/\(sid).jsonl")
        #expect(record.createdAt == existingCreated)
        #expect(record.lastActivityAt == incomingActivity)
        #expect(record.closedAt == incomingClosed)
        #expect(record.pinned)
        #expect(record.titleOverride == "My title")
        #expect(record.groupKey == "user:work")
        #expect(record.groupTitle == "work")
    }

    @Test("历史导入：已完成记录更新元数据且不改变状态")
    func upsertHistoricalUpdatesDoneRecordMetadata() throws {
        let temp = TempPaths()
        let store = TestSupport.makeStore(temp.paths)
        let existingClosed = TestSupport.date(ms: t0)
        let incomingClosed = TestSupport.date(ms: t0 + 60_000)

        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                autoTitle: "Old title",
                titleOverride: "My title",
                model: "old-model",
                createdAt: existingClosed,
                closedAt: existingClosed,
                status: .done,
                closeReason: .manual,
                pinned: true,
                source: .hook
            )
        ])

        store.upsertHistorical([
            SessionRecord(
                id: sid,
                sessionId: sid,
                autoTitle: "New title",
                model: "new-model",
                createdAt: existingClosed,
                closedAt: incomingClosed,
                status: .done,
                closeReason: .sessionEnd,
                source: .backfill
            )
        ])

        #expect(store.records.count == 1)
        let record = try #require(store.records.first)
        #expect(record.status == .done)
        #expect(record.closeReason == .manual)
        #expect(record.autoTitle == "New title")
        #expect(record.model == "new-model")
        #expect(record.closedAt == incomingClosed)
        #expect(record.pinned)
        #expect(record.titleOverride == "My title")
    }

    @Test("同窗格新会话接管旧会话")
    func newSessionOnSamePaneReplacesPrevious() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        let paneUUID = "aaaaaaaa-1111-4111-8111-111111111111"
        let oldId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        let newId = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"

        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0, sessionId: oldId,
            source: "startup", tty: "ttys001", itermSessionId: paneUUID
        )
        #expect(store.processPendingEvents() == 1)
        // 旧会话先有标题，才能观察接管后的 done 状态，不会被空壳清理。
        store.setTitle(id: oldId, title: "Old session")

        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0 + 1000, sessionId: newId,
            source: "startup", tty: "ttys001", itermSessionId: paneUUID
        )
        #expect(store.processPendingEvents() == 1)

        let records = store.records
        #expect(records.filter(\.isActive).count == 1)
        let old = try #require(records.first { $0.id == oldId })
        let new = try #require(records.first { $0.id == newId })
        #expect(old.status == .done)
        #expect(old.closeReason == .replaced)
        #expect(new.status == .active)

        store.applyLiveness([
            LivenessResult(recordId: oldId, snapshotAvailable: true, sessionFound: true, processRunning: true)
        ])
        let stillDone = try #require(store.records.first { $0.id == oldId })
        #expect(stillDone.status == .done)
        #expect(stillDone.closeReason == .replaced)
    }

    @Test("回填识别的新会话接管同窗格旧会话")
    func backfillNewSessionReplacesPreviousOnSamePane() throws {
        let temp = TempPaths()
        let store = TestSupport.makeStore(temp.paths)
        let paneUUID = "aaaaaaaa-1111-4111-8111-111111111111"
        let oldId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        let newId = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"

        store.upsertBackfill([
            SessionRecord(
                id: oldId, sessionId: oldId, itermUUID: paneUUID, tty: "/dev/ttys001",
                autoTitle: "Old session", source: .hook
            )
        ])
        store.upsertBackfill([
            SessionRecord(
                id: newId, sessionId: newId, itermUUID: paneUUID, tty: "/dev/ttys001",
                source: .backfill
            )
        ])

        let records = store.records
        #expect(records.filter(\.isActive).count == 1)
        let old = try #require(records.first { $0.id == oldId })
        let new = try #require(records.first { $0.id == newId })
        #expect(old.status == .done)
        #expect(old.closeReason == .replaced)
        #expect(new.status == .active)
    }

    @Test("同进程的无身份回填不接管 Hook 记录")
    func sameSyntheticProcessDoesNotReplaceHookRecord() throws {
        let temp = TempPaths()
        let store = TestSupport.makeStore(temp.paths)
        let paneUUID = "aaaaaaaa-1111-4111-8111-111111111111"
        let oldId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"

        store.upsertBackfill([
            SessionRecord(
                id: oldId, sessionId: oldId, itermUUID: paneUUID, tty: "/dev/ttys001",
                claudePID: 100, claudeStart: "x", source: .hook
            )
        ])
        store.upsertBackfill([
            SessionRecord(
                id: "tty:/dev/ttys001", itermUUID: paneUUID, tty: "/dev/ttys001",
                claudePID: 100, claudeStart: "x", source: .backfill
            )
        ])

        #expect(store.records.count == 1)
        let record = try #require(store.records.first)
        #expect(record.id == oldId)
        #expect(record.status == .active)
        #expect(record.closeReason == nil)
    }

    @Test("不同进程的无身份回填接管窗格")
    func differentSyntheticProcessReplacesHookRecord() throws {
        let temp = TempPaths()
        let store = TestSupport.makeStore(temp.paths)
        let paneUUID = "aaaaaaaa-1111-4111-8111-111111111111"
        let oldId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        let syntheticId = "tty:/dev/ttys001"

        store.upsertBackfill([
            SessionRecord(
                id: oldId, sessionId: oldId, itermUUID: paneUUID, tty: "/dev/ttys001",
                claudePID: 100, claudeStart: "x", autoTitle: "Old session", source: .hook
            )
        ])
        store.upsertBackfill([
            SessionRecord(
                id: syntheticId, itermUUID: paneUUID, tty: "/dev/ttys001",
                claudePID: 200, claudeStart: "y", source: .backfill
            )
        ])

        let records = store.records
        #expect(records.filter(\.isActive).count == 1)
        let old = try #require(records.first { $0.id == oldId })
        let synthetic = try #require(records.first { $0.id == syntheticId })
        #expect(old.status == .done)
        #expect(old.closeReason == .replaced)
        #expect(synthetic.status == .active)
    }

    @Test("无 transcript 的会话完成后被丢弃")
    func contentlessSessionIsDroppedAfterLivenessDone() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0, sessionId: sid,
            source: "startup", tty: "ttys001", termProgram: "iTerm.app"
        )
        #expect(store.processPendingEvents() == 1)

        store.applyLiveness([
            LivenessResult(recordId: sid, snapshotAvailable: true, sessionFound: false, processRunning: true)
        ])
        #expect(store.records.count == 1)

        store.applyLiveness([
            LivenessResult(recordId: sid, snapshotAvailable: true, sessionFound: false, processRunning: true)
        ])
        #expect(store.records.isEmpty)
    }

    @Test("有 transcript 但无标题的会话完成后保留")
    func sessionWithTranscriptIsKeptAfterDone() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        let transcript = temp.directory.url.appendingPathComponent("\(sid).jsonl")
        try Data("{}\n".utf8).write(to: transcript)

        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0, sessionId: sid,
            source: "startup", transcriptPath: transcript.path
        )
        #expect(store.processPendingEvents() == 1)

        try TestSupport.writeEvent(
            paths: paths, event: "session_end", eventAtMs: t0 + 2000, sessionId: sid
        )
        #expect(store.processPendingEvents() == 1)

        let record = try #require(store.records.first)
        #expect(record.status == .done)
        #expect(record.transcriptPath == transcript.path)
    }

    @Test("置顶 / 标题 / 用户分组的空记录完成后保留")
    func userMarkedSessionsSurvivePurge() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        let pinnedId = "pinned-empty"
        let titledId = "titled-empty"
        let groupedId = "grouped-empty"
        let created = TestSupport.date(ms: t0)

        store.upsertBackfill([
            SessionRecord(id: pinnedId, sessionId: pinnedId, tty: "/dev/ttys011", createdAt: created, source: .hook),
            SessionRecord(id: titledId, sessionId: titledId, tty: "/dev/ttys012", createdAt: created, source: .hook),
            SessionRecord(id: groupedId, sessionId: groupedId, tty: "/dev/ttys013", createdAt: created, source: .hook),
        ])
        store.togglePin(id: pinnedId)
        store.setTitle(id: titledId, title: "Kept")
        store.setCategory(id: groupedId, category: "work")

        let missing = [pinnedId, titledId, groupedId].map {
            LivenessResult(recordId: $0, snapshotAvailable: true, sessionFound: false, processRunning: false)
        }
        store.applyLiveness(missing)
        store.applyLiveness(missing)

        #expect(store.records.count == 3)
        #expect(store.records.first { $0.id == pinnedId }?.status == .done)
        #expect(store.records.first { $0.id == titledId }?.status == .done)
        #expect(store.records.first { $0.id == groupedId }?.status == .done)
    }

    @Test("加载时清理已存在的空壳记录并落盘")
    func loadPurgesExistingContentlessShells() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let shellId = "shell-session"
        let keepId = "content-session"
        let created = TestSupport.date(ms: t0)

        let writer = SessionStore(paths: paths)
        writer.load()
        writer.upsertHistorical([
            SessionRecord(
                id: shellId, sessionId: shellId, cwd: "/tmp/cc_tmp",
                createdAt: created, status: .done, closeReason: .sessionEnd, source: .backfill
            ),
            SessionRecord(
                id: keepId, sessionId: keepId, cwd: "/tmp/cc_tmp",
                autoTitle: "Has content",
                createdAt: created, status: .done, closeReason: .sessionEnd, source: .backfill
            ),
        ])

        let store = SessionStore(paths: paths)
        store.load()

        #expect(store.records.count == 1)
        #expect(store.records.first?.id == keepId)

        let persisted = Persistence(paths: paths).load()
        #expect(persisted.count == 1)
        #expect(persisted.first?.id == keepId)
    }

    @Test("同窗格接管时丢弃空壳旧会话")
    func paneTakeoverDropsContentlessPreviousSession() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        let paneUUID = "cccccccc-1111-4111-8111-111111111111"
        let oldId = "cccccccc-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        let newId = "dddddddd-bbbb-4bbb-8bbb-bbbbbbbbbbbb"

        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0, sessionId: oldId,
            source: "startup", tty: "ttys001", itermSessionId: paneUUID
        )
        #expect(store.processPendingEvents() == 1)

        try TestSupport.writeEvent(
            paths: paths, event: "session_start", eventAtMs: t0 + 1000, sessionId: newId,
            source: "startup", tty: "ttys001", itermSessionId: paneUUID
        )
        #expect(store.processPendingEvents() == 1)

        let records = store.records
        #expect(records.count == 1)
        #expect(records.first?.id == newId)
        #expect(records.first?.status == .active)
    }
}
