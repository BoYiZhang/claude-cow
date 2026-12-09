import Foundation

/// 扫描本地 transcript，汇总当天 assistant 消息的 token 用量。
///
/// 先按文件修改时间过滤出当天的 jsonl，再逐行解析带 `timestamp` 的 assistant 消息；
/// 跨项目、跨模型直接累加，只从 transcript 读取用量，不涉及任何金额/价格。
public struct TokenUsageService: @unchecked Sendable {
    public var transcriptRoot: URL
    public var calendar: Calendar
    private let fileManager: FileManager
    private static let readChunkSize = 64 * 1024

    public init(
        transcriptRoot: URL? = nil,
        calendar: Calendar = .current,
        fileManager: FileManager = .default
    ) {
        if let transcriptRoot {
            self.transcriptRoot = transcriptRoot
        } else {
            let configDirectory = Self.environmentValue("CLAUDE_CONFIG_DIR")
                ?? (NSHomeDirectory() as NSString).appendingPathComponent(".claude")
            self.transcriptRoot = URL(fileURLWithPath: configDirectory, isDirectory: true)
                .appendingPathComponent("projects", isDirectory: true)
        }
        self.calendar = calendar
        self.fileManager = fileManager
    }

    /// 汇总 `now` 所在本地自然日的用量；目录不存在或没有数据返回 `.zero`。
    public func todayUsage(now: Date = Date()) -> TokenUsage {
        guard let day = calendar.dateInterval(of: .day, for: now) else { return .zero }
        guard let enumerator = fileManager.enumerator(
            at: transcriptRoot,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return .zero
        }

        var usage = TokenUsage.zero
        for case let url as URL in enumerator {
            guard url.pathExtension.lowercased() == "jsonl" else { continue }
            let values = try? url.resourceValues(
                forKeys: [.isRegularFileKey, .contentModificationDateKey]
            )
            guard values?.isRegularFile != false,
                  let modified = values?.contentModificationDate,
                  day.contains(modified) else {
                continue
            }
            accumulate(parseFile(at: url, day: day), into: &usage)
        }
        return usage
    }

    // MARK: - 内部实现

    private func parseFile(at url: URL, day: DateInterval) -> TokenUsage {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .zero }
        defer { try? handle.close() }

        var usage = TokenUsage.zero
        var buffer = Data()
        while true {
            let chunk: Data?
            do {
                chunk = try handle.read(upToCount: Self.readChunkSize)
            } catch {
                break
            }
            guard let chunk, !chunk.isEmpty else { break }
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 0x0A) {
                accumulate(Self.parseLine(buffer[buffer.startIndex..<newline], day: day), into: &usage)
                buffer.removeSubrange(buffer.startIndex...newline)
            }
        }
        if !buffer.isEmpty {
            accumulate(Self.parseLine(buffer[buffer.startIndex...], day: day), into: &usage)
        }
        return usage
    }

    private static func parseLine(_ data: Data, day: DateInterval) -> TokenUsage {
        guard !data.isEmpty,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (object["type"] as? String)?.lowercased() == "assistant",
              let timestamp = object["timestamp"] as? String,
              let date = parseDate(timestamp),
              day.contains(date),
              let message = object["message"] as? [String: Any],
              let usage = message["usage"] as? [String: Any] else {
            return .zero
        }
        return TokenUsage(
            inputTokens: intValue(usage["input_tokens"]),
            outputTokens: intValue(usage["output_tokens"]),
            cacheWriteTokens: intValue(usage["cache_creation_input_tokens"]),
            cacheReadTokens: intValue(usage["cache_read_input_tokens"])
        )
    }

    private func accumulate(_ line: TokenUsage, into usage: inout TokenUsage) {
        usage.inputTokens += line.inputTokens
        usage.outputTokens += line.outputTokens
        usage.cacheWriteTokens += line.cacheWriteTokens
        usage.cacheReadTokens += line.cacheReadTokens
    }

    private static func intValue(_ value: Any?) -> Int {
        switch value {
        case let value as Int: return value
        case let value as Int64: return Int(value)
        case let value as Double: return Int(value)
        case let value as NSNumber: return value.intValue
        case let value as String: return Int(value) ?? 0
        default: return 0
        }
    }

    private static func parseDate(_ string: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: string) {
            return date
        }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: string)
    }

    private static func environmentValue(_ key: String) -> String? {
        guard let pointer = getenv(key) else { return nil }
        let value = String(cString: pointer).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
