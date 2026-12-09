import Foundation
import Testing
@testable import ClaudeCowCore

@Suite("日志")
struct LoggerTests {
    @Test("按保留天数删除过期文件")
    func logRotatorDeletesExpiredFiles() throws {
        let temp = TempPaths()
        let directory = temp.directory.url
        let now = try #require(ISO8601DateFormatter().date(from: "2026-12-09T12:00:00Z"))
        let old = directory.appendingPathComponent("claudecow-2020-01-01.log")
        let recent = directory.appendingPathComponent("claudecow-2026-12-08.log")
        try Data(repeating: 0x61, count: 100).write(to: old)
        try Data(repeating: 0x61, count: 100).write(to: recent)

        let rotator = LogRotator(retentionDays: 7, maxTotalSizeMB: 1024, now: now)
        let deleted = rotator.rotate(in: directory)

        #expect(deleted.count == 1)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(FileManager.default.fileExists(atPath: recent.path))
    }

    @Test("总大小超限时从最旧文件开始删")
    func logRotatorEnforcesTotalSizeFromOldest() throws {
        let temp = TempPaths()
        let directory = temp.directory.url
        let oldest = directory.appendingPathComponent("claudecow-2026-12-01.log")
        let newest = directory.appendingPathComponent("claudecow-2026-12-02.log")
        let chunk = Data(repeating: 0x62, count: 600 * 1024)
        try chunk.write(to: oldest)
        try chunk.write(to: newest)

        // 1MB 上限，两个 600KB 文件必须删掉最旧的。
        let rotator = LogRotator(retentionDays: 30, maxTotalSizeMB: 1)
        let deleted = rotator.rotate(in: directory)

        #expect(deleted.count == 1)
        #expect(deleted.first?.lastPathComponent == "claudecow-2026-12-01.log")
        #expect(!FileManager.default.fileExists(atPath: oldest.path))
        #expect(FileManager.default.fileExists(atPath: newest.path))
    }

    @Test("内存环形缓冲与实时流")
    func loggerMemoryRingAndStream() async throws {
        let temp = TempPaths()
        let logger = AppLogger(paths: temp.paths)
        logger.configure(AppLogger.Configuration(retentionDays: 7, maxTotalSizeMB: 1024, minimumLevel: .debug))

        let stream = logger.stream
        async let next = stream.first(where: { _ in true })
        logger.log(.info, "test", "hello stream")
        let entry = await next
        #expect(entry?.message == "hello stream")
        #expect(entry?.subsystem == "test")

        logger.log(.debug, "test", "kept")
        logger.log(.error, "test", "error entry")
        #expect(logger.recentEntries.count == 3)

        logger.clearInMemory()
        #expect(logger.recentEntries.isEmpty)
    }

    @Test("低于最低级别的日志被过滤")
    func loggerFiltersBelowMinimumLevel() {
        let temp = TempPaths()
        let logger = AppLogger(paths: temp.paths)
        logger.configure(AppLogger.Configuration(minimumLevel: .warn))
        logger.log(.debug, "test", "hidden")
        logger.log(.warn, "test", "visible")
        #expect(logger.recentEntries.count == 1)
        #expect(logger.recentEntries.first?.level == .warn)
    }

    @Test("写入每日文件")
    func loggerWritesDailyFile() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let logger = AppLogger(paths: paths)
        logger.configure(AppLogger.Configuration(minimumLevel: .debug))
        logger.log(.info, "test", "file line")

        let deadline = Date().addingTimeInterval(3)
        var files: [URL] = []
        while Date() < deadline {
            files = (try? FileManager.default.contentsOfDirectory(at: paths.logs, includingPropertiesForKeys: nil))?
                .filter { $0.lastPathComponent.hasPrefix("claudecow-") } ?? []
            if !files.isEmpty { break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        let file = try #require(files.first)
        let contents = try String(contentsOf: file, encoding: .utf8)
        #expect(contents.contains("[INFO] [test] file line"))
    }

    @Test("日志文件名日期解析")
    func logRotatorFileDateParsing() throws {
        let date = try #require(LogRotator.fileDate(fromFileName: "claudecow-2026-12-09.log"))
        let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        #expect(components.year == 2026)
        #expect(components.month == 12)
        #expect(components.day == 9)
        #expect(LogRotator.fileDate(fromFileName: "hook.log") == nil)
    }
}
