import Foundation

/// sessions.json 的落盘格式。
struct PersistedState: Codable {
    var version: Int
    var records: [SessionRecord]

    init(version: Int = 1, records: [SessionRecord]) {
        self.version = version
        self.records = records
    }
}

/// 会话状态持久化：原子写 + `.bak` + 损坏恢复 + done 归档。
final class Persistence {
    /// done 记录在 state 中的上限，超出部分归档到 jsonl。
    static let maxDoneRecords = 2000

    private let paths: AppPaths
    private let logger: AppLogger?
    private let encoder = AtomicFile.makeEncoder()
    private let decoder = AtomicFile.makeDecoder()

    init(paths: AppPaths, logger: AppLogger? = nil) {
        self.paths = paths
        self.logger = logger
    }

    /// 读取状态；损坏时改名并从 `.bak` 恢复。
    func load() -> [SessionRecord] {
        paths.ensureDirectories(createSpool: false)
        let manager = FileManager.default

        if manager.fileExists(atPath: paths.stateFile.path) {
            do {
                let data = try Data(contentsOf: paths.stateFile)
                let state = try decoder.decode(PersistedState.self, from: data)
                return normalized(archiveIfNeeded(state.records))
            } catch {
                let corruptURL = corruptFileURL()
                try? manager.moveItem(at: paths.stateFile, to: corruptURL)
                logger?.log(.warn, "store", "sessions.json 损坏，已改名为 \(corruptURL.lastPathComponent)")
            }
        }

        // 从 .bak 恢复（主文件缺失或损坏）。
        if manager.fileExists(atPath: paths.backupStateFile.path),
           let data = try? Data(contentsOf: paths.backupStateFile),
           let state = try? decoder.decode(PersistedState.self, from: data) {
            let records = normalized(archiveIfNeeded(state.records))
            // 主文件已被改名，这里不会覆盖有效 .bak。
            if let encoded = try? encoder.encode(PersistedState(records: records)) {
                try? AtomicFile.write(encoded, to: paths.stateFile)
            }
            logger?.log(.warn, "store", "已从 sessions.json.bak 恢复 \(records.count) 条记录")
            return records
        }

        logger?.log(.error, "store", "sessions.json 与备份均不可用，使用空状态")
        return []
    }

    /// 写入状态：先备份现有文件，再原子替换。返回归档后实际持久化的记录。
    @discardableResult
    func save(_ records: [SessionRecord]) throws -> [SessionRecord] {
        paths.ensureDirectories(createSpool: false)
        let archived = archiveIfNeeded(records)
        let state = PersistedState(records: archived)
        let data = try encoder.encode(state)
        AtomicFile.backup(paths.stateFile, to: paths.backupStateFile)
        try AtomicFile.write(data, to: paths.stateFile)
        return archived
    }

    /// done 超过上限时把最旧的归档到 sessions-archive.jsonl，返回保留的记录。
    @discardableResult
    // MARK: - 内部实现

    /// 旧数据缺少 terminalKind 时按 iTerm 身份推断，避免活跃判定退化为 unknown。
    private func normalized(_ records: [SessionRecord]) -> [SessionRecord] {
        records.map { record in
            var record = record
            record.inferTerminalKindIfMissing()
            return record
        }
    }

    func archiveIfNeeded(_ records: [SessionRecord]) -> [SessionRecord] {
        // 置顶的已完成记录永远保留，不参与 2000 条归档上限。
        let unpinnedDone = records.filter { $0.status == .done && !$0.pinned }
        guard unpinnedDone.count > Self.maxDoneRecords else {
            return records
        }

        let sortedDone = unpinnedDone.sorted { lhs, rhs in
            let left = lhs.closedAt ?? lhs.lastActivityAt
            let right = rhs.closedAt ?? rhs.lastActivityAt
            if left == right { return lhs.id < rhs.id }
            return left > right
        }
        let keptDoneIDs = Set(sortedDone.prefix(Self.maxDoneRecords).map(\.id))
        let archived = sortedDone.dropFirst(Self.maxDoneRecords)

        if !archived.isEmpty {
            appendToArchive(Array(archived))
        }

        return records.filter { record in
            record.status != .done || record.pinned || keptDoneIDs.contains(record.id)
        }
    }

    private func appendToArchive(_ records: [SessionRecord]) {
        let encoder = AtomicFile.makeCompactEncoder()
        var payload = Data()
        for record in records {
            guard let line = try? encoder.encode(record) else { continue }
            payload.append(line)
            payload.append(0x0A)
        }
        guard !payload.isEmpty else { return }
        paths.ensureDirectories(createSpool: false)
        let manager = FileManager.default
        if !manager.fileExists(atPath: paths.archiveFile.path) {
            manager.createFile(atPath: paths.archiveFile.path, contents: nil)
        }
        if let handle = try? FileHandle(forWritingTo: paths.archiveFile) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: payload)
        }
    }

    private func corruptFileURL() -> URL {
        let timestamp = Int64(Date().timeIntervalSince1970 * 1000)
        return paths.base.appendingPathComponent("sessions.corrupt.\(timestamp).json")
    }
}
