import Foundation
import Testing
@testable import ClaudeCowCore

@Suite("AppPaths")
struct AppPathsTests {
    @Test("显式 baseDirectory")
    func explicitBaseDirectory() {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClaudeCowPaths-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(baseDirectory: root)
        #expect(paths.base.standardizedFileURL == root.standardizedFileURL)
        #expect(paths.spool.lastPathComponent == "spool")
        #expect(paths.logs.lastPathComponent == "logs")
        #expect(paths.stateFile.lastPathComponent == "sessions.json")
        #expect(paths.preferencesFile.lastPathComponent == "preferences.json")
        #expect(paths.lockFile.lastPathComponent == "claudecow.lock")
    }

    @Test("环境变量覆盖")
    func environmentOverride() {
        let override = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClaudeCowEnv-\(UUID().uuidString)")
        setenv("CLAUDECOW_APP_SUPPORT_DIR", override.path, 1)
        defer { unsetenv("CLAUDECOW_APP_SUPPORT_DIR") }

        let paths = AppPaths()
        let expected = URL(fileURLWithPath: override.path).standardizedFileURL
        let actual = URL(fileURLWithPath: paths.base.path).standardizedFileURL
        #expect(actual == expected)
    }

    @Test("创建目录")
    func ensureDirectories() {
        let temp = TempPaths()
        let paths = temp.paths
        #expect(paths.ensureDirectories())
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: paths.spool.path, isDirectory: &isDirectory))
        #expect(isDirectory.boolValue)
    }
}
