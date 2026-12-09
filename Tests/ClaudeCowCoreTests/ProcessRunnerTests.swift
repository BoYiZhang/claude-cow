import Foundation
import Testing
@testable import ClaudeCowCore

@Suite("子进程执行")
struct ProcessRunnerTests {
    @Test("ps 大输出不被管道缓冲区阻塞")
    func psLargeOutputIsFullyRead() {
        let result = ProcessRunner.run(
            "/bin/ps",
            arguments: ["-axo", "pid=,ppid=,tty=,lstart=,command="],
            timeout: 10
        )

        #expect(result.succeeded)
        #expect(!result.timedOut)
        #expect(result.stdout.count > 100_000)
    }

    @Test("超过管道缓冲区的大输出完整读取且不超时")
    func veryLargeOutputDoesNotDeadlock() {
        let result = ProcessRunner.run(
            "/bin/sh",
            arguments: ["-c", "seq 1 200000"],
            timeout: 10
        )

        #expect(result.succeeded)
        #expect(!result.timedOut)
        #expect(result.stdout.count > 1_000_000)
        #expect(result.stdout.contains("200000"))
    }

    @Test("超时命令被终止并快速返回")
    func timeoutTerminatesProcess() {
        let start = Date()
        let result = ProcessRunner.run("/bin/sleep", arguments: ["5"], timeout: 0.2)
        let elapsed = Date().timeIntervalSince(start)

        #expect(result.timedOut)
        #expect(!result.succeeded)
        #expect(elapsed < 3)
    }

    @Test("非零退出码与 stderr 正确返回")
    func failureCommandReportsStatusAndStderr() {
        let result = ProcessRunner.run(
            "/bin/sh",
            arguments: ["-c", "echo err >&2; exit 3"],
            timeout: 10
        )

        #expect(result.status == 3)
        #expect(!result.timedOut)
        #expect(result.stderr.contains("err"))
    }
}
