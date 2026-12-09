import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// 监听 spool 目录（DispatchSource），启动时全量 drain，出错自动重试。
public final class SpoolWatcher: @unchecked Sendable {
    private let paths: AppPaths
    private let store: SessionStore
    private let logger: AppLogger?
    private let queue = DispatchQueue(label: "com.claudecow.spool")
    private var source: DispatchSourceFileSystemObject?
    private var descriptor: Int32 = -1
    private var retryWorkItem: DispatchWorkItem?
    private var running = false

    public init(paths: AppPaths, store: SessionStore, logger: AppLogger? = nil) {
        self.paths = paths
        self.store = store
        self.logger = logger
    }

    public func start() {
        queue.async {
            guard !self.running else { return }
            self.running = true
            self.paths.ensureDirectories()
            // 启动时全量扫描一次，避免漏掉 App 未运行时的事件。
            self.drainNow()
            self.openSource()
        }
    }

    public func stop() {
        queue.async {
            self.running = false
            self.retryWorkItem?.cancel()
            self.retryWorkItem = nil
            self.closeSource()
        }
    }

    /// 立即消费 spool 目录。
    public func drainNow() {
        let processed = store.processPendingEvents()
        if processed > 0 {
            logger?.log(.debug, "store", "spool drain 处理 \(processed) 个事件")
        }
    }

    private func openSource() {
        guard running else { return }
        paths.ensureDirectories()
        let fd = open(paths.spool.path, O_EVTONLY)
        guard fd >= 0 else {
            logger?.log(.warn, "store", "无法监听 spool 目录，1 秒后重试")
            scheduleRetry()
            return
        }
        descriptor = fd
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .rename, .delete],
            queue: queue
        )
        source.setEventHandler { [weak self] in
            self?.drainNow()
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
        self.source = source
        logger?.log(.info, "store", "开始监听 spool 目录")
    }

    private func closeSource() {
        source?.cancel()
        source = nil
        descriptor = -1
    }

    private func scheduleRetry() {
        retryWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.running else { return }
            self.openSource()
        }
        retryWorkItem = item
        queue.asyncAfter(deadline: .now() + 1, execute: item)
    }
}
