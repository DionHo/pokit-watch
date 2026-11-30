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

    public init(id: UUID = UUID(), time: Date, text: String, seriesNames: [String]? = nil) {
        self.id = id
        self.time = time
        self.text = text
        self.seriesNames = seriesNames ?? SeriesLabel.names(in: text)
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

    /// Adds a label, to the latest session or, after a pause, to a new one.
    @discardableResult
    public mutating func addLabel(_ text: String, at time: Date, device: String? = nil) -> RecordedLabel {
        let label = RecordedLabel(time: time, text: text)
        let continues = sessions.last?.lastActivity.map { time.timeIntervalSince($0) <= MeasurementLog.sessionGap } ?? false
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

/// Finds a numbered series in a dictated label, such as "inputs G1 to G5" or "G1 bis G5".
public enum SeriesLabel {
    /// Longer series are taken for a misheard number.
    public static let maximumCount = 64

    /// Names of the first series in `text`, in the order given ("G5 to G1" counts down).
    /// Empty if the text names none.
    public static func names(in text: String) -> [String] {
        let normalized = replacingNumberWords(in: text)
        let nsText = normalized as NSString
        let whole = NSRange(location: 0, length: nsText.length)
        for match in seriesPattern.matches(in: normalized, range: whole) {
            // Groups: 1 short prefix followed by a space, 2 short prefix followed by a dot,
            // 3 prefix written together, 4 first number, 5 the word or dash between,
            // 6/7/8 the second item's prefix, 9 second number.
            func group(_ number: Int) -> String? {
                let range = match.range(at: number)
                return range.location == NSNotFound ? nil : nsText.substring(with: range)
            }
            let spaced = group(1)
            // German dictation writes "G1" as "G.1"; the dot was never said.
            let prefix = spaced ?? group(2) ?? group(3) ?? ""
            let otherPrefix = group(6) ?? group(7) ?? group(8) ?? ""
            guard let firstText = group(4), let lastText = group(9),
                  let first = Int(firstText), let last = Int(lastText) else { continue }
            // "A1 to B5" is not a series; "G1 to 5" and "G1 to G5" are.
            guard otherPrefix.isEmpty || otherPrefix.lowercased() == prefix.lowercased() else { continue }
            // Dictation hears "to" as "2" ("G1 2G5"). That only counts when both items carry
            // the same letters; "1 2 5" is three numbers.
            if group(5) == "2", prefix.isEmpty || otherPrefix.isEmpty { continue }
            let count = abs(last - first) + 1
            guard count >= 2, count <= maximumCount else { continue }
            let step = last >= first ? 1 : -1
            let separator = spaced == nil ? "" : " "
            return stride(from: first, through: last, by: step).map { "\(prefix)\(separator)\($0)" }
        }
        return []
    }

    /// One or more letters (up to three when separated by a space or a dot, as in "G 1",
    /// "Pin 3" or "G.1"), a number, a word or dash for "to", and the same again. Numbers
    /// inside decimals such as "3.3-5" do not count. "2" stands for a misheard "to" when
    /// letters follow it.
    private static let seriesPattern: NSRegularExpression = {
        let item = #"(?:(\p{L}{1,3})\s|(\p{L}{1,3})\.\s?|(\p{L}{0,6}))(\d{1,3})"#
        let otherItem = item
        let to = #"\s*(to|too|bis|through|thru|till|until|-|–|—|2(?=\s?\p{L}))\s*"#
        let pattern = #"(?<![\p{L}\p{N}.,])"# + item + to + otherItem + #"(?![\p{N}]|[.,]\d)"#
        // The pattern is constant; failing to compile it is a programming error caught by the tests.
        return try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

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
