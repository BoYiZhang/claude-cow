import Foundation
import Testing
@testable import ClaudeCowCore

@Suite("首次回填")
struct BackfillServiceTests {
    @Test("Terminal 会话按 tty 回填且重复执行不新增记录")
    func backfillsAppleTerminalByTTY() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        let tty = "/dev/ttys001"
        let snapshot = TerminalSnapshot(
            kind: .appleTerminal,
            sessions: [TerminalSession(uuid: nil, tty: tty, name: "Claude session")]
        )
        let processes = [
            ProcessInfoRecord(
                pid: 4321,
                tty: tty,
                startTime: "Tue Dec  9 10:00:00 2026",
                command: "claude",
                cwd: "/tmp/project",
                isClaude: true
            )
        ]
        let service = BackfillService(
            paths: paths,
            store: store,
            logger: nil,
            snapshotProvider: { _ in snapshot },
            processSnapshotProvider: { processes },
            runningKindsProvider: { [.appleTerminal] }
        )

        service.run()
        #expect(store.records.count == 1)
        let record = try #require(store.records.first)
        #expect(record.id == "tty:\(tty)")
        #expect(record.terminalKind == .appleTerminal)
        #expect(record.itermUUID == nil)
        #expect(record.tty == tty)

        // 重复回填按既有去重逻辑合并，不产生重复记录。
        service.run()
        #expect(store.records.count == 1)
    }

    @Test("iTerm 按 UUID 匹配且无 tty 时使用 iterm synthetic id")
    func backfillsITermByUUID() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        let uuid = "11111111-2222-4333-8444-555555555555"
        let snapshot = TerminalSnapshot(
            kind: .iterm2,
            sessions: [TerminalSession(uuid: uuid, tty: nil, name: "Claude session")]
        )
        let processes = [
            ProcessInfoRecord(
                pid: 4321,
                startTime: "Tue Dec  9 10:00:00 2026",
                command: "claude",
                cwd: "/tmp/project",
                itermUUID: uuid,
                isClaude: true
            )
        ]
        let service = BackfillService(
            paths: paths,
            store: store,
            logger: nil,
            snapshotProvider: { _ in snapshot },
            processSnapshotProvider: { processes },
            runningKindsProvider: { [.iterm2] }
        )

        service.run()
        #expect(store.records.count == 1)
        let record = try #require(store.records.first)
        #expect(record.id == "iterm:\(uuid)")
        #expect(record.terminalKind == .iterm2)
        #expect(record.itermUUID == uuid)
        #expect(record.tty == nil)
    }

    @Test("Terminal 会话没有 tty 时跳过")
    func skipsAppleTerminalSessionWithoutTTY() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        let snapshot = TerminalSnapshot(
            kind: .appleTerminal,
            sessions: [TerminalSession(uuid: nil, tty: nil, name: "No tty")]
        )
        let processes = [
            ProcessInfoRecord(pid: 4321, command: "claude", cwd: "/tmp/project", isClaude: true)
        ]
        let service = BackfillService(
            paths: paths,
            store: store,
            logger: nil,
            snapshotProvider: { _ in snapshot },
            processSnapshotProvider: { processes },
            runningKindsProvider: { [.appleTerminal] }
        )

        service.run()
        #expect(store.records.isEmpty)
    }

    @Test("忽略从其他终端继承的 ITERM_SESSION_ID")
    func ignoresInheritedITermSessionID() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = TestSupport.makeStore(paths)
        let uuid = "11111111-2222-4333-8444-555555555555"
        let snapshot = TerminalSnapshot(
            kind: .iterm2,
            sessions: [TerminalSession(uuid: uuid, tty: "/dev/ttys006", name: "iTerm session")]
        )
        // Terminal（TERM_PROGRAM=vscode）从 iTerm 启动后继承了同一个 session id，
        // 但 tty 不同，不能按 UUID 匹配到 iTerm 窗格。
        let leaked = ProcessInfoRecord(
            pid: 4321,
            tty: "/dev/ttys002",
            startTime: "Tue Dec  9 10:00:00 2026",
            command: "claude",
            cwd: "/tmp/project",
            itermUUID: uuid,
            termProgram: "vscode",
            isClaude: true
        )
        let leakedService = BackfillService(
            paths: paths,
            store: store,
            logger: nil,
            snapshotProvider: { _ in snapshot },
            processSnapshotProvider: { [leaked] },
            runningKindsProvider: { [.iterm2] }
        )
        leakedService.run()
        #expect(store.records.isEmpty)

        // termProgram 缺失时保留按 UUID 匹配的兼容行为。
        let genuine = ProcessInfoRecord(
            pid: 4322,
            tty: "/dev/ttys002",
            startTime: "Tue Dec  9 10:00:00 2026",
            command: "claude",
            cwd: "/tmp/project",
            itermUUID: uuid,
            isClaude: true
        )
        let genuineService = BackfillService(
            paths: paths,
            store: store,
            logger: nil,
            snapshotProvider: { _ in snapshot },
            processSnapshotProvider: { [genuine] },
            runningKindsProvider: { [.iterm2] }
        )
        genuineService.run()
        #expect(store.records.count == 1)
        #expect(store.records.first?.terminalKind == .iterm2)
    }
}
