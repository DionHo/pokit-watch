import Foundation

/// How a recorded session travels from the watch to the iPhone (WatchConnectivity).
///
/// Each change to a session sends the whole session again; the iPhone replaces what it had
/// under that ID. Small sessions go as a user-info dictionary, large ones as a file with the
/// same keys in its metadata.
public enum SessionTransfer {
    public static let kindKey = "kind"
    public static let sessionKind = "session"
    public static let sessionIDKey = "sessionID"
    public static let dataKey = "session"
    public static let versionKey = "version"
    public static let version = 1

    /// Larger sessions are sent as a file. WatchConnectivity documents no limit for user
    /// info; its messages stop at 64 KB, so staying below that is the safe side.
    public static let maximumUserInfoSize = 60_000

    public static func encode(_ session: RecordedSession) throws -> Data {
        try JSONEncoder().encode(session)
    }

    public static func decode(_ data: Data) -> RecordedSession? {
        try? JSONDecoder().decode(RecordedSession.self, from: data)
    }

    /// The dictionary for `transferUserInfo`, with the encoded session in it.
    public static func userInfo(for session: RecordedSession, data: Data) -> [String: Any] {
        var info = metadata(for: session)
        info[dataKey] = data
        return info
    }

    /// The metadata for `transferFile`; the file holds the encoded session.
    public static func metadata(for session: RecordedSession) -> [String: Any] {
        [
            kindKey: sessionKind,
            versionKey: version,
            sessionIDKey: session.id.uuidString,
        ]
    }

    /// The session in a received user-info dictionary, if it is one.
    public static func session(fromUserInfo info: [String: Any]) -> RecordedSession? {
        guard isSession(info), let data = info[dataKey] as? Data else { return nil }
        return decode(data)
    }

    /// Which session a user-info dictionary or file metadata is about.
    public static func sessionID(in info: [String: Any]) -> UUID? {
        guard isSession(info), let text = info[sessionIDKey] as? String else { return nil }
        return UUID(uuidString: text)
    }

    public static func isSession(_ info: [String: Any]) -> Bool {
        info[kindKey] as? String == sessionKind
    }
}

/// The sessions the iPhone has received, as it stores them.
public struct ReceivedLog: Codable, Equatable, Sendable {
    public var version = 1
    /// Oldest first.
    public private(set) var sessions: [RecordedSession] = []

    public init() {}

    /// Adds a session or replaces the copy received earlier.
    public mutating func upsert(_ session: RecordedSession) {
        if let index = sessions.firstIndex(where: { $0.id == session.id }) {
            sessions[index] = session
        } else {
            sessions.append(session)
        }
        sessions.sort { ($0.start ?? .distantPast) < ($1.start ?? .distantPast) }
    }

    public func session(id: UUID) -> RecordedSession? {
        sessions.first { $0.id == id }
    }
}
