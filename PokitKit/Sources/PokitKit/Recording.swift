import Foundation

// The measurement log: labels the user dictates on the watch and the readings saved under
// them. The watch records; the iPhone receives the sessions and is where they are cleaned
// up (renaming, deleting). The types are Codable so both sides share one file format.

/// A label as dictated on the watch. The values saved after it belong to it until the next
/// label.
public struct RecordedLabel: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var time: Date
    /// Exactly as dictated. Kept unchanged, whatever is made of it later.
    public var text: String
    /// Names of a series found in the text ("G1 to G5" gives G1…G5), empty if there is none.
    /// The watch uses them to name values provisionally and to know when a series is done.
    public var seriesNames: [String]
    /// The label names the board the session is about ("M5StickS3"), not points on it. The
    /// owner's rule: the first label of a session, unless it names a series itself.
    public var isBoard: Bool

    public init(id: UUID = UUID(), time: Date, text: String, seriesNames: [String]? = nil, isBoard: Bool = false) {
        self.id = id
        self.time = time
        self.text = text
        self.seriesNames = seriesNames ?? SeriesLabel.names(in: text)
        self.isBoard = isBoard
    }

    private enum CodingKeys: String, CodingKey {
        case id, time, text, seriesNames, isBoard
    }

    // Labels recorded before boards existed have no `isBoard`.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        time = try container.decode(Date.self, forKey: .time)
        text = try container.decode(String.self, forKey: .text)
        seriesNames = try container.decodeIfPresent([String].self, forKey: .seriesNames) ?? []
        isBoard = try container.decodeIfPresent(Bool.self, forKey: .isBoard) ?? false
    }

    /// How many values the series asks for, if the label names one.
    public var expectedCount: Int? {
        seriesNames.isEmpty ? nil : seriesNames.count
    }
}

/// One saved reading.
public struct RecordedValue: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var time: Date
    public var labelID: UUID
    public var mode: MultimeterMode
    /// In base units (V, A, Ω, F, °C).
    public var value: Double
    /// Base unit of `value`.
    public var unit: String
    /// As the watch showed it when it was saved, e.g. `3.302 V`.
    public var text: String
    /// Range it was measured in, e.g. `6 V`, for modes with ranges.
    public var range: String?
    /// Continuity mode only.
    public var hasContinuity: Bool?
    /// Saved by hand (Pokit Pro button, long press on the value) rather than automatically.
    public var manual: Bool
    /// The watch's guess from the label's series, e.g. `G3`. Only a guess: a value measured
    /// twice shifts everything after it.
    public var provisionalName: String?

    public init(
        id: UUID = UUID(),
        time: Date,
        labelID: UUID,
        mode: MultimeterMode,
        value: Double,
        unit: String,
        text: String,
        range: String? = nil,
        hasContinuity: Bool? = nil,
        manual: Bool = false,
        provisionalName: String? = nil
    ) {
        self.id = id
        self.time = time
        self.labelID = labelID
        self.mode = mode
        self.value = value
        self.unit = unit
        self.text = text
        self.range = range
        self.hasContinuity = hasContinuity
        self.manual = manual
        self.provisionalName = provisionalName
    }
}

/// Labels and values that belong together in time.
public struct RecordedSession: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// In the order they were dictated. A session always starts with a label.
    public var labels: [RecordedLabel]
    /// In the order they were saved.
    public var values: [RecordedValue]
    /// Name of the Pokit, if one was known.
    public var device: String?

    public init(id: UUID = UUID(), labels: [RecordedLabel] = [], values: [RecordedValue] = [], device: String? = nil) {
        self.id = id
        self.labels = labels
        self.values = values
        self.device = device
    }

    public var start: Date? {
        labels.first?.time
    }

    /// Time of the latest label or value.
    public var lastActivity: Date? {
        [labels.last?.time, values.last?.time].compactMap { $0 }.max()
    }

    public func values(for labelID: UUID) -> [RecordedValue] {
        values.filter { $0.labelID == labelID }
    }

    /// The board as dictated, if the session has one.
    public var board: String? {
        labels.first(where: \.isBoard)?.text
    }

    /// `M5StickS3 G1`: a value's name with the session's board in front.
    public static func name(_ name: String, onBoard board: String?) -> String {
        guard let board, !board.isEmpty else { return name }
        return "\(board) \(name)"
    }
}

/// Everything recorded on the watch, as it is stored there.
public struct MeasurementLog: Codable, Equatable, Sendable {
    /// A label dictated after this long without any activity starts a new session.
    public static let sessionGap: TimeInterval = 30 * 60
    /// Older sessions are dropped beyond this many.
    public static let maximumSessions = 100

    public var version = 1
    public private(set) var sessions: [RecordedSession] = []

    public init() {}

    /// Adds a label, to the latest session or, after a pause, to a new one. The first label of
    /// a new session names the board, unless it names a series ("G1 bis G5" is a measuring
    /// label even when the board was forgotten).
    @discardableResult
    public mutating func addLabel(_ text: String, at time: Date, device: String? = nil) -> RecordedLabel {
        let continues = sessions.last?.lastActivity.map { time.timeIntervalSince($0) <= MeasurementLog.sessionGap } ?? false
        var label = RecordedLabel(time: time, text: text)
        label.isBoard = !continues && label.seriesNames.isEmpty
        if continues {
            sessions[sessions.count - 1].labels.append(label)
            if sessions[sessions.count - 1].device == nil {
                sessions[sessions.count - 1].device = device
            }
        } else {
            sessions.append(RecordedSession(labels: [label], device: device))
            if sessions.count > MeasurementLog.maximumSessions {
                sessions.removeFirst(sessions.count - MeasurementLog.maximumSessions)
            }
        }
        return label
    }

    /// Adds a value to its label's session and names it after the label's series, if any.
    /// Returns the value as stored, or `nil` if the label is unknown or the value not finite.
    @discardableResult
    public mutating func addValue(_ value: RecordedValue) -> RecordedValue? {
        guard value.value.isFinite,
              let index = sessions.lastIndex(where: { session in session.labels.contains { $0.id == value.labelID } }),
              let label = sessions[index].labels.first(where: { $0.id == value.labelID }) else {
            return nil
        }
        var stored = value
        let position = sessions[index].values(for: label.id).count
        if stored.provisionalName == nil, position < label.seriesNames.count {
            stored.provisionalName = label.seriesNames[position]
        }
        sessions[index].values.append(stored)
        return stored
    }

    /// Forgets the series the watch read into a label ("without series" on the watch): no
    /// expected count, no provisional names. The dictated text stays.
    @discardableResult
    public mutating func dropSeries(ofLabel labelID: UUID) -> RecordedLabel? {
        guard let session = sessions.lastIndex(where: { $0.labels.contains { $0.id == labelID } }),
              let label = sessions[session].labels.firstIndex(where: { $0.id == labelID }) else {
            return nil
        }
        sessions[session].labels[label].seriesNames = []
        for index in sessions[session].values.indices where sessions[session].values[index].labelID == labelID {
            sessions[session].values[index].provisionalName = nil
        }
        return sessions[session].labels[label]
    }

    /// Removes a value. The provisional names of later values stay as they are.
    @discardableResult
    public mutating func removeValue(id: UUID) -> Bool {
        for index in sessions.indices.reversed() {
            if let position = sessions[index].values.firstIndex(where: { $0.id == id }) {
                sessions[index].values.remove(at: position)
                return true
            }
        }
        return false
    }
}

// MARK: - Series in a label

/// Finds the numbered points a dictated label names: a range ("inputs G1 to G5", "G1 bis G5"),
/// a list ("G13, G11 und G12"), or both ("G13, G11 und G23-24").
///
/// Dictation adds its own noise, all seen on the owner's watch: "to" heard as "2" ("G1 2G5"),
/// a dot after the letter in German ("G.1"), numbers written as words ("G elf"), spaces
/// inside a name ("G 23"). The rules below undo exactly that; the dictated text itself is
/// kept unchanged.
public enum SeriesLabel {
    /// Longer series are taken for a misheard number.
    public static let maximumCount = 64

    /// Names of the first series or list in `text`, in the order given ("G5 to G1" counts
    /// down). Empty if the text names fewer than two points.
    public static func names(in text: String) -> [String] {
        let tokens = tokenize(replacingNumberWords(in: text))
        for start in tokens.indices {
            if let names = run(from: start, in: tokens), names.count >= 2 {
                return names
            }
        }
        return []
    }

    /// The names as short as `names(in:)` reads them back: runs of three or more as
    /// "G1 – G5", everything else one by one.
    public static func compactText(_ names: [String]) -> String {
        var parts: [String] = []
        var index = 0
        while index < names.count {
            var end = index
            var step: Int?
            while end + 1 < names.count,
                  let current = split(names[end]), let next = split(names[end + 1]),
                  next.prefix == current.prefix {
                let difference = next.number - current.number
                guard abs(difference) == 1, step == nil || step == difference else { break }
                step = difference
                end += 1
            }
            if end - index >= 2 {
                parts.append("\(names[index]) – \(names[end])")
            } else {
                parts.append(contentsOf: names[index...end])
            }
            index = end + 1
        }
        return parts.joined(separator: ", ")
    }

    // MARK: Tokens

    private enum Token {
        /// A point: letters (possibly none) and a number. `spaced` when a space, not a dot,
        /// stood between them.
        case item(prefix: String, spaced: Bool, number: Int)
        /// "to", "bis", a dash, or a "2" that stands for a misheard "to".
        case through
        /// A comma, "und", "and".
        case and
        /// Anything else ends a list.
        case other
    }

    private static let separatorWords = "to|too|bis|through|thru|till|until|und|and|sowie|plus"

    private static let tokenPattern: NSRegularExpression = {
        let words = separatorWords
        // 1: "2" followed by a point ("G1 2G5"), but not by a word such as "bis".
        let misheardTo = #"(?<![\p{L}\p{N}.,])(2)(?=\s?(?!(?:"# + words + #")[\s.\d])\p{L}{1,3}\.?\s?\d)"#
        // 2/3: up to three letters, then a space or a dot ("G 23", "G.1", "Pin 3");
        // 4: letters written together with the number; 5: the number. Separator words are
        // never letters of a point, and numbers inside decimals ("3.3", "3,3") are not points.
        // A point may follow a digit directly: the misheard "2" in "G1 2G5" is taken first. It
        // must not run on into letters: "M5StickS3" or "STM32F4" name a board, not points.
        let item = #"(?<![\p{L}.,])(?:(?!(?:"# + words + #")[\s.])(\p{L}{1,3})(\s|\.\s?)|(?!(?:"#
            + words + #")\d)(\p{L}{1,6}))?(\d{1,3})(?![\p{L}\p{N}]|[.,]\d)"#
        // 6/7: a range.
        let through = #"(?<![\p{L}])("# + "to|too|bis|through|thru|till|until" + #")(?![\p{L}])|([-–—])"#
        // 8/9: a list.
        let and = #"([,;&+])|(?<![\p{L}])(und|and|sowie|plus)(?![\p{L}])"#
        // 10: everything else; words of letters and digits ("M5StickS3") and decimals in one piece.
        let other = #"([\p{L}\p{N}]+(?:[.,]\p{N}+)*|\S)"#
        let pattern = [misheardTo, item, through, and, other].joined(separator: "|")
        // The pattern is constant; failing to compile it is a programming error caught by the tests.
        return try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    private static func tokenize(_ text: String) -> [Token] {
        let nsText = text as NSString
        let matches = tokenPattern.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        return matches.map { match in
            func string(_ group: Int) -> String? {
                let range = match.range(at: group)
                return range.location == NSNotFound ? nil : nsText.substring(with: range)
            }
            if string(1) != nil {
                return .through
            }
            if let numberText = string(5), let number = Int(numberText) {
                if let prefix = string(2) {
                    // German dictation writes "G1" as "G.1"; the dot was never said.
                    return .item(prefix: prefix, spaced: !(string(3) ?? "").contains("."), number: number)
                }
                return .item(prefix: string(4) ?? "", spaced: false, number: number)
            }
            if string(6) != nil || string(7) != nil {
                return .through
            }
            if string(8) != nil || string(9) != nil {
                return .and
            }
            return .other
        }
    }

    /// The names of the list that starts at `start`, or `nil` if it contains something that
    /// cannot be a series (a range between different letters, a misheard count).
    private static func run(from start: Int, in tokens: [Token]) -> [String]? {
        guard case let .item(firstPrefix, firstSpaced, firstNumber) = tokens[start] else { return nil }
        var prefix = firstPrefix
        var spaced = firstSpaced
        var last = firstNumber
        var names = [name(prefix, spaced, firstNumber)]
        var index = start + 1
        while index < tokens.count {
            switch tokens[index] {
            case .through:
                guard index + 1 < tokens.count, case let .item(otherPrefix, _, number) = tokens[index + 1] else {
                    return names
                }
                // "A1 to B5" is not a series; "G1 to 5" and "G1 to G5" are.
                guard otherPrefix.isEmpty || otherPrefix.lowercased() == prefix.lowercased() else { return nil }
                if number != last {
                    guard names.count + abs(number - last) <= maximumCount else { return nil }
                    let step = number > last ? 1 : -1
                    for value in stride(from: last + step, through: number, by: step) {
                        names.append(name(prefix, spaced, value))
                    }
                    last = number
                }
                index += 2
            case .and:
                guard index + 1 < tokens.count, case let .item(otherPrefix, otherSpaced, number) = tokens[index + 1] else {
                    return names
                }
                // A bare number continues with the letters before it ("G13, 14 und 15").
                if !otherPrefix.isEmpty {
                    prefix = otherPrefix
                    spaced = otherSpaced
                }
                names.append(name(prefix, spaced, number))
                last = number
                guard names.count <= maximumCount else { return nil }
                index += 2
            case let .item(otherPrefix, otherSpaced, number):
                // Dictation sometimes drops the comma ("G elf G zwölf"). Only points with the
                // same letters count then: "1 2 5" is not a list, nor is "ESP32 G1".
                guard !prefix.isEmpty, otherPrefix.lowercased() == prefix.lowercased() else { return names }
                prefix = otherPrefix
                spaced = otherSpaced
                names.append(name(prefix, spaced, number))
                last = number
                guard names.count <= maximumCount else { return nil }
                index += 1
            case .other:
                return names
            }
        }
        return names
    }

    /// One or two letters belong to the number ("G 23" is G23); a word keeps its space
    /// ("Pin 3").
    private static func name(_ prefix: String, _ spaced: Bool, _ number: Int) -> String {
        guard !prefix.isEmpty else { return String(number) }
        return spaced && prefix.count >= 3 ? "\(prefix) \(number)" : "\(prefix)\(number)"
    }

    /// `G12` → ("G", 12), `Pin 3` → ("Pin ", 3).
    private static func split(_ name: String) -> (prefix: String, number: Int)? {
        guard let range = name.range(of: #"\d+$"#, options: .regularExpression),
              let number = Int(name[range]) else { return nil }
        return (String(name[..<range.lowerBound]), number)
    }

    /// Dictation sometimes writes small numbers as words ("G one to G five").
    private static let numberWords: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
        "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14,
        "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20,
        "eins": 1, "zwei": 2, "drei": 3, "vier": 4, "fünf": 5, "sechs": 6, "sieben": 7, "acht": 8,
        "neun": 9, "zehn": 10, "elf": 11, "zwölf": 12, "dreizehn": 13, "vierzehn": 14,
        "fünfzehn": 15, "sechzehn": 16, "siebzehn": 17, "achtzehn": 18, "neunzehn": 19, "zwanzig": 20,
    ]

    private static let wordPattern: NSRegularExpression = {
        try! NSRegularExpression(pattern: #"\p{L}+"#)
    }()

    static func replacingNumberWords(in text: String) -> String {
        let result = NSMutableString(string: text)
        let matches = wordPattern.matches(in: text, range: NSRange(location: 0, length: result.length))
        for match in matches.reversed() {
            let word = result.substring(with: match.range).lowercased()
            if let number = numberWords[word] {
                result.replaceCharacters(in: match.range, with: String(number))
            }
        }
        return result as String
    }
}

// MARK: - When a reading is worth saving

/// Decides when a multimeter reading has settled and should be saved to the log.
///
/// A value counts as settled when the readings of the last `window` seconds stay within a
/// small band. After a save, the next one needs the reading to move away first: the probes
/// lifted (no contact) or a clearly different value. Holding the probes on one point saves
/// it once.
public struct StableReadingDetector: Sendable {
    private struct Sample: Sendable {
        var value: Double
        var time: Date
    }

    /// How long a value has to stay put.
    public var window: TimeInterval
    /// Fewest readings that make a settled value; guards against a slow update rate.
    public var minimumReadings: Int

    private var run: [Sample] = []
    private var savedValue: Double?
    private var mode: MultimeterMode?

    public init(window: TimeInterval = 1.0, minimumReadings: Int = 4) {
        self.window = window
        self.minimumReadings = minimumReadings
    }

    /// Takes one reading. Returns `true` when it completes a settled stretch that should be
    /// saved.
    public mutating func feed(
        _ value: Double,
        mode: MultimeterMode,
        condition: MeterDisplay.Condition,
        hasContinuity: Bool? = nil,
        at time: Date
    ) -> Bool {
        if mode != self.mode {
            reset()
            self.mode = mode
        }
        guard CaptureRules.isContact(value: value, mode: mode, condition: condition, hasContinuity: hasContinuity) else {
            run.removeAll()
            savedValue = nil
            return false
        }
        if let saved = savedValue {
            if abs(value - saved) <= CaptureRules.releaseDistance(around: saved, mode: mode) {
                run.removeAll()
                return false
            }
            savedValue = nil
        }

        run.append(Sample(value: value, time: time))
        let band = CaptureRules.tolerance(around: value, mode: mode)
        while run.count > 1, spread(of: run) > band {
            run.removeFirst()
        }
        // A little slack for notifications that arrive a bit early.
        guard run.count >= minimumReadings,
              let first = run.first,
              time.timeIntervalSince(first.time) >= window * 0.95 else {
            return false
        }
        savedValue = value
        run.removeAll()
        return true
    }

    /// A value was saved by hand. The next automatic save waits until the reading has moved
    /// away from it, as after an automatic one.
    public mutating func markSaved(_ value: Double, mode: MultimeterMode) {
        if mode != self.mode {
            reset()
            self.mode = mode
        }
        savedValue = value
        run.removeAll()
    }

    public mutating func reset() {
        run.removeAll()
        savedValue = nil
        mode = nil
    }

    private func spread(of samples: [Sample]) -> Double {
        guard let first = samples.first?.value else { return 0 }
        let low = samples.reduce(first) { min($0, $1.value) }
        let high = samples.reduce(first) { max($0, $1.value) }
        return high - low
    }
}

/// The numbers behind `StableReadingDetector`. Pokit publishes no noise figures; these are
/// generous guesses for a handheld meter and may need adjusting after real use.
public enum CaptureRules {
    /// Whether the reading looks like the probes are on something. Lifted probes read about
    /// zero for voltage, current and capacitance, and overload (open circuit) for resistance,
    /// continuity and diode. Such readings are never saved automatically.
    public static func isContact(
        value: Double,
        mode: MultimeterMode,
        condition: MeterDisplay.Condition,
        hasContinuity: Bool? = nil
    ) -> Bool {
        guard condition == .normal, value.isFinite else { return false }
        switch mode {
        case .dcVoltage:
            return abs(value) >= 0.01
        case .acVoltage:
            // Open AC inputs pick up some hum.
            return abs(value) >= 0.05
        case .dcCurrent, .acCurrent:
            return abs(value) >= 10e-6
        case .capacitance:
            return abs(value) >= 100e-12
        case .resistance:
            // Above both products' highest range: an open circuit that was not flagged.
            return abs(value) < 10e6
        case .continuity:
            return hasContinuity == true
        case .diode, .temperature, .externalTemperature:
            return true
        case .idle:
            return false
        }
    }

    /// Readings closer together than this count as the same value.
    public static func tolerance(around value: Double, mode: MultimeterMode) -> Double {
        let relative: Double
        let floor: Double
        switch mode {
        case .dcVoltage, .diode:
            relative = 0.005
            floor = 0.003
        case .acVoltage:
            relative = 0.015
            floor = 0.01
        case .dcCurrent:
            relative = 0.005
            floor = 5e-6
        case .acCurrent:
            relative = 0.015
            floor = 10e-6
        case .resistance:
            relative = 0.005
            floor = 0.5
        case .continuity:
            relative = 0.05
            floor = 1
        case .capacitance:
            relative = 0.02
            floor = 5e-12
        case .temperature, .externalTemperature:
            relative = 0
            floor = 0.3
        case .idle:
            relative = 0
            floor = 0
        }
        return max(abs(value) * relative, floor)
    }

    /// How far the reading has to move from a saved value before another one is saved.
    public static func releaseDistance(around value: Double, mode: MultimeterMode) -> Double {
        4 * tolerance(around: value, mode: mode)
    }
}
