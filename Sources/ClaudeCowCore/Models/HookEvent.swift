import Foundation

/// spool 中的 Hook 事件类型。
public enum HookEventKind: String, Codable, Sendable {
    case sessionStart = "session_start"
    case sessionEnd = "session_end"
}

public enum HookEventParseError: Error, Equatable {
    case invalidJSON
    case missingEvent
    case unknownEvent(String)
    case missingSessionId
}

/// Hook 脚本写入 spool 目录的事件。
public struct HookEvent: Equatable, Sendable {
    public var schema: Int
    public var event: HookEventKind
    public var eventAtMs: Int64
    public var sessionId: String
    public var transcriptPath: String?
    public var cwd: String?
    public var model: String?
    public var source: String?
    public var reason: String?
    public var termProgram: String?
    public var itermSessionId: String?
    public var itermUUID: String?
    public var tty: String?
    public var claudePID: Int32?
    public var ppid: Int32?

    public init(
        schema: Int = 1,
        event: HookEventKind,
        eventAtMs: Int64,
        sessionId: String,
        transcriptPath: String? = nil,
        cwd: String? = nil,
        model: String? = nil,
        source: String? = nil,
        reason: String? = nil,
        termProgram: String? = nil,
        itermSessionId: String? = nil,
        itermUUID: String? = nil,
        tty: String? = nil,
        claudePID: Int32? = nil,
        ppid: Int32? = nil
    ) {
        self.schema = schema
        self.event = event
        self.eventAtMs = eventAtMs
        self.sessionId = sessionId
        self.transcriptPath = transcriptPath
        self.cwd = cwd
        self.model = model
        self.source = source
        self.reason = reason
        self.termProgram = termProgram
        self.itermSessionId = itermSessionId
        self.itermUUID = itermUUID ?? Self.uuid(from: itermSessionId)
        self.tty = ShellQuoting.normalizedTTY(tty)
        self.claudePID = claudePID
        self.ppid = ppid
    }

    public init(data: Data) throws {
        guard let object = try? JSONSerialization.jsonObject(with: data) else {
            throw HookEventParseError.invalidJSON
        }
        guard let dict = object as? [String: Any] else {
            throw HookEventParseError.invalidJSON
        }

        let rawEvent = (dict["event"] as? String)
            ?? (dict["hook_event_name"] as? String)
        guard let rawEvent else {
            throw HookEventParseError.missingEvent
        }
        let normalized = rawEvent
            .replacingOccurrences(of: "SessionStart", with: "session_start")
            .replacingOccurrences(of: "SessionEnd", with: "session_end")
            .lowercased()
        guard let kind = HookEventKind(rawValue: normalized) else {
            throw HookEventParseError.unknownEvent(rawEvent)
        }

        guard let sessionId = Self.string(dict["sessionId"])
            ?? Self.string(dict["session_id"]),
              !sessionId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw HookEventParseError.missingSessionId
        }

        let eventAtMs = Self.int64(dict["eventAtMs"])
            ?? Self.int64(dict["event_at_ms"])
            ?? 0

        let itermSessionId = Self.string(dict["itermSessionId"])
            ?? Self.string(dict["iterm_session_id"])
        let itermUUID = Self.string(dict["itermUUID"])
            ?? Self.string(dict["iterm_uuid"])

        self.init(
            schema: Int(Self.int64(dict["schema"]) ?? 1),
            event: kind,
            eventAtMs: eventAtMs,
            sessionId: sessionId,
            transcriptPath: Self.string(dict["transcriptPath"]) ?? Self.string(dict["transcript_path"]),
            cwd: Self.string(dict["cwd"]),
            model: Self.string(dict["model"]),
            source: Self.string(dict["source"]),
            reason: Self.string(dict["reason"]),
            termProgram: Self.string(dict["termProgram"]) ?? Self.string(dict["term_program"]),
            itermSessionId: itermSessionId,
            itermUUID: itermUUID,
            tty: Self.string(dict["tty"]),
            claudePID: Self.int32(dict["claudePID"]) ?? Self.int32(dict["claude_pid"]),
            ppid: Self.int32(dict["ppid"])
        )
    }

    /// 事件发生时间。
    public var eventDate: Date {
        Date(timeIntervalSince1970: Double(eventAtMs) / 1000.0)
    }

    public static func uuid(from itermSessionKey: String?) -> String? {
        guard let value = itermSessionKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else {
            return nil
        }
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        return parts.count >= 2 ? String(parts.last!) : value
    }

    private static func string(_ value: Any?) -> String? {
        if let value = value as? String {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : value
        }
        return nil
    }

    private static func int64(_ value: Any?) -> Int64? {
        switch value {
        case let value as Int64: return value
        case let value as Int: return Int64(value)
        case let value as Double: return Int64(value)
        case let value as NSNumber: return value.int64Value
        case let value as String: return Int64(value)
        default: return nil
        }
    }

    private static func int32(_ value: Any?) -> Int32? {
        guard let value = int64(value) else { return nil }
        return Int32(exactly: value)
    }
}
