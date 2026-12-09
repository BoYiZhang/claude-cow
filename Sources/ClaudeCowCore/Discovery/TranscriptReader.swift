import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// 一条 transcript 的摘要信息。
public struct TranscriptInfo: Equatable, Sendable {
    public var path: String
    public var modifiedAt: Date
    public var aiTitle: String?
    public var lastPrompt: String?
    public var sessionId: String?
    public var model: String?
    public var firstTimestamp: Date?
    public var cwd: String?

    public init(
        path: String,
        modifiedAt: Date,
        aiTitle: String? = nil,
        lastPrompt: String? = nil,
        sessionId: String? = nil,
        model: String? = nil,
        firstTimestamp: Date? = nil,
        cwd: String? = nil
    ) {
        self.path = path
        self.modifiedAt = modifiedAt
        self.aiTitle = aiTitle
        self.lastPrompt = lastPrompt
        self.sessionId = sessionId
        self.model = model
        self.firstTimestamp = firstTimestamp
        self.cwd = cwd
    }

    public var fileURL: URL { URL(fileURLWithPath: path) }
    public var fileName: String { fileURL.lastPathComponent }
}

/// 定位并读取 Claude Code transcript（`~/.claude/projects/<slug>/*.jsonl`）。
public struct TranscriptReader: Sendable {
    public var projectsRoot: URL
    public var tailBytes: Int

    public init(projectsRoot: URL? = nil, tailBytes: Int = 64 * 1024) {
        if let projectsRoot {
            self.projectsRoot = projectsRoot
        } else {
            let configDirectory = Self.environmentValue("CLAUDE_CONFIG_DIR")
                ?? (NSHomeDirectory() as NSString).appendingPathComponent(".claude")
            self.projectsRoot = URL(fileURLWithPath: configDirectory, isDirectory: true)
                .appendingPathComponent("projects", isDirectory: true)
        }
        self.tailBytes = max(tailBytes, 4096)
    }

    /// cwd -> Claude Code 项目目录名（非字母数字与 `-` 替换为 `-`）。
    public static func slug(for cwd: String) -> String {
        var path = cwd.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.count > 1 && path.hasSuffix("/") {
            path = String(path.dropLast())
        }
        return path.replacingOccurrences(
            of: "[^A-Za-z0-9-]",
            with: "-",
            options: .regularExpression
        )
    }

    public func projectDirectory(for cwd: String) -> URL {
        projectsRoot.appendingPathComponent(Self.slug(for: cwd), isDirectory: true)
    }

    /// 该 cwd 下最近的 jsonl（mtime 倒序，默认最多 20 个）。
    public func recentTranscripts(cwd: String, limit: Int = 20) -> [TranscriptInfo] {
        let directory = projectDirectory(for: cwd)
        let manager = FileManager.default
        guard let contents = try? manager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let candidates: [(URL, Date)] = contents.compactMap { url in
            guard url.pathExtension.lowercased() == "jsonl" else { return nil }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
            guard values?.isRegularFile != false else { return nil }
            let modified = values?.contentModificationDate ?? Date.distantPast
            return (url, modified)
        }
        .sorted { lhs, rhs in
            if lhs.1 == rhs.1 { return lhs.0.lastPathComponent > rhs.0.lastPathComponent }
            return lhs.1 > rhs.1
        }

        return candidates.prefix(max(limit, 0)).map { url, modified in
            readTail(at: url, modifiedAt: modified)
        }
    }

    /// 扫描所有项目目录下最近 `days` 天的对话（按文件 mtime 过滤）。
    ///
    /// 只保留有 `aiTitle` 或 `lastPrompt` 的对话，避免空壳与子会话噪音；
    /// 按 mtime 倒序，最多返回 `limit` 条。每个文件只读尾部。
    public func recentConversations(days: Int = 7, limit: Int = 1000, now: Date = Date()) -> [TranscriptInfo] {
        let cutoff = now.addingTimeInterval(-Double(max(days, 0)) * 86_400)
        let manager = FileManager.default

        guard let projectDirectories = try? manager.contentsOfDirectory(
            at: projectsRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var candidates: [(url: URL, modified: Date)] = []
        for directory in projectDirectories {
            guard (try? directory.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else {
                continue
            }
            guard let contents = try? manager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for url in contents {
                guard url.pathExtension.lowercased() == "jsonl" else { continue }
                let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
                guard values?.isRegularFile != false else { continue }
                let modified = values?.contentModificationDate ?? Date.distantPast
                guard modified >= cutoff else { continue }
                candidates.append((url, modified))
            }
        }

        candidates.sort { lhs, rhs in
            if lhs.modified == rhs.modified {
                return lhs.url.path > rhs.url.path
            }
            return lhs.modified > rhs.modified
        }

        var results: [TranscriptInfo] = []
        for candidate in candidates {
            guard results.count < max(limit, 0) else { break }

            var info = readTail(at: candidate.url, modifiedAt: candidate.modified)
            if let sessionId = info.sessionId?.trimmingCharacters(in: .whitespacesAndNewlines),
               !sessionId.isEmpty {
                info.sessionId = sessionId
            } else {
                info.sessionId = candidate.url.deletingPathExtension().lastPathComponent
            }
            if info.cwd?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
                info.cwd = Self.inferredCWD(fromSlug: candidate.url.deletingLastPathComponent().lastPathComponent)
            }

            let hasTitle = !(info.aiTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            let hasPrompt = !(info.lastPrompt?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            guard hasTitle || hasPrompt else { continue }

            results.append(info)
        }
        return results
    }

    /// 从项目目录 slug 尽力还原 cwd（仅用于 transcript 缺失 cwd 时兜底）。
    static func inferredCWD(fromSlug slug: String) -> String? {
        guard slug.hasPrefix("-"), slug.count > 1 else { return nil }
        let body = slug.dropFirst().replacingOccurrences(of: "-", with: "/")
        return body.isEmpty ? nil : "/" + body
    }

    /// 读取单个 transcript 的尾部（ai-title / last-prompt / sessionId）与首时间戳。
    public func readTail(at url: URL, modifiedAt: Date? = nil) -> TranscriptInfo {
        let modified = modifiedAt
            ?? (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            ?? Date.distantPast

        var info = TranscriptInfo(path: url.path, modifiedAt: modified)

        if let (tail, truncated) = readData(at: url, maxBytes: tailBytes, fromEnd: true) {
            let lines = String(decoding: tail, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: true)
            let usable = truncated ? Array(lines.dropFirst()) : lines
            for line in usable.reversed() {
                guard let object = Self.jsonObject(from: line) else { continue }
                let type = (object["type"] as? String)?.lowercased()
                if info.lastPrompt == nil, type == "last-prompt" {
                    info.lastPrompt = Self.firstString(
                        in: object,
                        keys: ["lastPrompt", "prompt", "text", "content"]
                    )
                }
                if info.aiTitle == nil, type == "ai-title" {
                    info.aiTitle = Self.firstString(
                        in: object,
                        keys: ["title", "aiTitle", "text", "content"]
                    )
                }
                if info.sessionId == nil {
                    info.sessionId = Self.firstString(in: object, keys: ["sessionId", "session_id"])
                }
                if info.model == nil, type == "assistant" {
                    let candidate = Self.nestedString(in: object, key: "message", nestedKey: "model")
                    if let usable = Self.usableModel(candidate) {
                        info.model = usable
                    }
                }
                if info.cwd == nil {
                    info.cwd = Self.firstString(in: object, keys: ["cwd"])
                }
                if info.aiTitle != nil && info.lastPrompt != nil && info.sessionId != nil
                    && info.model != nil && info.cwd != nil {
                    break
                }
            }
        }

        if let (head, _) = readData(at: url, maxBytes: 32 * 1024, fromEnd: false) {
            for line in String(decoding: head, as: UTF8.self).split(separator: "\n") {
                guard let object = Self.jsonObject(from: line) else { continue }
                if let sessionId = Self.firstString(in: object, keys: ["sessionId", "session_id"]),
                   info.sessionId == nil {
                    info.sessionId = sessionId
                }
                if let timestamp = Self.date(from: object["timestamp"] as? String) {
                    info.firstTimestamp = timestamp
                    break
                }
            }
        }

        return info
    }

    /// 在 transcript 内容中查找文本（用于回填打分，默认最多读 4MB）。
    public func contains(_ needle: String, inTranscriptAt url: URL, maxBytes: Int = 4 * 1024 * 1024) -> Bool {
        let trimmed = needle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard let (data, _) = readData(at: url, maxBytes: maxBytes, fromEnd: false) else {
            return false
        }
        let text = String(decoding: data, as: UTF8.self)
        if text.contains(trimmed) {
            return true
        }
        // JSON 会把换行转义为 \n。
        let escaped = trimmed.replacingOccurrences(of: "\n", with: "\\n")
        return escaped != trimmed && text.contains(escaped)
    }

    // MARK: - 内部实现

    private func readData(at url: URL, maxBytes: Int, fromEnd: Bool) -> (Data, Bool)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        let limit = UInt64(max(maxBytes, 1))
        let truncated = size > limit
        let offset = fromEnd ? (truncated ? size - limit : 0) : 0
        do {
            try handle.seek(toOffset: offset)
            let remaining = size > offset ? size - offset : 0
            let readLength = Int(min(limit, remaining))
            let data = try handle.read(upToCount: readLength) ?? Data()
            return (data, truncated)
        } catch {
            return nil
        }
    }

    private static func usableModel(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty,
              !value.hasPrefix("<"),
              !value.lowercased().contains("synthetic") else {
            return nil
        }
        return value
    }

    private static func jsonObject(from line: Substring) -> [String: Any]? {
        guard let data = line.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func firstString(in object: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = object[key] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return value }
            }
            if let nested = object[key] as? [String: Any],
               let value = nested["text"] as? String,
               !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return value
            }
        }
        return nil
    }

    private static func nestedString(in object: [String: Any], key: String, nestedKey: String) -> String? {
        guard let nested = object[key] as? [String: Any],
              let value = nested[nestedKey] as? String else {
            return nil
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : value
    }

    private static func date(from string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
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
