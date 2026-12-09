import Foundation
import Testing
@testable import ClaudeCowCore

@Suite("进程快照")
struct ProcessSnapshotTests {
    @Test("解析 ps 输出并识别 claude")
    func parsePSOutputRecognizesClaude() throws {
        let output = """
          101     1 ??       Tue Dec  9 10:00:00 2026 /usr/local/bin/claude
          202   101 ttys001  Tue Dec  9 10:01:00 2026 node /Users/x/.claude/versions/2.0.0/cli.js
          303   202 ttys002  Tue Dec  9 10:02:00 2026 vim notes.md
        """
        let records = ProcessSnapshot.parsePSOutput(output)
        #expect(records.count == 3)
        #expect(records[0].pid == 101)
        #expect(records[0].ppid == 1)
        #expect(records[0].isClaude)
        #expect(records[0].tty == nil)
        #expect(records[1].pid == 202)
        #expect(records[1].isClaude)
        #expect(records[1].tty == "/dev/ttys001")
        #expect(!records[2].isClaude)
        #expect(records[1].startDate != nil)
    }

    @Test("解析 ITERM_SESSION_ID")
    func parseITermSessionID() {
        let text = "SHELL=/bin/zsh ITERM_SESSION_ID=w2t0p0:ABCD-1234 TERM=xterm"
        let value = ProcessSnapshot.parseITermSessionID(fromEnvironmentText: text)
        #expect(value == "w2t0p0:ABCD-1234")
        #expect(HookEvent.uuid(from: value) == "ABCD-1234")
        #expect(ProcessSnapshot.parseITermSessionID(fromEnvironmentText: "nothing here") == nil)
    }

    @Test("解析 lsof cwd")
    func parseLsofCwd() {
        let output = "p202\nfcwd\nn/Users/tester/project\n"
        #expect(ProcessSnapshot.parseLsofCwd(output) == "/Users/tester/project")
    }

    @Test("解析 --model 参数")
    func parseModelArgument() {
        #expect(ProcessSnapshot.modelArgument(in: "claude --model deepseek-v4-flash[1m]") == "deepseek-v4-flash[1m]")
        #expect(ProcessSnapshot.modelArgument(in: "claude --model=deepseek-v4-flash[1m]") == "deepseek-v4-flash[1m]")
        #expect(ProcessSnapshot.modelArgument(in: "claude --model \"deepseek-v4-flash[1m]\"") == "deepseek-v4-flash[1m]")
        #expect(ProcessSnapshot.modelArgument(in: "claude --model 'deepseek-v4-flash[1m]'") == "deepseek-v4-flash[1m]")
        #expect(ProcessSnapshot.modelArgument(in: "claude --model=\"deepseek-v4-flash[1m]\"") == "deepseek-v4-flash[1m]")
        #expect(ProcessSnapshot.modelArgument(in: "claude --resume abc --model deepseek-v4-flash[1m] --verbose") == "deepseek-v4-flash[1m]")
        #expect(ProcessSnapshot.modelArgument(in: "node /Users/x/.claude/versions/2.0.0/cli.js --model=deepseek-v4-flash[1m]") == "deepseek-v4-flash[1m]")
        #expect(ProcessSnapshot.modelArgument(in: "claude --verbose") == nil)
        #expect(ProcessSnapshot.modelArgument(in: "claude") == nil)
        #expect(ProcessSnapshot.modelArgument(in: "claude --model") == nil)
        #expect(ProcessSnapshot.modelArgument(in: "claude --model=") == nil)
    }
}

@Suite("存活监控")
struct LivenessMonitorTests {
    private let sid = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"

    @Test("iTerm 连续 2 次缺失判 windowClosed")
    func monitorMarksMissingITermSession() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = SessionStore(paths: paths)
        store.load()
        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                itermUUID: sid,
                terminalKind: .iterm2,
                tty: "/dev/ttys001",
                autoTitle: "Monitored session",
                source: .hook
            )
        ])

        let emptySnapshot = TerminalSnapshot(kind: .iterm2, sessions: [])
        let monitor = LivenessMonitor(
            paths: paths,
            store: store,
            logger: nil,
            intervalProvider: { 1 },
            snapshotProvider: { _ in emptySnapshot },
            runningKindsProvider: { [.iterm2] },
            processSnapshotProvider: { [] }
        )
        monitor.pollNow()
        let firstTick = try #require(store.records.first)
        #expect(firstTick.missingTicks == 1)
        monitor.pollNow()
        let record = try #require(store.records.first)
        #expect(record.status == .done)
        #expect(record.closeReason == .windowClosed)

        // 快照不可用且进程快照为 nil 时不得判 done。
        store.reactivate(id: sid)
        let unavailable = LivenessMonitor(
            paths: paths,
            store: store,
            logger: nil,
            intervalProvider: { 1 },
            snapshotProvider: { _ in nil },
            runningKindsProvider: { [.iterm2] },
            processSnapshotProvider: { nil }
        )
        unavailable.pollNow()
        unavailable.pollNow()
        let stillActive = try #require(store.records.first)
        #expect(stillActive.status == .active)
    }

    @Test("pid 相同但 lstart 不同视为进程不存在")
    func monitorDetectsProcessExitByPIDAndStart() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = SessionStore(paths: paths)
        store.load()
        // 未知终端只能靠进程存活判断。
        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                claudePID: 4242,
                claudeStart: "Tue Dec  9 10:00:00 2026",
                autoTitle: "Monitored session",
                source: .hook
            )
        ])

        // PID 相同但 lstart 不同 -> PID 复用，视为进程已不存在。
        let processes = [
            ProcessInfoRecord(
                pid: 4242,
                tty: "/dev/ttys001",
                startTime: "Wed Dec 10 11:00:00 2026",
                command: "claude",
                isClaude: true
            )
        ]
        let monitor = LivenessMonitor(
            paths: paths,
            store: store,
            logger: nil,
            intervalProvider: { 1 },
            snapshotProvider: { _ in nil },
            runningKindsProvider: { [] },
            processSnapshotProvider: { processes }
        )
        monitor.pollNow()
        monitor.pollNow()
        let record = try #require(store.records.first)
        #expect(record.status == .done)
        #expect(record.closeReason == .processExited)
    }

    @Test("终端会话存在时进程消失仍保持活跃")
    func monitorKeepsSessionWhenWindowPresent() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = SessionStore(paths: paths)
        store.load()
        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                itermUUID: sid,
                terminalKind: .iterm2,
                tty: "/dev/ttys001",
                claudePID: 4242,
                source: .hook
            )
        ])

        let snapshot = TerminalSnapshot(
            kind: .iterm2,
            sessions: [TerminalSession(uuid: sid, tty: "/dev/ttys001", name: "Claude")]
        )
        let monitor = LivenessMonitor(
            paths: paths,
            store: store,
            logger: nil,
            intervalProvider: { 1 },
            snapshotProvider: { _ in snapshot },
            runningKindsProvider: { [.iterm2] },
            processSnapshotProvider: { [] }
        )
        monitor.pollNow()
        monitor.pollNow()
        monitor.pollNow()
        let record = try #require(store.records.first)
        #expect(record.status == .active)
        #expect(record.closeReason == nil)
        #expect(record.missingTicks == 0)
    }

    @Test("未运行终端不取快照")
    func skipsSnapshotForStoppedTerminal() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = SessionStore(paths: paths)
        store.load()
        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                terminalKind: .appleTerminal,
                tty: "/dev/ttys001",
                autoTitle: "Terminal session",
                source: .hook
            )
        ])

        var requestedKinds: [TerminalKind] = []
        let monitor = LivenessMonitor(
            paths: paths,
            store: store,
            logger: nil,
            intervalProvider: { 1 },
            snapshotProvider: { kind in
                requestedKinds.append(kind)
                return TerminalSnapshot(kind: kind, sessions: [])
            },
            runningKindsProvider: { [.iterm2] },
            processSnapshotProvider: { [] }
        )
        monitor.pollNow()
        monitor.pollNow()

        #expect(requestedKinds.isEmpty)
        let record = try #require(store.records.first)
        #expect(record.status == .active)
    }

    @Test("Terminal 连续 2 次缺失判完成")
    func terminalSessionDoneAfterTwoMissingTicks() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = SessionStore(paths: paths)
        store.load()
        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                terminalKind: .appleTerminal,
                tty: "/dev/ttys001",
                autoTitle: "Terminal session",
                source: .hook
            )
        ])

        let monitor = LivenessMonitor(
            paths: paths,
            store: store,
            logger: nil,
            intervalProvider: { 1 },
            snapshotProvider: { kind in TerminalSnapshot(kind: kind, sessions: []) },
            runningKindsProvider: { [.iterm2, .appleTerminal] },
            processSnapshotProvider: { [] }
        )
        monitor.pollNow()
        monitor.pollNow()

        let record = try #require(store.records.first)
        #expect(record.status == .done)
        #expect(record.closeReason == .windowClosed)
    }

    @Test("未知终端只按进程判断")
    func unknownTerminalUsesProcessOnly() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = SessionStore(paths: paths)
        store.load()
        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                claudePID: 4242,
                claudeStart: "Tue Dec  9 10:00:00 2026",
                autoTitle: "Unknown terminal session",
                source: .hook
            )
        ])

        var requestedKinds: [TerminalKind] = []
        let processes = [
            ProcessInfoRecord(
                pid: 4242,
                startTime: "Tue Dec  9 10:00:00 2026",
                command: "claude",
                isClaude: true
            )
        ]
        let monitor = LivenessMonitor(
            paths: paths,
            store: store,
            logger: nil,
            intervalProvider: { 1 },
            snapshotProvider: { kind in
                requestedKinds.append(kind)
                return TerminalSnapshot(kind: kind, sessions: [])
            },
            runningKindsProvider: { [.iterm2, .appleTerminal] },
            processSnapshotProvider: { processes }
        )
        monitor.pollNow()
        monitor.pollNow()
        monitor.pollNow()

        #expect(requestedKinds.isEmpty)
        let record = try #require(store.records.first)
        #expect(record.status == .active)
    }

    @Test("快照不可用保持活跃")
    func keepsActiveWhenSnapshotUnavailable() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = SessionStore(paths: paths)
        store.load()
        store.upsertBackfill([
            SessionRecord(
                id: sid,
                sessionId: sid,
                itermUUID: sid,
                terminalKind: .iterm2,
                tty: "/dev/ttys001",
                autoTitle: "iTerm session",
                source: .hook
            )
        ])

        let monitor = LivenessMonitor(
            paths: paths,
            store: store,
            logger: nil,
            intervalProvider: { 1 },
            snapshotProvider: { _ in nil },
            runningKindsProvider: { [.iterm2] },
            processSnapshotProvider: { [] }
        )
        monitor.pollNow()
        monitor.pollNow()
        monitor.pollNow()

        let record = try #require(store.records.first)
        #expect(record.status == .active)
        #expect(record.missingTicks == 0)
    }
}

