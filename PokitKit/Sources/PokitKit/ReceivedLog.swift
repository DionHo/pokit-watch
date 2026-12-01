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
///
/// What is shown are *parts*: a received session, cut where the user started a new session
/// from a label ("New session from here"). A part's ID is the received session's ID for the
/// first part and the ID of the label it starts with for every later one, so titles, boards
/// and deletions can belong to a part. Value names and removals are kept with the received
/// session, so they survive cutting and joining.
public struct ReceivedLog: Codable, Equatable, Sendable {
    public var version = 1
    /// As the watch sent them.
    private var received: [RecordedSession] = []
    /// Title and board by part ID; value names and removals by received session ID (for an
    /// uncut session both are the same).
    public private(set) var edits: [UUID: SessionEdits] = [:]
    /// Deleted parts. The watch keeps its own copy and may send a session again; deleted stays
    /// deleted.
    public private(set) var deletedSessions: Set<UUID> = []
    /// Labels that start a new session on the iPhone.
    public private(set) var splits: Set<UUID> = []

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case version, received = "sessions", edits, deletedSessions, splits
    }

    // Files written before editing or cutting existed lack the later keys.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        received = try container.decodeIfPresent([RecordedSession].self, forKey: .received) ?? []
        edits = try container.decodeIfPresent([UUID: SessionEdits].self, forKey: .edits) ?? [:]
        deletedSessions = try container.decodeIfPresent(Set<UUID>.self, forKey: .deletedSessions) ?? []
        splits = try container.decodeIfPresent(Set<UUID>.self, forKey: .splits) ?? []
    }

    // MARK: Receiving

    /// Adds a session or replaces the copy received earlier. A session deleted as a whole is
    /// ignored.
    public mutating func upsert(_ session: RecordedSession) {
        let isCut = session.labels.contains { splits.contains($0.id) }
        guard isCut || !deletedSessions.contains(session.id) else { return }
        if let index = received.firstIndex(where: { $0.id == session.id }) {
            received[index] = session
        } else {
            received.append(session)
        }
    }

    // MARK: Reading, with the edits applied

    /// The parts to show, oldest first, without deleted ones.
    public var sessions: [RecordedSession] {
        received.flatMap(parts(of:))
            .filter { !deletedSessions.contains($0.id) }
            .sorted { ($0.start ?? .distantPast) < ($1.start ?? .distantPast) }
    }

    public func session(id: UUID) -> RecordedSession? {
        sessions.first { $0.id == id }
    }

    public func edits(for sessionID: UUID) -> SessionEdits {
        edits[sessionID] ?? SessionEdits()
    }

    public func title(of sessionID: UUID) -> String? {
        edits[sessionID]?.title
    }

    /// Whether the part was cut off an earlier one on the iPhone (and can be joined back).
    public func isCutOff(_ sessionID: UUID) -> Bool {
        splits.contains(sessionID)
    }

    /// The label's values that were not removed, in the order they were saved.
    public func values(for labelID: UUID, in session: RecordedSession) -> [RecordedValue] {
        let removed = valueEdits(for: session.id).removedValues
        return session.values(for: labelID).filter { !removed.contains($0.id) }
    }

    /// All values of the session that were not removed.
    public func values(in session: RecordedSession) -> [RecordedValue] {
        let removed = valueEdits(for: session.id).removedValues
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
        if let given = valueEdits(for: sessionID).valueNames[value.id] {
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
        edits[receivedID(of: sessionID), default: SessionEdits()].valueNames[valueID] = trimmed.isEmpty ? nil : trimmed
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
        edits[receivedID(of: sessionID), default: SessionEdits()].removedValues.insert(valueID)
    }

    /// Deletes a part. Once every part of a received session is gone, so is the session.
    public mutating func deleteSession(_ sessionID: UUID) {
        let receivedID = receivedID(of: sessionID)
        deletedSessions.insert(sessionID)
        if sessionID != receivedID {
            edits[sessionID] = nil
        }
        guard let original = received.first(where: { $0.id == receivedID }) else { return }
        let remaining = parts(of: original).filter { !deletedSessions.contains($0.id) }
        if remaining.isEmpty {
            received.removeAll { $0.id == receivedID }
            edits[receivedID] = nil
            for label in original.labels where splits.contains(label.id) {
                splits.remove(label.id)
                deletedSessions.remove(label.id)
                edits[label.id] = nil
            }
            deletedSessions.insert(receivedID)
        }
    }

    /// Starts a new session with this label: it and everything after it become a part of
    /// their own. Nothing happens for a label that starts a session already.
    public mutating func startSession(atLabel labelID: UUID) {
        guard let part = sessions.first(where: { $0.labels.contains { $0.id == labelID } }),
              part.labels.first?.id != labelID else { return }
        splits.insert(labelID)
    }

    /// Joins a part that was cut off back to the one before it. Its own title and board go.
    public mutating func joinWithPrevious(_ sessionID: UUID) {
        guard splits.contains(sessionID) else { return }
        splits.remove(sessionID)
        edits[sessionID] = nil
        deletedSessions.remove(sessionID)
    }

    // MARK: Parts

    private func parts(of session: RecordedSession) -> [RecordedSession] {
        var parts: [RecordedSession] = []
        var current = RecordedSession(id: session.id, device: session.device)
        var partOfLabel: [UUID: Int] = [:]
        for label in session.labels {
            if splits.contains(label.id), !current.labels.isEmpty {
                parts.append(current)
                current = RecordedSession(id: label.id, device: session.device)
            }
            current.labels.append(label)
            partOfLabel[label.id] = parts.count
        }
        parts.append(current)
        for value in session.values {
            if let index = partOfLabel[value.labelID] {
                parts[index].values.append(value)
            }
        }
        return parts
    }

    /// The received session a part belongs to.
    private func receivedID(of sessionID: UUID) -> UUID {
        if received.contains(where: { $0.id == sessionID }) {
            return sessionID
        }
        return received.first { session in session.labels.contains { $0.id == sessionID } }?.id ?? sessionID
    }

    private func valueEdits(for sessionID: UUID) -> SessionEdits {
        edits[receivedID(of: sessionID)] ?? SessionEdits()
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
