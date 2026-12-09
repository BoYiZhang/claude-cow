import Foundation
@testable import ClaudeCowCore

/// 临时目录，析构时清理。
final class TempDirectory {
    let url: URL

    init(prefix: String = "ClaudeCowTests") {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}

final class TempPaths {
    let directory = TempDirectory()
    var paths: AppPaths { AppPaths(baseDirectory: directory.url) }

    /// 以 `<temp>/projects` 作为 transcript 根目录。
    func projectsRoot() -> URL {
        let root = directory.url.appendingPathComponent("projects", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}

enum TestSupport {
    @discardableResult
    static func writeEvent(
        paths: AppPaths,
        event: String,
        eventAtMs: Int64,
        sessionId: String,
        source: String? = nil,
        reason: String? = nil,
        tty: String? = nil,
        cwd: String? = nil,
        model: String? = nil,
        transcriptPath: String? = nil,
        itermSessionId: String? = nil,
        termProgram: String? = nil,
        claudePID: Int? = nil
    ) throws -> URL {
        var dict: [String: Any] = [
            "schema": 1,
            "event": event,
            "eventAtMs": eventAtMs,
            "sessionId": sessionId,
        ]
        if let source { dict["source"] = source }
        if let reason { dict["reason"] = reason }
        if let tty { dict["tty"] = tty }
        if let cwd { dict["cwd"] = cwd }
        if let model { dict["model"] = model }
        if let transcriptPath { dict["transcriptPath"] = transcriptPath }
        if let itermSessionId { dict["itermSessionId"] = itermSessionId }
        if let termProgram { dict["termProgram"] = termProgram }
        if let claudePID { dict["claudePID"] = claudePID }

        try FileManager.default.createDirectory(at: paths.spool, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys])
        let name = String(
            format: "%013lld-%@-%@-%@.json",
            eventAtMs,
            event,
            sessionId,
            UUID().uuidString
        )
        let url = paths.spool.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    static func spoolFiles(_ paths: AppPaths) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: paths.spool, includingPropertiesForKeys: nil)) ?? []
    }

    static func date(ms: Int64) -> Date {
        Date(timeIntervalSince1970: Double(ms) / 1000)
    }

    static func makeStore(_ paths: AppPaths) -> SessionStore {
        let store = SessionStore(paths: paths)
        store.load()
        return store
    }
}
