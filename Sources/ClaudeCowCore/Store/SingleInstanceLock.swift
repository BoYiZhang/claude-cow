import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// 基于 flock 的单实例锁。
public final class SingleInstanceLock: @unchecked Sendable {
    public let path: URL
    private let lock = NSLock()
    private var descriptor: Int32 = -1

    public init(path: URL) {
        self.path = path
    }

    public convenience init(paths: AppPaths) {
        self.init(path: paths.lockFile)
    }

    /// 尝试获取锁；成功返回 true，已被其他实例占用返回 false。
    public func acquire() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if descriptor >= 0 { return true }

        let directory = path.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fd = open(path.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            return false
        }
        descriptor = fd
        let pid = "\(getpid())\n"
        ftruncate(fd, 0)
        _ = pid.withCString { pointer in
            write(fd, pointer, strlen(pointer))
        }
        return true
    }

    /// 释放锁（幂等）。
    public func release() {
        lock.lock()
        defer { lock.unlock() }
        guard descriptor >= 0 else { return }
        flock(descriptor, LOCK_UN)
        close(descriptor)
        descriptor = -1
    }

    public var isHeld: Bool {
        lock.lock()
        defer { lock.unlock() }
        return descriptor >= 0
    }

    deinit {
        if descriptor >= 0 {
            flock(descriptor, LOCK_UN)
            close(descriptor)
        }
    }
}
