import Foundation

/// 会话状态存储：消费 spool 事件、合并状态机、持久化。
///
/// 所有公开方法线程安全；`onChange` 在状态变更并落盘后同步回调。
public final class SessionStore: @unchecked Sendable {
    public typealias ChangeHandler = () -> Void

    private let paths: AppPaths
    private let logger: AppLogger?
    private let persistence: Persistence
    private let lock = NSRecursiveLock()
    private var storage: [SessionRecord] = []
    private var loaded = false

    /// 状态变更回调（不含回调线程保证，UI 侧自行切主线程）。
    public var onChange: ChangeHandler?

    public init(paths: AppPaths, logger: AppLogger? = nil) {
        self.paths = paths
        self.logger = logger
        self.persistence = Persistence(paths: paths, logger: logger)
    }

    /// 当前记录（active 按 openedAt 倒序在前，done 按 closedAt 倒序在后）。
    public var records: [SessionRecord] {
        lock.lock()
        defer { lock.unlock() }
        return Self.sorted(storage)
    }

    /// 从磁盘加载状态。
    public func load() {
        lock.lock()
        storage = persistence.load()
        loaded = true
        // 清理历史遗留的空壳记录，并把清理结果写回磁盘。
        let removed = purgeContentlessShellsLocked()
        if !removed.isEmpty {
            do {
                try persistLocked()
            } catch {
                logger?.log(.error, "store", "清理空壳会话落盘失败: \(error)")
            }
        }
        let count = storage.count
        lock.unlock()
        logger?.log(.info, "store", "已加载 \(count) 条会话记录")
        notifyChange()
    }

    /// 是否已加载。
    public var isLoaded: Bool {
        lock.lock()
        defer { lock.unlock() }
        return loaded
    }

    // MARK: - 事件处理

    /// 处理 spool 目录内全部待处理事件，返回处理的文件数。
    ///
    /// 事件成功落盘后删除 spool 文件；解析失败的文件会被删除并记录日志。
    @discardableResult
    public func processPendingEvents() -> Int {
        if !isLoaded {
            load()
        }
        let files = pendingSpoolFiles()
        guard !files.isEmpty else { return 0 }

        var processed = 0
        var changed = false
        for file in files {
            let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
            let modificationDate = attributes?[.modificationDate] as? Date
            let data: Data
            do {
                data = try Data(contentsOf: file)
            } catch {
                logger?.log(.warn, "store", "读取 spool 文件失败 \(file.lastPathComponent): \(error)")
                continue
            }

            var event: HookEvent
            do {
                event = try HookEvent(data: data)
            } catch {
                logger?.log(.warn, "store", "忽略无法解析的 spool 文件 \(file.lastPathComponent): \(error)")
                // 毒文件不参与重试，避免死循环。
                try? FileManager.default.removeItem(at: file)
                continue
            }
            if event.eventAtMs <= 0 {
                let fallback = modificationDate ?? Date()
                event.eventAtMs = Int64(fallback.timeIntervalSince1970 * 1000)
            }

            lock.lock()
            let applied = applyEventLocked(event)
            if applied {
                do {
                    try persistLocked()
                    changed = true
                } catch {
                    lock.unlock()
                    logger?.log(.error, "store", "事件落盘失败，保留 spool 文件 \(file.lastPathComponent): \(error)")
                    continue
                }
            }
            lock.unlock()

            try? FileManager.default.removeItem(at: file)
            processed += 1
        }

        if changed {
            notifyChange()
        }
        return processed
    }

    /// 应用单条事件，返回状态是否有变化。
    @discardableResult
    func apply(_ event: HookEvent) -> Bool {
        lock.lock()
        let changed = applyEventLocked(event)
        if changed {
            do {
                try persistLocked()
            } catch {
                logger?.log(.error, "store", "状态落盘失败: \(error)")
            }
        }
        lock.unlock()
        if changed { notifyChange() }
        return changed
    }

    // MARK: - 回填

    /// 合并首次回填结果，按 UUID / tty / sessionId 去重并保留手动字段。
    public func upsertBackfill(_ incomingRecords: [SessionRecord]) {
        guard !incomingRecords.isEmpty else { return }
        lock.lock()
        for incoming in incomingRecords {
            let ownerIndex: Int
            if let index = matchIndexLocked(incoming) {
                storage[index] = mergeBackfill(existing: storage[index], incoming: incoming)
                ownerIndex = index
            } else {
                storage.append(incoming)
                ownerIndex = storage.count - 1
            }
            // 回填只对活进程产记录，视为窗格观测：让该窗格的当前会话接管。
            claimPaneLocked(ownerIndex: ownerIndex, at: Date())
        }
        do {
            try persistLocked()
        } catch {
            logger?.log(.error, "store", "回填结果落盘失败: \(error)")
        }
        lock.unlock()
        notifyChange()
    }

    /// 合并历史 transcript 扫描结果，仅按 sessionId / id 去重。
    ///
    /// 已存在的记录只更新元数据，保留状态、置顶、手动完成、标题覆盖与用户分组；
    /// 活跃记录不会被历史数据改成 done。
    public func upsertHistorical(_ incomingRecords: [SessionRecord]) {
        guard !incomingRecords.isEmpty else { return }
        lock.lock()
        for incoming in incomingRecords {
            if let index = indexLocked(id: incoming.sessionId ?? incoming.id) {
                storage[index] = mergeHistorical(existing: storage[index], incoming: incoming)
            } else {
                storage.append(incoming)
            }
        }
        do {
            try persistLocked()
        } catch {
            logger?.log(.error, "store", "历史导入落盘失败: \(error)")
        }
        lock.unlock()
        notifyChange()
    }

    // MARK: - 手动操作

    public func markDone(id: String, manual: Bool, reason: CloseReason? = nil) {
        lock.lock()
        guard let index = indexLocked(id: id) else {
            lock.unlock()
            return
        }
        let now = Date()
        storage[index].status = .done
        storage[index].closedAt = now
        storage[index].closeReason = manual ? .manual : (reason ?? .sessionEnd)
        if manual {
            storage[index].manuallyDone = true
        }
        storage[index].missingTicks = 0
        do {
            try persistLocked()
        } catch {
            logger?.log(.error, "store", "标记完成落盘失败: \(error)")
        }
        lock.unlock()
        notifyChange()
    }

    public func reactivate(id: String) {
        lock.lock()
        guard let index = indexLocked(id: id) else {
            lock.unlock()
            return
        }
        storage[index].status = .active
        storage[index].closedAt = nil
        storage[index].closeReason = nil
        storage[index].sessionEndedAt = nil
        storage[index].manuallyDone = false
        storage[index].missingTicks = 0
        storage[index].openedAt = Date()
        storage[index].lastActivityAt = Date()
        do {
            try persistLocked()
        } catch {
            logger?.log(.error, "store", "重新激活落盘失败: \(error)")
        }
        lock.unlock()
        notifyChange()
    }

    public func togglePin(id: String) {
        lock.lock()
        guard let index = indexLocked(id: id) else {
            lock.unlock()
            return
        }
        storage[index].pinned.toggle()
        do {
            try persistLocked()
        } catch {
            logger?.log(.error, "store", "置顶落盘失败: \(error)")
        }
        lock.unlock()
        notifyChange()
    }

    public func setTitle(id: String, title: String?) {
        lock.lock()
        guard let index = indexLocked(id: id) else {
            lock.unlock()
            return
        }
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        storage[index].titleOverride = (trimmed?.isEmpty ?? true) ? nil : trimmed
        do {
            try persistLocked()
        } catch {
            logger?.log(.error, "store", "标题落盘失败: \(error)")
        }
        lock.unlock()
        notifyChange()
    }

    public func setCategory(id: String, category: String?) {
        lock.lock()
        guard let index = indexLocked(id: id) else {
            lock.unlock()
            return
        }
        let trimmed = category?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, !trimmed.isEmpty {
            storage[index].groupKey = "user:" + trimmed
            storage[index].groupTitle = trimmed
        } else {
            storage[index].groupKey = nil
            storage[index].groupTitle = nil
        }
        do {
            try persistLocked()
        } catch {
            logger?.log(.error, "store", "分组落盘失败: \(error)")
        }
        lock.unlock()
        notifyChange()
    }

    // MARK: - 存活检测

    /// 应用一次存活检测结果。
    ///
    /// - 手动完成的记录不被轮询改变状态；
    /// - 未知终端只按 claude 进程存活判断，不被任何终端快照判完成；
    /// - 已知终端且快照可用时，快照中缺失即视为窗口关闭；存在则保持活跃；
    /// - 已知终端但快照不可用时保持活跃，不自动判完成；
    /// - 连续 2 次缺失才判 done。
    public func applyLiveness(_ results: [LivenessResult]) {
        guard !results.isEmpty else { return }
        var changed = false
        lock.lock()
        for result in results {
            guard let index = indexLocked(id: result.recordId) else { continue }
            var record = storage[index]
            guard !record.manuallyDone, record.status == .active else { continue }

            let missing: (Bool, CloseReason)
            if record.terminalKind == .unknown {
                missing = (result.processRunning == false, .processExited)
            } else if result.snapshotAvailable {
                if result.sessionFound == false {
                    missing = (true, .windowClosed)
                } else if result.sessionFound == true {
                    // 窗口仍在：忽略进程存活状态。
                    missing = (false, .windowClosed)
                } else {
                    // 没有可匹配的窗口身份：走进程兜底。
                    missing = (result.processRunning == false, .processExited)
                }
            } else {
                // 终端未运行或快照失败：无法判断窗口是否关闭，保持活跃。
                missing = (false, .processExited)
            }

            if missing.0 {
                record.missingTicks += 1
                if record.missingTicks >= 2 {
                    record.status = .done
                    record.closeReason = missing.1
                    record.closedAt = Date()
                    logger?.log(.info, "liveness", "会话 \(record.id) 判为 \(missing.1.rawValue)")
                }
            } else if record.missingTicks != 0 {
                record.missingTicks = 0
            }
            if record != storage[index] {
                storage[index] = record
                changed = true
            }
        }
        if changed {
            // 本轮判为完成的会话若没有任何内容，直接丢弃，避免留下空壳。
            _ = purgeContentlessShellsLocked()
            do {
                try persistLocked()
            } catch {
                logger?.log(.error, "store", "存活状态落盘失败: \(error)")
            }
        }
        lock.unlock()
        if changed { notifyChange() }
    }

    // MARK: - 持久化

    public func save() {
        lock.lock()
        do {
            try persistLocked()
        } catch {
            logger?.log(.error, "store", "保存会话状态失败: \(error)")
        }
        lock.unlock()
    }

    // MARK: - 内部实现

    private func applyEventLocked(_ event: HookEvent) -> Bool {
        let key = event.sessionId
        switch event.event {
        case .sessionStart:
            if let index = indexLocked(id: key) {
                var record = storage[index]
                // 单调去重：SessionStart 只接受严格更新的事件。
                guard event.eventAtMs > record.lastEventAtMs else { return false }
                let resume = (event.source?.lowercased() == "resume")
                record.status = .active
                record.closedAt = nil
                record.closeReason = nil
                record.sessionEndedAt = nil
                record.manuallyDone = false
                record.missingTicks = 0
                record.lastEventAtMs = event.eventAtMs
                record.lastActivityAt = event.eventDate
                if resume {
                    record.openedAt = event.eventDate
                    record.resumeCount += 1
                }
                if let value = event.transcriptPath { record.transcriptPath = value }
                if let value = event.cwd { record.cwd = value }
                if let value = event.model { record.model = value }
                record.terminalKind = Self.updatedTerminalKind(current: record.terminalKind, event: event)
                // 只有 iTerm2 会话才保存 ITERM_SESSION_ID；Terminal 等终端可能
                // 从父进程环境继承该值，不能用于跨终端窗格匹配。
                if record.terminalKind == .iterm2 {
                    if let value = event.itermSessionId { record.itermSessionKey = value }
                    if let value = event.itermUUID { record.itermUUID = value }
                } else {
                    record.itermSessionKey = nil
                    record.itermUUID = nil
                }
                if let value = ShellQuoting.normalizedTTY(event.tty) { record.tty = value }
                if let value = event.claudePID { record.claudePID = value }
                record.source = record.source == .backfill ? .hook : record.source
                storage[index] = record
                claimPaneLocked(ownerIndex: index, at: event.eventDate)
                return true
            }

            if let index = syntheticIndexLocked(for: event) {
                storage[index] = adoptSynthetic(storage[index], event: event)
                claimPaneLocked(ownerIndex: index, at: event.eventDate)
                return true
            }

            let kind = TerminalKind(termProgram: event.termProgram) ?? .unknown
            var record = SessionRecord(
                id: key,
                sessionId: key,
                transcriptPath: event.transcriptPath,
                itermUUID: kind == .iterm2 ? event.itermUUID : nil,
                itermSessionKey: kind == .iterm2 ? event.itermSessionId : nil,
                terminalKind: kind,
                tty: ShellQuoting.normalizedTTY(event.tty),
                claudePID: event.claudePID,
                cwd: event.cwd,
                model: event.model,
                createdAt: event.eventDate,
                openedAt: event.eventDate,
                lastActivityAt: event.eventDate,
                source: .hook,
                lastEventAtMs: event.eventAtMs
            )
            record.resumeCount = event.source?.lowercased() == "resume" ? 1 : 0
            storage.append(record)
            claimPaneLocked(ownerIndex: storage.count - 1, at: event.eventDate)
            logger?.log(.info, "store", "新增会话 \(key)")
            return true

        case .sessionEnd:
            guard let index = indexLocked(id: key) else { return false }
            var record = storage[index]
            guard event.eventAtMs >= record.lastEventAtMs else { return false }

            // 事件携带 TERM_PROGRAM 时先补全终端类型，再决定窗口身份与完成判定。
            record.terminalKind = Self.updatedTerminalKind(current: record.terminalKind, event: event)
            if record.terminalKind == .iterm2 {
                if let value = event.itermSessionId { record.itermSessionKey = value }
                if let value = event.itermUUID { record.itermUUID = value }
            } else {
                record.itermSessionKey = nil
                record.itermUUID = nil
            }
            if let value = ShellQuoting.normalizedTTY(event.tty) { record.tty = value }

            let hasWindowIdentity = record.itermUUID != nil || record.tty != nil
            if record.terminalKind != .unknown, hasWindowIdentity {
                // 窗口仍在时 SessionEnd 只记录结束时间，状态保持活跃。
                guard !record.manuallyDone, record.status == .active else { return false }
                record.sessionEndedAt = event.eventDate
                record.lastActivityAt = event.eventDate
                record.lastEventAtMs = event.eventAtMs
                record.missingTicks = 0
                storage[index] = record
                logger?.log(.info, "store", "会话 \(key) 收到 SessionEnd，窗口仍在则保持活跃")
                return true
            }

            // 未知终端或没有窗口身份：只能按结束事件关闭。
            record.status = .done
            record.closeReason = .sessionEnd
            record.closedAt = event.eventDate
            record.lastActivityAt = event.eventDate
            record.lastEventAtMs = event.eventAtMs
            record.missingTicks = 0
            storage[index] = record
            logger?.log(.info, "store", "会话 \(key) 收到 SessionEnd")
            // 会话结束时如果没有任何可展示内容，记录没有保留价值。
            _ = purgeContentlessShellsLocked()
            return true
        }
    }

    /// 同 tty 的 synthetic 回填记录在 2 分钟内可被真实会话收养。
    private func syntheticIndexLocked(for event: HookEvent) -> Int? {
        guard let tty = ShellQuoting.normalizedTTY(event.tty) else { return nil }
        let eventDate = event.eventDate
        for (index, record) in storage.enumerated() {
            guard record.source == .backfill,
                  record.sessionId == nil,
                  record.id.hasPrefix("tty:"),
                  let recordTTY = ShellQuoting.normalizedTTY(record.tty),
                  recordTTY == tty else {
                continue
            }
            if abs(eventDate.timeIntervalSince(record.createdAt)) <= 120 {
                return index
            }
        }
        return nil
    }

    private func adoptSynthetic(_ synthetic: SessionRecord, event: HookEvent) -> SessionRecord {
        var record = synthetic
        let keepPinned = synthetic.pinned
        let keepTitle = synthetic.titleOverride
        let keepManual = synthetic.manuallyDone
        let keepUserGroup = synthetic.groupKey?.hasPrefix("user:") == true ? synthetic.groupKey : nil
        let keepUserGroupTitle = synthetic.groupTitle

        record.id = event.sessionId
        record.sessionId = event.sessionId
        record.transcriptPath = event.transcriptPath ?? synthetic.transcriptPath
        record.cwd = event.cwd ?? synthetic.cwd
        record.model = event.model ?? synthetic.model
        record.terminalKind = Self.updatedTerminalKind(current: synthetic.terminalKind, event: event)
        if record.terminalKind == .iterm2 {
            record.itermUUID = event.itermUUID ?? synthetic.itermUUID
            record.itermSessionKey = event.itermSessionId ?? synthetic.itermSessionKey
        } else {
            record.itermUUID = nil
            record.itermSessionKey = nil
        }
        record.tty = ShellQuoting.normalizedTTY(event.tty) ?? synthetic.tty
        record.claudePID = event.claudePID ?? synthetic.claudePID
        record.source = .hook
        record.pinned = keepPinned
        record.titleOverride = keepTitle
        record.manuallyDone = keepManual
        record.missingTicks = 0
        record.openedAt = event.eventDate
        record.lastActivityAt = event.eventDate
        record.lastEventAtMs = max(synthetic.lastEventAtMs, event.eventAtMs)
        record.groupKey = keepUserGroup ?? synthetic.groupKey
        record.groupTitle = keepUserGroup != nil ? keepUserGroupTitle : synthetic.groupTitle
        if keepManual {
            record.status = .done
            record.closeReason = .manual
        } else {
            record.status = .active
            record.closeReason = nil
            record.closedAt = nil
        }
        logger?.log(.info, "store", "synthetic 记录 \(synthetic.id) 被真实会话 \(event.sessionId) 收养")
        return record
    }

    /// 两条记录是否指向同一个窗格：仅 iTerm2 之间可按 UUID 匹配，tty 匹配对所有终端保留。
    ///
    /// 不同终端类型共用同一 tty 的情况不存在；UUID 则可能因环境变量继承而跨终端泄漏，
    /// 因此非 iTerm2 记录绝不按 UUID 判同窗格。
    private func sharesPane(_ lhs: SessionRecord, _ rhs: SessionRecord) -> Bool {
        if lhs.terminalKind == .iterm2, rhs.terminalKind == .iterm2,
           let lhsUUID = ShellQuoting.normalizedUUID(lhs.itermUUID),
           let rhsUUID = ShellQuoting.normalizedUUID(rhs.itermUUID),
           lhsUUID == rhsUUID {
            return true
        }
        if let lhsTTY = ShellQuoting.normalizedTTY(lhs.tty),
           let rhsTTY = ShellQuoting.normalizedTTY(rhs.tty),
           lhsTTY == rhsTTY {
            return true
        }
        return false
    }

    /// 根据事件的 TERM_PROGRAM 推导记录终端类型。
    ///
    /// 可识别的值以事件为准；携带了无法识别的值（Warp、vscode 等）时降级为 unknown；
    /// 事件未携带该字段时保持当前值。
    private static func updatedTerminalKind(current: TerminalKind, event: HookEvent) -> TerminalKind {
        if let detected = TerminalKind(termProgram: event.termProgram) {
            return detected
        }
        let termProgram = event.termProgram?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return termProgram.isEmpty ? current : .unknown
    }

    /// 两条记录是否可证明来自同一个 claude 进程。
    private func sameClaudeProcess(_ lhs: SessionRecord, _ rhs: SessionRecord) -> Bool {
        guard let lhsPID = lhs.claudePID, let rhsPID = rhs.claudePID, lhsPID == rhsPID else {
            return false
        }
        if let lhsStart = lhs.claudeStart, let rhsStart = rhs.claudeStart, lhsStart != rhsStart {
            return false
        }
        return true
    }

    /// 无身份的观测能否与已有记录按窗格绑定。
    ///
    /// 已有记录有 sessionId 而观测没有身份时，只有能证明是同一进程才允许绑定，
    /// 避免 synthetic 回填改写或抢占 Hook 记录。
    private func bindableByPane(_ existing: SessionRecord, _ incoming: SessionRecord) -> Bool {
        if existing.sessionId != nil && incoming.sessionId == nil {
            return sameClaudeProcess(existing, incoming)
        }
        return true
    }

    /// 让指定窗格的当前会话接管该窗格：同一窗格的其他活跃会话转完成。
    ///
    /// 返回是否有其他记录被接管。
    @discardableResult
    private func claimPaneLocked(ownerIndex: Int, at date: Date) -> Bool {
        guard storage.indices.contains(ownerIndex) else { return false }
        let owner = storage[ownerIndex]
        let hasPane = ShellQuoting.normalizedUUID(owner.itermUUID) != nil
            || ShellQuoting.normalizedTTY(owner.tty) != nil
        guard hasPane, owner.status == .active else { return false }

        var changed = false
        for index in storage.indices where index != ownerIndex {
            guard storage[index].status == .active,
                  sharesPane(owner, storage[index]),
                  storage[index].sessionId != owner.sessionId else {
                continue
            }
            storage[index].status = .done
            storage[index].closeReason = .replaced
            storage[index].closedAt = date
            storage[index].missingTicks = 0
            changed = true
            logger?.log(
                .info,
                "store",
                "会话 \(storage[index].id) 被同一窗格的新会话 \(owner.id) 接管，转为完成"
            )
        }
        if changed {
            // 被接管的旧会话若没有任何内容，转为完成后直接丢弃。
            _ = purgeContentlessShellsLocked()
        }
        return changed
    }

    private func mergeBackfill(existing: SessionRecord, incoming: SessionRecord) -> SessionRecord {
        let hookBound = existing.source == .hook && existing.sessionId != nil
        // 无身份的回填观测不能改写或抢占已由 Hook 绑定的记录。
        if hookBound && incoming.sessionId == nil {
            return existing
        }
        var merged = existing
        // 只有能证明是同一会话时才允许做状态迁移：有 incoming sessionId，
        // 或双方都没有会话身份（纯窗格观测）。
        let provable = incoming.sessionId != nil || existing.sessionId == nil
        if !hookBound {
            merged.sessionId = incoming.sessionId ?? existing.sessionId
            merged.transcriptPath = incoming.transcriptPath ?? existing.transcriptPath
            merged.itermUUID = incoming.itermUUID ?? existing.itermUUID
            merged.itermSessionKey = incoming.itermSessionKey ?? existing.itermSessionKey
            merged.tty = incoming.tty ?? existing.tty
            merged.claudePID = incoming.claudePID ?? existing.claudePID
            merged.claudeStart = incoming.claudeStart ?? existing.claudeStart
            merged.cwd = incoming.cwd ?? existing.cwd
            if !merged.hasExplicitTerminalKind {
                merged.terminalKind = incoming.terminalKind
            }
            merged.source = .backfill
        } else {
            // 同一个会话可能在新的标签页/窗口恢复：以回填拿到的当前 iTerm 身份为准。
            // 保留旧 uuid/tty 会让存活检测误判窗口已关闭，导致活跃数偏少。
            merged.itermUUID = incoming.itermUUID ?? existing.itermUUID
            merged.itermSessionKey = incoming.itermSessionKey ?? existing.itermSessionKey
            merged.tty = incoming.tty ?? existing.tty
            merged.cwd = existing.cwd ?? incoming.cwd
            merged.claudePID = incoming.claudePID ?? existing.claudePID
            merged.claudeStart = incoming.claudeStart ?? existing.claudeStart
            // 旧记录缺少显式终端类型时由回填观测补齐；显式 unknown 不被覆盖。
            if !merged.hasExplicitTerminalKind, incoming.terminalKind.supported {
                merged.terminalKind = incoming.terminalKind
            }
        }
        merged.autoTitle = incoming.autoTitle ?? existing.autoTitle
        merged.lastPrompt = incoming.lastPrompt ?? existing.lastPrompt
        merged.model = incoming.model ?? existing.model
        merged.backfillConfidence = max(existing.backfillConfidence ?? 0, incoming.backfillConfidence ?? 0)
        merged.createdAt = min(existing.createdAt, incoming.createdAt)
        merged.lastActivityAt = max(existing.lastActivityAt, incoming.lastActivityAt)
        merged.lastEventAtMs = max(existing.lastEventAtMs, incoming.lastEventAtMs)

        // 用户手动设置的分组与标题优先。
        if existing.groupKey?.hasPrefix("user:") != true {
            merged.groupKey = incoming.groupKey ?? existing.groupKey
            merged.groupTitle = incoming.groupTitle ?? existing.groupTitle
        }

        if provable && incoming.status == .active && existing.status == .done {
            // 回填确认同一会话仍在打开窗口里运行：无论之前是自动完成还是手动完成，
            // 都回到活跃（手动完成入口已移除，完成只由窗口关闭触发）。
            merged.status = .active
            merged.closedAt = nil
            merged.closeReason = nil
            merged.sessionEndedAt = nil
            merged.missingTicks = 0
            merged.manuallyDone = false
        } else if provable && !existing.manuallyDone && !hookBound {
            merged.status = incoming.status
            merged.closedAt = incoming.closedAt
            merged.closeReason = incoming.closeReason
            merged.missingTicks = incoming.missingTicks
        }
        return merged
    }

    /// 历史记录只合并元数据，状态与用户字段全部保留。
    private func mergeHistorical(existing: SessionRecord, incoming: SessionRecord) -> SessionRecord {
        var merged = existing
        merged.autoTitle = incoming.autoTitle ?? existing.autoTitle
        merged.lastPrompt = incoming.lastPrompt ?? existing.lastPrompt
        merged.model = incoming.model ?? existing.model
        merged.transcriptPath = incoming.transcriptPath ?? existing.transcriptPath
        merged.cwd = incoming.cwd ?? existing.cwd
        merged.createdAt = min(existing.createdAt, incoming.createdAt)
        merged.lastActivityAt = max(existing.lastActivityAt, incoming.lastActivityAt)
        merged.closedAt = [existing.closedAt, incoming.closedAt].compactMap { $0 }.max()
        return merged
    }

    private func matchIndexLocked(_ incoming: SessionRecord) -> Int? {
        if let sessionId = incoming.sessionId {
            // 有真实 sessionId 时只按会话身份匹配。同一个标签页可能先后承载
            // 多个 claude 会话，按 tty/itermUUID 回退会把新会话误并进旧记录。
            return indexLocked(id: sessionId) ?? indexLocked(id: incoming.id)
        }
        if let index = indexLocked(id: incoming.id) {
            return index
        }
        if let uuid = ShellQuoting.normalizedUUID(incoming.itermUUID) {
            if let index = storage.firstIndex(where: {
                ShellQuoting.normalizedUUID($0.itermUUID) == uuid && bindableByPane($0, incoming)
            }) {
                return index
            }
        }
        if let tty = ShellQuoting.normalizedTTY(incoming.tty) {
            if let index = storage.firstIndex(where: {
                ShellQuoting.normalizedTTY($0.tty) == tty && bindableByPane($0, incoming)
            }) {
                return index
            }
        }
        return nil
    }

    private func indexLocked(id: String) -> Int? {
        storage.firstIndex { $0.id == id || $0.sessionId == id }
    }

    /// 判断一条已完成记录是否只是空壳：用户没有置顶、改标题或手动分组，
    /// 也没有自动标题/提示词，且 transcript 缺失或文件已不存在。
    private func isContentlessShell(_ record: SessionRecord) -> Bool {
        guard record.status == .done, !record.pinned, record.titleOverride == nil else {
            return false
        }
        if record.groupKey?.hasPrefix("user:") == true {
            return false
        }

        let hasAutoTitle = !(record.autoTitle ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasLastPrompt = !(record.lastPrompt ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard !hasAutoTitle, !hasLastPrompt else { return false }

        if let transcriptPath = record.transcriptPath {
            let transcriptExists = FileManager.default.fileExists(atPath: transcriptPath)
            if transcriptExists { return false }
        }
        return true
    }

    /// 从内存状态中移除所有空壳记录并返回被移除的记录。
    ///
    /// 调用方持有锁并负责落盘；没有移除时返回空数组。
    @discardableResult
    private func purgeContentlessShellsLocked() -> [SessionRecord] {
        var kept: [SessionRecord] = []
        var removed: [SessionRecord] = []
        kept.reserveCapacity(storage.count)
        for record in storage {
            if isContentlessShell(record) {
                removed.append(record)
            } else {
                kept.append(record)
            }
        }
        guard !removed.isEmpty else { return [] }

        storage = kept
        let removedIDs = removed.map(\.id).joined(separator: ", ")
        logger?.log(.info, "store", "清理空壳会话 \(removed.count) 条：\(removedIDs)")
        return removed
    }

    private func persistLocked() throws {
        let persisted = try persistence.save(storage)
        if persisted.count != storage.count {
            storage = persisted
        }
    }

    private func notifyChange() {
        onChange?()
    }

    private func pendingSpoolFiles() -> [URL] {
        paths.ensureDirectories()
        let manager = FileManager.default
        guard let contents = try? manager.contentsOfDirectory(
            at: paths.spool,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return contents
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { lhs, rhs in
                // 文件名以 epoch ms 前缀开始，字典序即时间序。
                if lhs.lastPathComponent != rhs.lastPathComponent {
                    return lhs.lastPathComponent < rhs.lastPathComponent
                }
                return lhs.path < rhs.path
            }
    }

    private static func sorted(_ records: [SessionRecord]) -> [SessionRecord] {
        records.sorted { lhs, rhs in
            if lhs.status != rhs.status {
                return lhs.status == .active
            }
            let left = lhs.status == .active ? lhs.openedAt : (lhs.closedAt ?? lhs.lastActivityAt)
            let right = rhs.status == .active ? rhs.openedAt : (rhs.closedAt ?? rhs.lastActivityAt)
            if left == right {
                return lhs.id < rhs.id
            }
            return left > right
        }
    }
}
