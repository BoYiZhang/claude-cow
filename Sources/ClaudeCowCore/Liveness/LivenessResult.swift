import Foundation

/// 单条会话的存活检测结果。
public struct LivenessResult: Equatable, Sendable {
    public var recordId: String
    /// 记录所属终端的快照是否可用（终端未运行 / 超时为 false）。
    public var snapshotAvailable: Bool
    /// 快照中是否能找到该会话；快照不可用或无法判断时为 nil。
    public var sessionFound: Bool?
    /// claude 进程是否存活；无法判断时为 nil。
    public var processRunning: Bool?

    public init(
        recordId: String,
        snapshotAvailable: Bool,
        sessionFound: Bool? = nil,
        processRunning: Bool? = nil
    ) {
        self.recordId = recordId
        self.snapshotAvailable = snapshotAvailable
        self.sessionFound = sessionFound
        self.processRunning = processRunning
    }
}
