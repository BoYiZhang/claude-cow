import Foundation
import Testing
@testable import ClaudeCowCore

@Suite("持久化")
struct PersistenceTests {
    @Test("损坏的 sessions.json 从 .bak 恢复")
    func corruptStateRecoversFromBackup() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = SessionStore(paths: paths)
        store.load()
        store.upsertBackfill([
            SessionRecord(id: "tty:/dev/ttys001", tty: "/dev/ttys001", source: .backfill)
        ])
        // 第二次保存会先把有效主文件复制为 .bak。
        store.togglePin(id: "tty:/dev/ttys001")

        #expect(FileManager.default.fileExists(atPath: paths.backupStateFile.path))
        try Data("{ this is not json".utf8).write(to: paths.stateFile)

        let recovered = SessionStore(paths: paths)
        recovered.load()
        #expect(recovered.records.count == 1)
        #expect(recovered.records.first?.id == "tty:/dev/ttys001")

        let corruptFiles = try FileManager.default
            .contentsOfDirectory(at: paths.base, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("sessions.corrupt.") }
        #expect(corruptFiles.count == 1)
        #expect(FileManager.default.fileExists(atPath: paths.stateFile.path))
    }

    @Test("旧 sessions.json 缺少 model 键仍可解码")
    func legacyStateWithoutModelDecodes() throws {
        let temp = TempPaths()
        let paths = temp.paths
        paths.ensureDirectories(createSpool: false)
        let json = """
        {
          "version": 1,
          "records": [
            {
              "id": "legacy-session",
              "createdAt": 1700000000000,
              "openedAt": 1700000000000,
              "lastActivityAt": 1700000000000,
              "status": "active",
              "pinned": false,
              "manuallyDone": false,
              "source": "hook",
              "lastEventAtMs": 1700000000000,
              "missingTicks": 0,
              "resumeCount": 0
            }
          ]
        }
        """
        try Data(json.utf8).write(to: paths.stateFile)

        let loaded = Persistence(paths: paths).load()
        #expect(loaded.count == 1)
        #expect(loaded.first?.id == "legacy-session")
        #expect(loaded.first?.model == nil)
    }

    @Test("旧 sessions.json 缺少 terminalKind 时按 unknown 处理")
    func legacyStateWithoutTerminalKindDecodes() throws {
        let temp = TempPaths()
        let paths = temp.paths
        paths.ensureDirectories(createSpool: false)
        let json = """
        {
          "version": 1,
          "records": [
            {
              "id": "legacy-session",
              "createdAt": 1700000000000,
              "openedAt": 1700000000000,
              "lastActivityAt": 1700000000000,
              "status": "active",
              "pinned": false,
              "manuallyDone": false,
              "source": "hook",
              "lastEventAtMs": 1700000000000,
              "missingTicks": 0,
              "resumeCount": 0
            }
          ]
        }
        """
        try Data(json.utf8).write(to: paths.stateFile)

        let loaded = Persistence(paths: paths).load()
        let record = try #require(loaded.first)
        #expect(record.id == "legacy-session")
        #expect(record.terminalKind == .unknown)
        #expect(!record.hasExplicitTerminalKind)
    }

    @Test("旧数据按 iTerm 身份推断终端类型")
    func legacyITermRecordInfersKind() throws {
        let temp = TempPaths()
        let paths = temp.paths
        paths.ensureDirectories(createSpool: false)
        let uuid = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
        let json = """
        {
          "version": 1,
          "records": [
            {
              "id": "legacy-iterm",
              "sessionId": "legacy-iterm",
              "itermUUID": "\(uuid)",
              "createdAt": 1700000000000,
              "openedAt": 1700000000000,
              "lastActivityAt": 1700000000000,
              "status": "active",
              "pinned": false,
              "manuallyDone": false,
              "source": "hook",
              "lastEventAtMs": 1700000000000,
              "missingTicks": 0,
              "resumeCount": 0
            }
          ]
        }
        """
        try Data(json.utf8).write(to: paths.stateFile)

        let loaded = Persistence(paths: paths).load()
        let record = try #require(loaded.first)
        #expect(record.terminalKind == .iterm2)
        #expect(record.hasExplicitTerminalKind)
    }

    @Test("done 超过 2000 条归档到 jsonl")
    func doneRecordsOverLimitAreArchived() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let persistence = Persistence(paths: paths)
        var records: [SessionRecord] = []
        for index in 0..<2005 {
            let date = Date(timeIntervalSince1970: 1_700_000_000 + Double(index))
            records.append(
                SessionRecord(
                    id: "done-\(index)",
                    createdAt: date,
                    openedAt: date,
                    closedAt: date,
                    status: .done,
                    closeReason: .sessionEnd
                )
            )
        }
        try persistence.save(records)

        let data = try Data(contentsOf: paths.stateFile)
        let state = try AtomicFile.makeDecoder().decode(PersistedState.self, from: data)
        #expect(state.records.count == Persistence.maxDoneRecords)

        let archive = try String(contentsOf: paths.archiveFile, encoding: .utf8)
        let lines = archive.split(whereSeparator: \.isNewline).filter { !$0.isEmpty }
        #expect(lines.count == 5)

        // 重新加载仍然只保留 2000 条。
        #expect(Persistence(paths: paths).load().count == Persistence.maxDoneRecords)
    }

    @Test("置顶的已完成记录不参与归档")
    func pinnedDoneRecordIsNeverArchived() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let persistence = Persistence(paths: paths)
        var records: [SessionRecord] = []
        let pinnedDate = Date(timeIntervalSince1970: 1_600_000_000)
        records.append(
            SessionRecord(
                id: "pinned-oldest",
                createdAt: pinnedDate,
                openedAt: pinnedDate,
                closedAt: pinnedDate,
                status: .done,
                closeReason: .sessionEnd,
                pinned: true
            )
        )
        for index in 0..<2005 {
            let date = Date(timeIntervalSince1970: 1_700_000_000 + Double(index))
            records.append(
                SessionRecord(
                    id: "done-\(index)",
                    createdAt: date,
                    openedAt: date,
                    closedAt: date,
                    status: .done,
                    closeReason: .sessionEnd
                )
            )
        }
        try persistence.save(records)

        let data = try Data(contentsOf: paths.stateFile)
        let state = try AtomicFile.makeDecoder().decode(PersistedState.self, from: data)
        #expect(state.records.contains { $0.id == "pinned-oldest" })
        #expect(state.records.contains { $0.id == "done-2004" })
        #expect(state.records.count == Persistence.maxDoneRecords + 1)
    }

    @Test("偏好设置往返持久化")
    func preferencesRoundTrip() throws {
        let temp = TempPaths()
        let paths = temp.paths
        let store = PreferencesStore(paths: paths)
        store.load()
        store.update { preferences in
            preferences.fontSize = 17
            preferences.panelDefaultPinned = true
            preferences.logRetentionDays = 3
        }

        let reloaded = PreferencesStore(paths: paths)
        reloaded.load()
        #expect(reloaded.preferences.fontSize == 17)
        #expect(reloaded.preferences.panelDefaultPinned)
        #expect(reloaded.preferences.logRetentionDays == 3)
    }

    @Test("偏好默认模型：未配置回退内置默认")
    func preferencesDefaultModelFallback() {
        var preferences = Preferences()
        #expect(preferences.defaultModel == nil)
        #expect(preferences.effectiveDefaultModel == "deepseek-v4-flash[1m]")

        preferences.defaultModel = "glm-5.3[1m]"
        #expect(preferences.effectiveDefaultModel == "glm-5.3[1m]")

        preferences.defaultModel = "   "
        #expect(preferences.effectiveDefaultModel == "deepseek-v4-flash[1m]")
    }

    @Test("旧 preferences.json 缺少 defaultModel 可解码")
    func oldPreferencesWithoutDefaultModelDecodes() throws {
        let temp = TempPaths()
        let paths = temp.paths
        paths.ensureDirectories(createSpool: false)
        let json = #"""
        {
          "themePreset": "mint",
          "backgroundColorHex": "#E6F4EC",
          "textColorHex": "#254237",
          "accentColorHex": "#4E9E7E",
          "opacity": 0.95,
          "fontSize": 13,
          "panelDefaultPinned": false,
          "closeOnOutsideClick": true,
          "launchAtLogin": false,
          "logLevel": "info",
          "logRetentionDays": 7,
          "logMaxTotalSizeMB": 1024
        }
        """#
        try Data(json.utf8).write(to: paths.preferencesFile)

        let store = PreferencesStore(paths: paths)
        store.load()
        #expect(store.preferences.defaultModel == nil)
        #expect(store.preferences.effectiveDefaultModel == Preferences.fallbackModel)
    }

    @Test("损坏的 preferences.json 回退默认值")
    func preferencesCorruptFallsBackToDefaults() throws {
        let temp = TempPaths()
        let paths = temp.paths
        paths.ensureDirectories(createSpool: false)
        try Data("garbage".utf8).write(to: paths.preferencesFile)
        let store = PreferencesStore(paths: paths)
        store.load()
        #expect(store.preferences == Preferences())
    }

    @Test("单实例锁拒绝第二个持有者")
    func singleInstanceLockRejectsSecondHolder() {
        let temp = TempPaths()
        let paths = temp.paths
        let first = SingleInstanceLock(paths: paths)
        let second = SingleInstanceLock(paths: paths)
        #expect(first.acquire())
        #expect(!second.acquire())
        first.release()
        #expect(second.acquire())
        second.release()
    }
}
