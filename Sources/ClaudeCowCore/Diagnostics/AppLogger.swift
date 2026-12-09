import Foundation

/// 异步串行日志：文件 + 内存环形缓冲（5000 条）+ AsyncStream 实时推送。
public final class AppLogger: @unchecked Sendable {
    public struct Configuration: Equatable, Sendable {
        public var retentionDays: Int
        public var maxTotalSizeMB: Int
        public var minimumLevel: LogLevel

        public init(
            retentionDays: Int = 7,
            maxTotalSizeMB: Int = 1024,
            minimumLevel: LogLevel = .info
        ) {
            self.retentionDays = retentionDays
            self.maxTotalSizeMB = maxTotalSizeMB
            self.minimumLevel = minimumLevel
        }
    }

    public static let memoryCapacity = 5000
    /// 单文件超过该大小时立即触发轮转。
    public static let singleFileSizeLimit = 64 * 1024 * 1024

    private let paths: AppPaths
    private let writeQueue = DispatchQueue(label: "com.claudecow.logger")
    private let lock = NSLock()
    private var memory: [LogEntry] = []
    private var continuations: [UUID: AsyncStream<LogEntry>.Continuation] = [:]
    private var configStorage: Configuration

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSZ"
        return formatter
    }()

    public init(paths: AppPaths) {
        self.paths = paths
        self.configStorage = Configuration()
        paths.ensureDirectories(createSpool: false)
    }

    public var configuration: Configuration {
        lock.lock()
        defer { lock.unlock() }
        return configStorage
    }

    /// 运行时调整轮转策略与最低级别，并立即做一次清理。
    public func configure(_ configuration: Configuration) {
        lock.lock()
        configStorage = configuration
        lock.unlock()
        rotateNow()
    }

    public func configure(retentionDays: Int, maxTotalSizeMB: Int, minimumLevel: LogLevel = .info) {
        configure(Configuration(
            retentionDays: retentionDays,
            maxTotalSizeMB: maxTotalSizeMB,
            minimumLevel: minimumLevel
        ))
    }

    /// 写一条日志。
    public func log(_ level: LogLevel, _ subsystem: String, _ message: String) {
        log(level: level, subsystem: subsystem, message: message)
    }

    public func log(level: LogLevel, subsystem: String, message: String) {
        let config = configuration
        guard level >= config.minimumLevel else { return }

        let entry = LogEntry(level: level, subsystem: subsystem, message: message)
        lock.lock()
        memory.append(entry)
        if memory.count > Self.memoryCapacity {
            memory.removeFirst(memory.count - Self.memoryCapacity)
        }
        let sinks = Array(continuations.values)
        lock.unlock()

        for sink in sinks {
            sink.yield(entry)
        }

        writeQueue.async { [weak self] in
            self?.appendToFile(entry)
        }
    }

    public func debug(_ subsystem: String, _ message: String) { log(.debug, subsystem, message) }
    public func info(_ subsystem: String, _ message: String) { log(.info, subsystem, message) }
    public func warn(_ subsystem: String, _ message: String) { log(.warn, subsystem, message) }
    public func error(_ subsystem: String, _ message: String) { log(.error, subsystem, message) }

    /// 实时日志流；每次访问创建独立消费者。
    public var stream: AsyncStream<LogEntry> {
        AsyncStream { continuation in
            let key = UUID()
            lock.lock()
            continuations[key] = continuation
            lock.unlock()
            continuation.onTermination = { [weak self] _ in
                self?.removeContinuation(key)
            }
        }
    }

    /// 内存中的最近日志（从旧到新）。
    public var recentEntries: [LogEntry] {
        lock.lock()
        defer { lock.unlock() }
        return memory
    }

    /// 清空内存缓冲（不删除文件）。
    public func clearInMemory() {
        lock.lock()
        memory.removeAll()
        lock.unlock()
    }

    /// 立即执行一次文件轮转。
    public func rotateNow() {
        let config = configuration
        writeQueue.async { [weak self] in
            guard let self else { return }
            let rotator = LogRotator(
                retentionDays: config.retentionDays,
                maxTotalSizeMB: config.maxTotalSizeMB
            )
            let deleted = rotator.rotate(in: self.paths.logs)
            if !deleted.isEmpty {
                self.log(.debug, "settings", "日志轮转删除 \(deleted.count) 个文件")
            }
        }
    }

    // MARK: - 文件写入（仅 writeQueue）

    private func appendToFile(_ entry: LogEntry) {
        paths.ensureDirectories(createSpool: false)
        let day = Self.dayFormatter.string(from: entry.timestamp)
        let url = paths.logs.appendingPathComponent("claudecow-\(day).log")
        let manager = FileManager.default
        if !manager.fileExists(atPath: url.path) {
            manager.createFile(atPath: url.path, contents: nil)
            try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        let line = "\(Self.timestampFormatter.string(from: entry.timestamp)) [\(entry.level.rawValue.uppercased())] [\(entry.subsystem)] \(entry.message)\n"
        do {
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(line.utf8))
            let size = try handle.offset()
            if size > UInt64(Self.singleFileSizeLimit) {
                try? handle.close()
                rotateNow()
            }
        } catch {
            // 不递归记录，避免日志失败放大。
        }
    }

    private func removeContinuation(_ key: UUID) {
        lock.lock()
        continuations.removeValue(forKey: key)
        lock.unlock()
    }
}
