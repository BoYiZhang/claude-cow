import Foundation

/// `preferences.json` 持久化。
public final class PreferencesStore: @unchecked Sendable {
    public typealias ChangeHandler = (Preferences) -> Void

    private let paths: AppPaths
    private let logger: AppLogger?
    private let lock = NSRecursiveLock()
    private let encoder = AtomicFile.makeEncoder()
    private let decoder = AtomicFile.makeDecoder()
    private var storage: Preferences

    public private(set) var preferences: Preferences {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
        set {
            lock.lock()
            storage = newValue
            lock.unlock()
        }
    }

    /// 偏好变更回调（同步，UI 自行切主线程）。
    public var onChange: ChangeHandler?

    public init(paths: AppPaths, logger: AppLogger? = nil) {
        self.paths = paths
        self.logger = logger
        self.storage = Preferences()
    }

    /// 从磁盘加载；文件损坏时回退默认值。
    public func load() {
        paths.ensureDirectories(createSpool: false)
        lock.lock()
        if let data = try? Data(contentsOf: paths.preferencesFile),
           let decoded = try? decoder.decode(Preferences.self, from: data) {
            storage = decoded
        } else if FileManager.default.fileExists(atPath: paths.preferencesFile.path) {
            logger?.log(.warn, "settings", "preferences.json 无法解析，使用默认设置")
        }
        let value = storage
        lock.unlock()
        onChange?(value)
    }

    /// 修改偏好并立即落盘。
    public func update(_ mutate: (inout Preferences) -> Void) {
        lock.lock()
        mutate(&storage)
        let value = storage
        do {
            try persistLocked()
        } catch {
            logger?.log(.error, "settings", "偏好落盘失败: \(error)")
        }
        lock.unlock()
        onChange?(value)
    }

    /// 整体替换偏好并立即落盘。
    public func update(_ newValue: Preferences) {
        lock.lock()
        storage = newValue
        let value = storage
        do {
            try persistLocked()
        } catch {
            logger?.log(.error, "settings", "偏好落盘失败: \(error)")
        }
        lock.unlock()
        onChange?(value)
    }

    public func save() {
        lock.lock()
        do {
            try persistLocked()
        } catch {
            logger?.log(.error, "settings", "偏好落盘失败: \(error)")
        }
        lock.unlock()
    }

    private func persistLocked() throws {
        paths.ensureDirectories(createSpool: false)
        let data = try encoder.encode(storage)
        try AtomicFile.write(data, to: paths.preferencesFile)
    }
}
