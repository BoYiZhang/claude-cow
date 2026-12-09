import Foundation
import Dispatch
#if canImport(Darwin)
import Darwin
#endif

/// 子进程执行结果。
public struct ProcessRunResult: Equatable, Sendable {
    public var status: Int32
    public var stdout: String
    public var stderr: String
    public var timedOut: Bool

    public init(status: Int32, stdout: String, stderr: String, timedOut: Bool = false) {
        self.status = status
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
    }

    public var succeeded: Bool {
        !timedOut && status == 0
    }
}

/// 后台读取线程与主线程之间的线程安全结果盒。
private final class ProcessDataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value = Data()

    func store(_ data: Data) {
        lock.lock()
        value = data
        lock.unlock()
    }

    func load() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

/// 统一封装子进程执行（带超时与 kill）。
public enum ProcessRunner {
    @discardableResult
    public static func run(
        _ executable: String,
        arguments: [String],
        timeout: TimeInterval = 5,
        environment: [String: String]? = nil,
        standardInput: Data? = nil
    ) -> ProcessRunResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment {
            process.environment = environment
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let stdinPipe: Pipe?
        if standardInput != nil {
            let pipe = Pipe()
            process.standardInput = pipe
            stdinPipe = pipe
        } else {
            stdinPipe = nil
        }

        do {
            try process.run()
        } catch {
            return ProcessRunResult(status: -1, stdout: "", stderr: "\(error)")
        }

        // 子进程启动后已持有 stdout/stderr 写端的独立副本，父进程必须立即关闭
        // 自己持有的写端；否则子进程退出后读取端等不到 EOF。
        try? stdoutPipe.fileHandleForWriting.close()
        try? stderrPipe.fileHandleForWriting.close()

        // 并发读取 stdout/stderr。管道缓冲区（约 64KB）写满后子进程会阻塞，
        // 若等进程退出后才读取，大输出命令会死锁直到超时。
        let stdoutHandle = stdoutPipe.fileHandleForReading
        let stderrHandle = stderrPipe.fileHandleForReading
        let stdoutBox = ProcessDataBox()
        let stderrBox = ProcessDataBox()
        let readers = DispatchGroup()

        readers.enter()
        DispatchQueue.global(qos: .utility).async {
            stdoutBox.store(stdoutHandle.readDataToEndOfFile())
            readers.leave()
        }
        readers.enter()
        DispatchQueue.global(qos: .utility).async {
            stderrBox.store(stderrHandle.readDataToEndOfFile())
            readers.leave()
        }

        if let standardInput, let stdinPipe {
            stdinPipe.fileHandleForWriting.write(standardInput)
            try? stdinPipe.fileHandleForWriting.close()
        }

        var timedOut = false
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning {
            if Date() >= deadline {
                timedOut = true
                process.terminate()
                // 宽限期后强杀，避免 osascript 挂住。
                let grace = Date().addingTimeInterval(0.5)
                while process.isRunning && Date() < grace {
                    usleep(20_000)
                }
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
                break
            }
            usleep(20_000)
        }

        // 进程已退出（或被杀），给读取线程收尾宽限。
        if readers.wait(timeout: .now() + 2) == .timedOut {
            // 子进程可能留下继承管道的孙进程；关闭读端，避免读取线程永久阻塞。
            try? stdoutHandle.close()
            try? stderrHandle.close()
            _ = readers.wait(timeout: .now() + 1)
        }

        process.waitUntilExit()
        return ProcessRunResult(
            status: timedOut ? -1 : process.terminationStatus,
            stdout: String(data: stdoutBox.load(), encoding: .utf8) ?? "",
            stderr: String(data: stderrBox.load(), encoding: .utf8) ?? "",
            timedOut: timedOut
        )
    }
}
