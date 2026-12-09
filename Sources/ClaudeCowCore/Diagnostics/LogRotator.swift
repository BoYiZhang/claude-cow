import Foundation

/// 日志轮转：保留天数与目录总大小同时生效，从最旧文件开始删。
public struct LogRotator: Sendable {
    public var retentionDays: Int
    public var maxTotalSizeMB: Int
    /// 当前时间（测试可注入）。
    public var now: Date

    public init(retentionDays: Int = 7, maxTotalSizeMB: Int = 1024, now: Date = Date()) {
        self.retentionDays = retentionDays
        self.maxTotalSizeMB = maxTotalSizeMB
        self.now = now
    }

    /// 执行轮转，返回被删除的文件。
    @discardableResult
    public func rotate(in directory: URL) -> [URL] {
        let manager = FileManager.default
        guard let contents = try? manager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var files: [(url: URL, date: Date, size: Int)] = []
        for url in contents {
            guard Self.isLogFile(url.lastPathComponent) else { continue }
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey])
            guard values?.isRegularFile != false else { continue }
            let date = Self.fileDate(fromFileName: url.lastPathComponent)
                ?? values?.contentModificationDate
                ?? Date.distantPast
            files.append((url, date, values?.fileSize ?? 0))
        }

        var deleted: [URL] = []
        let cutoff = now.addingTimeInterval(-Double(max(retentionDays, 0)) * 86_400)
        var remaining: [(url: URL, date: Date, size: Int)] = []
        for file in files {
            if file.date < cutoff {
                try? manager.removeItem(at: file.url)
                deleted.append(file.url)
            } else {
                remaining.append(file)
            }
        }

        let limit = max(maxTotalSizeMB, 0) * 1024 * 1024
        var total = remaining.reduce(0) { $0 + $1.size }
        if total > limit {
            remaining.sort { lhs, rhs in
                if lhs.date == rhs.date { return lhs.url.lastPathComponent < rhs.url.lastPathComponent }
                return lhs.date < rhs.date
            }
            for file in remaining where total > limit {
                try? manager.removeItem(at: file.url)
                deleted.append(file.url)
                total -= file.size
            }
        }
        return deleted
    }

    /// 解析 `claudecow-YYYY-MM-DD.log` 的日期；其他文件返回 nil。
    public static func fileDate(fromFileName name: String) -> Date? {
        guard name.hasPrefix("claudecow-"), name.hasSuffix(".log") else { return nil }
        let start = name.index(name.startIndex, offsetBy: "claudecow-".count)
        let end = name.index(name.endIndex, offsetBy: -".log".count)
        let datePart = String(name[start..<end])
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: datePart)
    }

    public static func isLogFile(_ name: String) -> Bool {
        (name.hasPrefix("claudecow-") && name.hasSuffix(".log")) || name == "hook.log"
    }
}
