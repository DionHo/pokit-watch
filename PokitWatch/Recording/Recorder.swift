import Foundation
import PokitKit
import WatchKit

/// The measurement log on the watch: labels the user dictates and the readings saved under
/// them.
///
/// Saving is on while there is an active label. Steady readings are saved by themselves
/// (`StableReadingDetector`); the Pokit Pro's button and a long press on the value save the
/// current reading at once. Leaving the app ends saving. The log is kept in a file; sending
/// it to the iPhone comes later.
final class Recorder: ObservableObject {
    /// The label new values go under. `nil` while nothing is being saved.
    @Published private(set) var activeLabel: RecordedLabel?
    /// Values saved under the active label so far.
    @Published private(set) var activeValues: [RecordedValue] = []
    /// The active label's series is complete: time to ask for the next label.
    @Published var asksForNextLabel = false
    /// Everything recorded, oldest session first.
    @Published private(set) var sessions: [RecordedSession] = []

    private var log = MeasurementLog()
    private var detector = StableReadingDetector()
    /// The latest usable reading, for saving by hand. Not published: it changes with every
    /// reading, and nothing on screen depends on it.
    private var latest: Sample?
    private let fileURL: URL?

    private struct Sample {
        var value: Double
        var mode: MultimeterMode
        var display: MeterDisplay
    }

    /// - Parameter persistent: `false` keeps everything in memory (simulator demo mode).
    init(persistent: Bool = true) {
        fileURL = persistent ? Recorder.makeFileURL() : nil
        load()
    }

    var isRecording: Bool {
        activeLabel != nil
    }

    // MARK: Intents

    /// Starts saving under a new label. Values already saved stay with their labels.
    func begin(_ text: String, device: String?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // The detector is not reset: if the probes still sit on the point saved last, that
        // point must not be saved again under the new label.
        activeLabel = log.addLabel(trimmed, at: Date(), device: device)
        activeValues = []
        asksForNextLabel = false
        latest = nil
        sessions = log.sessions
        save()
    }

    func stop() {
        guard activeLabel != nil || asksForNextLabel else { return }
        activeLabel = nil
        activeValues = []
        asksForNextLabel = false
        latest = nil
    }

    /// Takes back the value saved last under the active label.
    func removeLastValue() {
        guard let last = activeValues.last, log.removeValue(id: last.id) else { return }
        activeValues.removeLast()
        asksForNextLabel = false
        sessions = log.sessions
        save()
    }

    /// Saves the current reading right away. Returns `false` if there is no label or no
    /// usable reading.
    @discardableResult
    func saveNow() -> Bool {
        guard activeLabel != nil, let latest else {
            if activeLabel != nil {
                WKInterfaceDevice.current().play(.failure)
            }
            return false
        }
        detector.markSaved(latest.value, mode: latest.mode)
        return store(latest, manual: true)
    }

    // MARK: Readings

    /// Takes every reading shown on the meter screen while saving is on.
    func observe(reading: MultimeterReading, display: MeterDisplay, mode: MultimeterMode, at time: Date) {
        guard activeLabel != nil else { return }
        if display.condition == .normal, reading.value.isFinite {
            latest = Sample(value: reading.value, mode: mode, display: display)
        } else {
            latest = nil
        }
        let settled = detector.feed(
            reading.value,
            mode: mode,
            condition: display.condition,
            hasContinuity: display.hasContinuity,
            at: time
        )
        if settled, let latest {
            store(latest, manual: false)
        }
    }

    /// Mode or range changed: what was steady before says nothing about what comes now.
    func measurementChanged() {
        detector.reset()
        latest = nil
    }

    @discardableResult
    private func store(_ sample: Sample, manual: Bool) -> Bool {
        guard let label = activeLabel else { return false }
        let value = RecordedValue(
            time: Date(),
            labelID: label.id,
            mode: sample.mode,
            value: sample.value,
            unit: sample.mode.unit,
            text: sample.display.value.text,
            range: sample.display.rangeLabel,
            hasContinuity: sample.display.hasContinuity,
            manual: manual
        )
        guard let stored = log.addValue(value) else { return false }
        activeValues.append(stored)
        sessions = log.sessions
        save()
        if let expected = label.expectedCount, activeValues.count == expected {
            WKInterfaceDevice.current().play(.notification)
            asksForNextLabel = true
        } else {
            WKInterfaceDevice.current().play(.success)
        }
        return true
    }

    // MARK: Storage

    private static func makeFileURL() -> URL? {
        guard let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("measurement-log.json")
    }

    private func load() {
        guard let fileURL, let data = try? Data(contentsOf: fileURL),
              let stored = try? JSONDecoder().decode(MeasurementLog.self, from: data) else {
            return
        }
        log = stored
        sessions = stored.sessions
    }

    private func save() {
        guard let fileURL, let data = try? JSONEncoder().encode(log) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: Demo

    /// Example data for the simulator screenshots: an earlier label and a series in progress.
    func loadDemo(device: String?) {
        let now = Date()
        var demo = MeasurementLog()
        let supply = demo.addLabel("Supply VCC", at: now.addingTimeInterval(-240), device: device)
        demo.addValue(RecordedValue(
            time: now.addingTimeInterval(-230), labelID: supply.id, mode: .dcVoltage,
            value: 4.987, unit: "V", text: "4.987 V", range: "6 V"
        ))
        let inputs = demo.addLabel("Inputs G1 to G5", at: now.addingTimeInterval(-60), device: device)
        let first = demo.addValue(RecordedValue(
            time: now.addingTimeInterval(-50), labelID: inputs.id, mode: .dcVoltage,
            value: 3.301, unit: "V", text: "3.301 V", range: "6 V"
        ))
        let second = demo.addValue(RecordedValue(
            time: now.addingTimeInterval(-40), labelID: inputs.id, mode: .dcVoltage,
            value: 0.012, unit: "V", text: "0.012 V", range: "6 V", manual: true
        ))
        log = demo
        sessions = demo.sessions
        activeLabel = inputs
        activeValues = [first, second].compactMap { $0 }
    }
}
