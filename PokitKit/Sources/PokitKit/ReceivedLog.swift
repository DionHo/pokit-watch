import Foundation

/// What the user changed about a session on the iPhone. Kept apart from the session itself:
/// the watch sends a session again after every change, and that copy replaces the old one.
public struct SessionEdits: Codable, Equatable, Sendable {
    public var title: String?
    /// The board as corrected on the iPhone; empty for "no board". `nil` keeps the dictated one.
    public var board: String?
    /// Names given on the iPhone, by value ID. They take the place of the watch's guess.
    public var valueNames: [UUID: String] = [:]
    /// Values removed on the iPhone (falsely detected ones). They stay in the session as
    /// received and are only hidden, so a resend from the watch does not bring them back.
    public var removedValues: Set<UUID> = []

    public init() {}
}

/// The sessions the iPhone has received, with what the user changed about them.
public struct ReceivedLog: Codable, Equatable, Sendable {
    public var version = 1
    /// Oldest first.
    public private(set) var sessions: [RecordedSession] = []
    public private(set) var edits: [UUID: SessionEdits] = [:]
    /// Deleted sessions. The watch keeps its own copy and may send one again; it stays deleted.
    public private(set) var deletedSessions: Set<UUID> = []

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case version, sessions, edits, deletedSessions
    }

    // Files written before editing existed have only `version` and `sessions`.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        sessions = try container.decodeIfPresent([RecordedSession].self, forKey: .sessions) ?? []
        edits = try container.decodeIfPresent([UUID: SessionEdits].self, forKey: .edits) ?? [:]
        deletedSessions = try container.decodeIfPresent(Set<UUID>.self, forKey: .deletedSessions) ?? []
    }

    // MARK: Receiving

    /// Adds a session or replaces the copy received earlier. A deleted session is ignored.
    public mutating func upsert(_ session: RecordedSession) {
        guard !deletedSessions.contains(session.id) else { return }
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

    // MARK: Reading, with the edits applied

    public func edits(for sessionID: UUID) -> SessionEdits {
        edits[sessionID] ?? SessionEdits()
    }

    public func title(of sessionID: UUID) -> String? {
        edits[sessionID]?.title
    }

    /// The label's values that were not removed, in the order they were saved.
    public func values(for labelID: UUID, in session: RecordedSession) -> [RecordedValue] {
        let removed = edits(for: session.id).removedValues
        return session.values(for: labelID).filter { !removed.contains($0.id) }
    }

    /// All values of the session that were not removed.
    public func values(in session: RecordedSession) -> [RecordedValue] {
        let removed = edits(for: session.id).removedValues
        return session.values.filter { !removed.contains($0.id) }
    }

    /// The session's board: as corrected on the iPhone, or else as dictated.
    public func board(of sessionID: UUID) -> String? {
        if let corrected = edits[sessionID]?.board {
            return corrected.isEmpty ? nil : corrected
        }
        return session(id: sessionID)?.board
    }

    /// The name with the board in front ("M5StickS3 G1"), as shown and exported.
    public func displayName(of value: RecordedValue, in sessionID: UUID) -> (text: String, confirmed: Bool)? {
        guard let name = name(of: value, in: sessionID) else { return nil }
        return (RecordedSession.name(name.text, onBoard: board(of: sessionID)), name.confirmed)
    }

    /// The name given on the iPhone (`confirmed`) or else the watch's guess, without the board.
    public func name(of value: RecordedValue, in sessionID: UUID) -> (text: String, confirmed: Bool)? {
        if let given = edits[sessionID]?.valueNames[value.id] {
            return (given, true)
        }
        return value.provisionalName.map { ($0, false) }
    }

    // MARK: Editing

    /// An empty title goes back to showing the date.
    public mutating func renameSession(_ sessionID: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        edits[sessionID, default: SessionEdits()].title = trimmed.isEmpty ? nil : trimmed
    }

    /// An empty board name means the session has no board.
    public mutating func renameBoard(_ sessionID: UUID, to board: String) {
        edits[sessionID, default: SessionEdits()].board = board.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// An empty name goes back to the watch's guess.
    public mutating func setName(_ name: String, forValue valueID: UUID, inSession sessionID: UUID) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        edits[sessionID, default: SessionEdits()].valueNames[valueID] = trimmed.isEmpty ? nil : trimmed
    }

    /// Names a label's remaining values from `text`: a series ("G1 to G5") in order, any other
    /// text as the name of every value. Values beyond the series keep their names.
    public mutating func nameValues(ofLabel labelID: UUID, inSession sessionID: UUID, from text: String) {
        guard let session = session(id: sessionID) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let series = SeriesLabel.names(in: trimmed)
        for (index, value) in values(for: labelID, in: session).enumerated() {
            if series.isEmpty {
                setName(trimmed, forValue: value.id, inSession: sessionID)
            } else if index < series.count {
                setName(series[index], forValue: value.id, inSession: sessionID)
            }
        }
    }

    public mutating func removeValue(_ valueID: UUID, inSession sessionID: UUID) {
        edits[sessionID, default: SessionEdits()].removedValues.insert(valueID)
    }

    public mutating func deleteSession(_ sessionID: UUID) {
        sessions.removeAll { $0.id == sessionID }
        edits[sessionID] = nil
        deletedSessions.insert(sessionID)
    }
}

/// The log as a CSV file for a spreadsheet.
///
/// Excel reads CSV with the separators of the computer's language: a semicolon and a decimal
/// comma where the comma is the decimal separator (German), a comma and a decimal point
/// elsewhere. The file starts with a byte-order mark so that Excel takes it as UTF-8 (Ω, °C,
/// umlauts).
public enum CSVExport {
    public static let header = ["Session", "Started", "Label", "Name", "Value", "Unit", "Shown",
                                "Mode", "Range", "Time", "Manual"]

    /// - Parameter decimalSeparator: the locale's, e.g. `Locale.current.decimalSeparator`.
    public static func make(
        _ log: ReceivedLog,
        sessionIDs: [UUID],
        decimalSeparator: String = ".",
        timeZone: TimeZone = .current
    ) -> String {
        let decimalComma = decimalSeparator == ","
        let separator = decimalComma ? ";" : ","
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"

        var rows = [header]
        for id in sessionIDs {
            guard let session = log.session(id: id) else { continue }
            let title = log.title(of: id) ?? ""
            let started = session.start.map { formatter.string(from: $0) } ?? ""
            for label in session.labels {
                for value in log.values(for: label.id, in: session) {
                    var number = String(format: "%.7g", value.value)
                    if decimalComma {
                        number = number.replacingOccurrences(of: ".", with: ",")
                    }
                    rows.append([
                        title,
                        started,
                        label.text,
                        log.displayName(of: value, in: id)?.text ?? "",
                        number,
                        value.unit,
                        value.text,
                        value.mode.title,
                        value.range ?? "",
                        formatter.string(from: value.time),
                        value.manual ? "yes" : "",
                    ])
                }
            }
        }
        let lines = rows.map { row in row.map { quoted($0, separator: separator) }.joined(separator: separator) }
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }

    /// Quotes a field that contains the separator, a quote or a line break.
    static func quoted(_ field: String, separator: String) -> String {
        guard field.contains(separator) || field.contains("\"") || field.contains("\n") || field.contains("\r") else {
            return field
        }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// `Wristmeter 2026-11-30 1010.csv`
    public static func fileName(for start: Date?, timeZone: TimeZone = .current) -> String {
        guard let start else { return "Wristmeter.csv" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HHmm"
        return "Wristmeter \(formatter.string(from: start)).csv"
    }
}
