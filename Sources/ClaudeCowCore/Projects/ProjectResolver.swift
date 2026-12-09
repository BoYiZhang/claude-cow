import Foundation

/// 项目分组解析：优先 git 根目录，失败回退 cwd。
public struct ProjectResolver: Sendable {
    public struct Group: Equatable, Sendable {
        /// `git:/path` 或 `dir:/path`。
        public var key: String
        public var title: String

        public init(key: String, title: String) {
            self.key = key
            self.title = title
        }
    }

    public init() {}

    /// 解析 cwd 所属项目分组；cwd 为空时返回 nil。
    public static func resolveGroup(cwd: String?) -> Group? {
        guard let cwd = cwd?.trimmingCharacters(in: .whitespacesAndNewlines), !cwd.isEmpty else {
            return nil
        }
        if let root = gitRoot(for: cwd) {
            return Group(key: "git:" + root, title: title(for: root, fallback: cwd))
        }
        return Group(key: "dir:" + cwd, title: title(for: cwd, fallback: cwd))
    }

    /// `git -C <cwd> rev-parse --show-toplevel`；失败返回 nil。
    public static func gitRoot(for cwd: String) -> String? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: cwd, isDirectory: &isDirectory), isDirectory.boolValue else {
            return nil
        }
        let result = ProcessRunner.run(
            "/usr/bin/git",
            arguments: ["-C", cwd, "rev-parse", "--show-toplevel"],
            timeout: 2
        )
        guard result.succeeded else { return nil }
        let root = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !root.isEmpty else { return nil }
        return root
    }

    private static func title(for path: String, fallback: String) -> String {
        let name = URL(fileURLWithPath: path).lastPathComponent
        if !name.isEmpty { return name }
        let fallbackName = URL(fileURLWithPath: fallback).lastPathComponent
        return fallbackName.isEmpty ? path : fallbackName
    }
}
