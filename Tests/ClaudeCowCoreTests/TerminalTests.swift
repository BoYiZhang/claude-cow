import Foundation
import Testing
@testable import ClaudeCowCore

@Suite("终端与转义")
struct TerminalTests {
    private let validSessionId = "123e4567-e89b-12d3-a456-426614174000"

    @Test("Shell 单引号转义")
    func shellQuoting() {
        #expect(ShellQuoting.shellQuote("simple") == "'simple'")
        #expect(ShellQuoting.shellQuote("a b") == "'a b'")
        #expect(ShellQuoting.shellQuote("a'b") == "'a'\\''b'")
        #expect(ShellQuoting.shellQuote("$(rm -rf /)") == "'$(rm -rf /)'")
    }

    @Test("AppleScript 字符串转义")
    func appleScriptStringLiteralEscaping() {
        #expect(ShellQuoting.appleScriptStringLiteral("plain") == "\"plain\"")
        #expect(ShellQuoting.appleScriptStringLiteral("a\"b") == "\"a\\\"b\"")
        #expect(ShellQuoting.appleScriptStringLiteral("a\\b") == "\"a\\\\b\"")
    }

    @Test("sessionId UUID 校验")
    func sessionIdValidation() {
        #expect(ShellQuoting.isValidSessionId(validSessionId))
        #expect(!ShellQuoting.isValidSessionId("not-a-uuid"))
        #expect(!ShellQuoting.isValidSessionId(String(repeating: "z", count: 36)))
        #expect(!ShellQuoting.isValidSessionId(validSessionId + "-extra"))
    }

    @Test("UUID 归一化")
    func uuidNormalization() {
        #expect(ShellQuoting.normalizedUUID(validSessionId.lowercased()) == validSessionId.uppercased())
        #expect(ShellQuoting.normalizedUUID("w2t0p0:abc") == nil)
        #expect(ShellQuoting.normalizedUUID(nil) == nil)
    }

    @Test("tty 归一化")
    func ttyNormalization() {
        #expect(ShellQuoting.normalizedTTY("ttys001") == "/dev/ttys001")
        #expect(ShellQuoting.normalizedTTY("/dev/ttys001") == "/dev/ttys001")
        #expect(ShellQuoting.normalizedTTY("??") == nil)
        #expect(ShellQuoting.normalizedTTY("?") == nil)
    }

    @Test("iTerm 脚本使用 argv 与 quoted form")
    func itermScriptBuilderUsesArgv() {
        let focus = ITermScriptBuilder.focusScript()
        #expect(focus.contains("on run argv"))
        #expect(focus.contains("item 1 of argv"))
        #expect(focus.contains("item 2 of argv"))
        #expect(focus.contains("NOT_FOUND"))

        // resume 的 shell 命令在 Swift 侧构建，脚本只接收 item 1。
        let resume = ITermScriptBuilder.resumeScript()
        #expect(resume.contains("on run argv"))
        #expect(resume.contains("set shellCmd to item 1 of argv"))
        #expect(!resume.contains("item 2 of argv"))
        #expect(resume.contains("write text shellCmd"))
        #expect(resume.contains("create window with default profile"))
        #expect(!resume.contains("create window with default profile command"))

        let snapshot = ITermScriptBuilder.snapshotScript()
        #expect(snapshot.contains("id of s as text"))
        #expect(snapshot.contains("tty of s as text"))
        #expect(snapshot.contains("name of s as text"))
        // 裸 tab 在 tell application "iTerm2" 内会被解析成 iTerm2 的 tab 类。
        #expect(snapshot.contains("character id 9"))
        #expect(!snapshot.contains("& tab &"))
    }

    @Test("iTerm 快照解析")
    func itermSnapshotParsing() {
        let output = "UUID-1\t/dev/ttys001\tSession One\nUUID-2\t/dev/ttys002\tSession Two\n"
        let snapshot = TerminalSnapshot.parseITermOutput(output)
        #expect(snapshot.kind == .iterm2)
        #expect(snapshot.sessions.count == 2)
        #expect(snapshot.sessions[0].uuid == "UUID-1")
        #expect(snapshot.sessions[0].tty == "/dev/ttys001")
        #expect(snapshot.sessions[1].name == "Session Two")
    }

    @Test("Terminal 快照解析")
    func appleTerminalSnapshotParsing() {
        let output = "/dev/ttys001\tWindow One\nttys002\tWindow Two\ninvalid\n"
        let snapshot = TerminalSnapshot.parseAppleTerminalOutput(output)
        #expect(snapshot.kind == .appleTerminal)
        #expect(snapshot.sessions.count == 2)
        #expect(snapshot.sessions[0].uuid == nil)
        #expect(snapshot.sessions[0].tty == "/dev/ttys001")
        #expect(snapshot.sessions[1].tty == "/dev/ttys002")
        #expect(snapshot.sessions[1].name == "Window Two")
    }

    @Test("非法 sessionId / cwd 在启动子进程前被拒绝")
    func resumeRejectsInvalidInputs() {
        let controller = ITermController()
        #expect(controller.resume(cwd: "/tmp", sessionId: "bad") == .failed("invalid session ID: bad"))
        #expect(controller.resume(cwd: "   ", sessionId: validSessionId) == .failed("cwd is empty"))

        let appleTerminal = AppleTerminalController()
        #expect(appleTerminal.resume(cwd: "/tmp", sessionId: "bad") == .failed("invalid session ID: bad"))
        #expect(appleTerminal.resume(cwd: "   ", sessionId: validSessionId) == .failed("cwd is empty"))
    }

    @Test("无目标时聚焦返回 notFound")
    func focusWithNoTargetsReturnsNotFound() {
        let controller = ITermController()
        #expect(controller.focus(uuid: nil, tty: nil) == .notFound)

        let appleTerminal = AppleTerminalController()
        #expect(appleTerminal.focus(tty: nil) == .notFound)
    }
}

@Suite("终端类型")
struct TerminalKindTests {
    @Test("TERM_PROGRAM 映射终端类型")
    func mapsTermProgram() {
        #expect(TerminalKind(termProgram: "iTerm.app") == .iterm2)
        #expect(TerminalKind(termProgram: "Apple_Terminal") == .appleTerminal)
        #expect(TerminalKind(termProgram: "vscode") == nil)
        #expect(TerminalKind(termProgram: "WarpTerminal") == nil)
        #expect(TerminalKind(termProgram: nil) == nil)
        #expect(TerminalKind(termProgram: "   ") == nil)
    }

    @Test("终端展示信息")
    func exposesDisplayMetadata() {
        #expect(TerminalKind.iterm2.bundleIdentifier == "com.googlecode.iterm2")
        #expect(TerminalKind.appleTerminal.bundleIdentifier == "com.apple.Terminal")
        #expect(TerminalKind.unknown.bundleIdentifier == nil)
        #expect(TerminalKind.iterm2.displayName == "iTerm2")
        #expect(TerminalKind.appleTerminal.displayName == "Terminal")
        #expect(TerminalKind.unknown.displayName == "未知终端")
        #expect(TerminalKind.iterm2.supported)
        #expect(TerminalKind.appleTerminal.supported)
        #expect(!TerminalKind.unknown.supported)
    }

    @Test("终端类型可持久化")
    func roundTripsCodable() throws {
        let data = try JSONEncoder().encode(TerminalKind.appleTerminal)
        #expect(String(data: data, encoding: .utf8) == "\"appleTerminal\"")
        #expect(try JSONDecoder().decode(TerminalKind.self, from: data) == .appleTerminal)
    }
}

@Suite("终端快照身份匹配")
struct TerminalSnapshotMatchTests {
    private let validUUID = "123e4567-e89b-12d3-a456-426614174000"

    @Test("iTerm 优先 UUID，其次 tty")
    func itermPrefersUUIDThenTTY() {
        let snapshot = TerminalSnapshot(
            kind: .iterm2,
            sessions: [
                TerminalSession(uuid: validUUID.lowercased(), tty: "/dev/ttys001", name: "One")
            ]
        )
        // UUID 命中时忽略 tty 是否一致。
        #expect(snapshot.contains(uuid: validUUID.uppercased(), tty: "/dev/ttys999") == true)
        // 没有合法 UUID 时退回 tty。
        #expect(snapshot.contains(uuid: "not-a-uuid", tty: "ttys001") == true)
        // 有合法 UUID 但不命中时，不再回退 tty。
        let otherUUID = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
        #expect(snapshot.contains(uuid: otherUUID, tty: "/dev/ttys001") == false)
        #expect(snapshot.contains(uuid: nil, tty: nil) == nil)
    }

    @Test("Terminal 只用 tty")
    func appleTerminalUsesTTYOnly() {
        let snapshot = TerminalSnapshot(
            kind: .appleTerminal,
            sessions: [
                TerminalSession(uuid: nil, tty: "ttys001", name: "Window")
            ]
        )
        #expect(snapshot.contains(uuid: validUUID, tty: "/dev/ttys001") == true)
        #expect(snapshot.contains(uuid: nil, tty: "/dev/ttys001") == true)
        #expect(snapshot.contains(uuid: nil, tty: "/dev/ttys002") == false)
        #expect(snapshot.contains(uuid: validUUID, tty: nil) == nil)
    }

    @Test("未知终端无法匹配")
    func unknownTerminalReturnsNil() {
        let snapshot = TerminalSnapshot(kind: .unknown, sessions: [])
        #expect(snapshot.contains(uuid: validUUID, tty: "/dev/ttys001") == nil)
    }
}

@Suite("运行中终端检测")
struct TerminalAppDetectorTests {
    @Test("识别运行中的终端")
    func detectsRunningTerminalKinds() {
        let processes = [
            ProcessInfoRecord(
                pid: 100,
                command: "/Applications/iTerm.app/Contents/MacOS/iTerm2 --server"
            ),
            ProcessInfoRecord(
                pid: 200,
                command: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"
            ),
            ProcessInfoRecord(pid: 300, command: "/usr/bin/zsh"),
        ]
        let kinds = TerminalAppDetector.runningKinds(from: processes)
        #expect(kinds == [.iterm2, .appleTerminal])
    }

    @Test("兼容 iTerm2.app 路径")
    func detectsRenamedBundle() {
        let processes = [
            ProcessInfoRecord(
                pid: 100,
                command: "/Applications/iTerm2.app/Contents/MacOS/iTerm2"
            )
        ]
        #expect(TerminalAppDetector.runningKinds(from: processes) == [.iterm2])
    }

    @Test("按可执行文件名识别重命名 Bundle")
    func detectsRenamedBundleByExecutableName() {
        let processes = [
            ProcessInfoRecord(
                pid: 100,
                command: "/Applications/MyTerm.app/Contents/MacOS/iTerm2"
            ),
            ProcessInfoRecord(
                pid: 200,
                command: "/Applications/Utilities/CustomTerminal.app/Contents/MacOS/Terminal"
            ),
        ]
        #expect(TerminalAppDetector.runningKinds(from: processes) == [.iterm2, .appleTerminal])
    }

    @Test("忽略参数中的终端路径")
    func ignoresTerminalPathInArguments() {
        let processes = [
            ProcessInfoRecord(
                pid: 100,
                command: "/usr/bin/vim /Applications/Terminal.app/Contents/MacOS/Terminal"
            ),
            ProcessInfoRecord(
                pid: 200,
                command: "claude --print /Applications/iTerm.app/Contents/MacOS/iTerm2"
            ),
        ]
        #expect(TerminalAppDetector.runningKinds(from: processes).isEmpty)
    }

    @Test("没有终端进程时返回空集合")
    func returnsEmptyWithoutTerminalProcesses() {
        let processes = [ProcessInfoRecord(pid: 300, command: "/usr/bin/zsh")]
        #expect(TerminalAppDetector.runningKinds(from: processes).isEmpty)
    }
}

@Suite("Terminal.app 脚本")
struct AppleTerminalScriptBuilderTests {
    @Test("快照脚本遍历窗口与标签")
    func snapshotScriptListsTabs() {
        let script = AppleTerminalScriptBuilder.snapshotScript()
        #expect(script.contains("tell application \"Terminal\""))
        #expect(script.contains("repeat with w in windows"))
        #expect(script.contains("repeat with t in tabs of w"))
        #expect(script.contains("tty of t as text"))
        #expect(script.contains("name of w as text"))
        #expect(script.contains("character id 9"))
    }

    @Test("聚焦脚本按 tty 匹配并恢复窗口")
    func focusScriptMatchesTTY() {
        let script = AppleTerminalScriptBuilder.focusScript()
        #expect(script.contains("on run argv"))
        #expect(script.contains("set targetTTY to item 1 of argv"))
        #expect(script.contains("tty of t as text"))
        #expect(script.contains("miniaturized of w to false"))
        #expect(script.contains("set frontmost of w to true"))
        #expect(script.contains("set selected tab of w to t"))
        #expect(script.contains("NOT_FOUND"))
    }

    @Test("恢复脚本接收 shell 命令并新开窗口")
    func resumeScriptRunsShellCommand() {
        let script = AppleTerminalScriptBuilder.resumeScript()
        #expect(script.contains("on run argv"))
        #expect(script.contains("set shellCmd to item 1 of argv"))
        #expect(!script.contains("item 2 of argv"))
        #expect(script.contains("tell application \"Terminal\""))
        #expect(script.contains("activate"))
        #expect(script.contains("do script shellCmd"))
        #expect(script.contains("return \"OK\""))
    }
}

@Suite("终端协调")
struct TerminalCoordinatorTests {
    private let sessionId = "123e4567-e89b-12d3-a456-426614174000"

    @Test("已知终端恢复保持原终端")
    func resumeKindKeepsKnownTerminal() {
        let coordinator = TerminalCoordinator()
        let appleTerminal = SessionRecord(id: sessionId, terminalKind: .appleTerminal)
        #expect(coordinator.resumeKind(for: appleTerminal) == .appleTerminal)
        let iterm = SessionRecord(id: sessionId, terminalKind: .iterm2)
        #expect(coordinator.resumeKind(for: iterm) == .iterm2)
    }

    @Test("已知终端未运行时聚焦直接返回 notFound")
    func focusReturnsNotFoundWhenKnownTerminalNotRunning() {
        // 注入不存在的 osascript 路径：一旦误调用子进程会立即失败而不是 notFound。
        let coordinator = TerminalCoordinator(
            iterm: ITermController(osascriptPath: "/nonexistent/osascript"),
            appleTerminal: AppleTerminalController(osascriptPath: "/nonexistent/osascript"),
            runningKindsProvider: { [] }
        )
        let itermRecord = SessionRecord(
            id: "iterm-session",
            terminalKind: .iterm2,
            tty: "/dev/ttys001"
        )
        #expect(coordinator.focus(record: itermRecord) == .notFound)

        let terminalRecord = SessionRecord(
            id: "terminal-session",
            terminalKind: .appleTerminal,
            tty: "/dev/ttys001"
        )
        #expect(coordinator.focus(record: terminalRecord) == .notFound)
    }

    @Test("仅已完成会话自动恢复")
    func shouldAutoResumeOnlyCompletedRecords() {
        #expect(TerminalCoordinator.shouldAutoResume(status: .done))
        #expect(!TerminalCoordinator.shouldAutoResume(status: .active))
    }

    @Test("未知终端不取快照")
    func snapshotForUnknownReturnsNil() {
        #expect(TerminalCoordinator().snapshot(for: .unknown) == nil)
    }

    @Test("缺少恢复目标时在启动终端前失败")
    func resumeRejectsMissingTargets() {
        let coordinator = TerminalCoordinator()
        let missingCwd = SessionRecord(
            id: sessionId,
            sessionId: sessionId,
            terminalKind: .iterm2
        )
        #expect(coordinator.resume(record: missingCwd, model: nil) == .failed("cwd is empty"))

        let missingSession = SessionRecord(
            id: "no-session",
            terminalKind: .iterm2,
            cwd: "/tmp"
        )
        #expect(coordinator.resume(record: missingSession, model: nil) == .failed("session ID is empty"))
    }

    @Test("Terminal 会话在新窗口恢复")
    func resumesAppleTerminalInNewWindow() throws {
        let temp = TempPaths()
        let directory = temp.directory.url
        let itermLog = directory.appendingPathComponent("iterm-args.log")
        let terminalLog = directory.appendingPathComponent("terminal-args.log")
        let itermFake = try makeFakeOsascript(in: directory, name: "fake-iterm-osascript", log: itermLog)
        let terminalFake = try makeFakeOsascript(in: directory, name: "fake-terminal-osascript", log: terminalLog)
        let coordinator = TerminalCoordinator(
            iterm: ITermController(osascriptPath: itermFake.path),
            appleTerminal: AppleTerminalController(osascriptPath: terminalFake.path),
            runningKindsProvider: { [] }
        )
        let record = SessionRecord(
            id: sessionId,
            sessionId: sessionId,
            terminalKind: .appleTerminal,
            cwd: directory.path
        )

        let result = coordinator.resume(record: record, model: nil)

        #expect(result == .success)
        #expect(logContents(terminalLog).contains("claude --resume '\(sessionId)'"))
        #expect(logContents(itermLog).isEmpty)
    }

    @Test("未知终端使用运行中的 iTerm 恢复")
    func unknownRecordResumesInRunningTerminal() throws {
        let temp = TempPaths()
        let directory = temp.directory.url
        let itermLog = directory.appendingPathComponent("iterm-args.log")
        let terminalLog = directory.appendingPathComponent("terminal-args.log")
        let itermFake = try makeFakeOsascript(in: directory, name: "fake-iterm-osascript", log: itermLog)
        let terminalFake = try makeFakeOsascript(in: directory, name: "fake-terminal-osascript", log: terminalLog)
        let coordinator = TerminalCoordinator(
            iterm: ITermController(osascriptPath: itermFake.path),
            appleTerminal: AppleTerminalController(osascriptPath: terminalFake.path),
            runningKindsProvider: { [.iterm2] }
        )
        let record = SessionRecord(
            id: sessionId,
            sessionId: sessionId,
            cwd: directory.path
        )

        let result = coordinator.resume(record: record, model: nil)

        #expect(result == .success)
        #expect(logContents(itermLog).contains("claude --resume '\(sessionId)'"))
        #expect(logContents(terminalLog).isEmpty)
    }

    /// 创建记录 argv 并输出 OK 的 fake osascript。
    private func makeFakeOsascript(in directory: URL, name: String, log: URL) throws -> URL {
        let url = directory.appendingPathComponent(name)
        let contents = """
        #!/bin/sh
        printf '%s\\n' "$@" > \(ShellQuoting.shellQuote(log.path))
        echo OK
        """
        try Data(contents.utf8).write(to: url)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: url.path
        )
        return url
    }

    private func logContents(_ url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }
}

@Suite("resume 命令构建")
struct ResumeCommandBuilderTests {
    private let sessionId = "123e4567-e89b-12d3-a456-426614174000"

    @Test("无模型时只 cd 与 resume")
    func buildsCommandWithoutModel() {
        let command = ResumeCommandBuilder.shellCommand(
            cwd: "/tmp/project",
            sessionId: sessionId,
            model: nil
        )
        #expect(command == "cd '/tmp/project' && claude --resume '\(sessionId)'")
    }

    @Test("有模型时设置全部模型环境变量并追加 --model")
    func buildsCommandWithModelEnvironment() {
        let command = ResumeCommandBuilder.shellCommand(
            cwd: "/tmp/project",
            sessionId: sessionId,
            model: "deepseek-v4-flash[1m]"
        )
        let expectedEnvironment = [
            "ANTHROPIC_MODEL='deepseek-v4-flash[1m]'",
            "ANTHROPIC_SMALL_FAST_MODEL='deepseek-v4-flash[1m]'",
            "ANTHROPIC_DEFAULT_HAIKU_MODEL='deepseek-v4-flash[1m]'",
            "ANTHROPIC_DEFAULT_SONNET_MODEL='deepseek-v4-flash[1m]'",
            "ANTHROPIC_DEFAULT_OPUS_MODEL='deepseek-v4-flash[1m]'",
            "ANTHROPIC_DEFAULT_FABLE_MODEL='deepseek-v4-flash[1m]'",
            "CLAUDE_CODE_SUBAGENT_MODEL='deepseek-v4-flash[1m]'",
        ].joined(separator: " ")
        #expect(
            command == "cd '/tmp/project' && \(expectedEnvironment) "
                + "claude --resume '\(sessionId)' --model 'deepseek-v4-flash[1m]'"
        )
    }

    @Test("路径与会话 id 正确转义")
    func quotesValues() {
        let command = ResumeCommandBuilder.shellCommand(
            cwd: "/tmp/a b'c",
            sessionId: sessionId,
            model: nil
        )
        #expect(command.hasPrefix("cd '/tmp/a b'\\''c' && "))
        #expect(command.hasSuffix("claude --resume '\(sessionId)'"))
    }

    @Test("空白模型按未设置处理")
    func ignoresBlankModel() {
        let command = ResumeCommandBuilder.shellCommand(
            cwd: "/tmp/project",
            sessionId: sessionId,
            model: "   "
        )
        #expect(command == "cd '/tmp/project' && claude --resume '\(sessionId)'")
    }
}
