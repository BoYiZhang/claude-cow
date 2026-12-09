import Foundation

/// 存活检测轮询器：按 `intervalProvider` 自适应调度，结果写入 `SessionStore`。
public final class LivenessMonitor: @unchecked Sendable {
    /// 轮询间隔（秒），由 UI 根据面板状态提供（3 / 10 / 15）。
    public var intervalProvider: () -> TimeInterval
    /// 指定终端的快照提供者（测试可注入）；只对运行中的终端调用。
    public var snapshotProvider: (TerminalKind) -> TerminalSnapshot?
    /// 当前运行中的终端集合提供者。
    public var runningKindsProvider: () -> Set<TerminalKind>
    /// claude 进程快照提供者；返回 nil 表示快照失败（不按缺失判 done）。
    public var processSnapshotProvider: () -> [ProcessInfoRecord]?

    private let paths: AppPaths
    private let store: SessionStore
    private let logger: AppLogger?
    private let queue = DispatchQueue(label: "com.claudecow.liveness")
    private var running = false
    private var generation = 0

    public init(
        paths: AppPaths,
        store: SessionStore,
        logger: AppLogger? = nil,
        intervalProvider: (() -> TimeInterval)? = nil,
        snapshotProvider: ((TerminalKind) -> TerminalSnapshot?)? = nil,
        runningKindsProvider: (() -> Set<TerminalKind>)? = nil,
        processSnapshotProvider: (() -> [ProcessInfoRecord]?)? = nil
    ) {
        self.paths = paths
        self.store = store
        self.logger = logger
        let coordinator = TerminalCoordinator(logger: logger)
        self.intervalProvider = intervalProvider ?? { 10 }
        self.snapshotProvider = snapshotProvider ?? { coordinator.snapshot(for: $0) }
        self.runningKindsProvider = runningKindsProvider ?? { coordinator.runningKinds() }
        self.processSnapshotProvider = processSnapshotProvider ?? { ProcessSnapshot.claudeProcesses() }
    }

    public func start() {
        queue.async {
            guard !self.running else { return }
            self.running = true
            self.generation += 1
            self.pollNow()
            self.scheduleNext(generation: self.generation)
        }
    }

    public func stop() {
        queue.async {
            self.running = false
            self.generation += 1
        }
    }

    /// 立即执行一次检测。
    public func pollNow() {
        let processes = processSnapshotProvider()
        let runningKinds = runningKindsProvider()
        let activeRecords = store.records.filter { $0.status == .active }

        // 只对「运行中且存在活跃会话」的终端取快照，每轮每个终端最多一次。
        var neededKinds: Set<TerminalKind> = []
        for record in activeRecords {
            let kind = record.terminalKind
            if kind.supported, runningKinds.contains(kind) {
                neededKinds.insert(kind)
            }
        }
        var snapshots: [TerminalKind: TerminalSnapshot] = [:]
        for kind in neededKinds {
            if let snapshot = snapshotProvider(kind) {
                snapshots[kind] = snapshot
            }
        }

        var results: [LivenessResult] = []
        for record in activeRecords {
            let kind = record.terminalKind
            // 未知终端或终端未运行时不取快照，只按进程存活判断。
            let snapshot = (kind.supported && runningKinds.contains(kind)) ? snapshots[kind] : nil
            results.append(
                LivenessResult(
                    recordId: record.id,
                    snapshotAvailable: snapshot != nil,
                    sessionFound: snapshot?.contains(uuid: record.itermUUID, tty: record.tty),
                    processRunning: processRunning(record: record, processes: processes)
                )
            )
        }
        store.applyLiveness(results)
    }

    private func scheduleNext(generation: Int) {
        let interval = max(intervalProvider(), 1)
        queue.asyncAfter(deadline: .now() + interval) { [weak self] in
            guard let self else { return }
            guard self.running, self.generation == generation else { return }
            self.pollNow()
            self.scheduleNext(generation: generation)
        }
    }

    private func processRunning(record: SessionRecord, processes: [ProcessInfoRecord]?) -> Bool? {
        guard let processes else { return nil }
        if let pid = record.claudePID {
            if let match = processes.first(where: { $0.pid == pid }) {
                // pid + lstart 防复用。
                if let start = record.claudeStart, !start.isEmpty {
                    return match.startTime == start
                }
                return true
            }
            // pid 不存在时允许通过 tty 兜底（resume 后 pid 会变化）。
            if let tty = ShellQuoting.normalizedTTY(record.tty),
               processes.contains(where: { ShellQuoting.normalizedTTY($0.tty) == tty }) {
                return true
            }
            return false
        }
        if let tty = ShellQuoting.normalizedTTY(record.tty) {
            return processes.contains { ShellQuoting.normalizedTTY($0.tty) == tty }
        }
        return nil
    }
}
