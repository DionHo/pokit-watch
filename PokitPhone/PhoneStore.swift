import Foundation
import PokitKit
import WatchConnectivity

/// The sessions sent by the watch, kept in a file on the iPhone.
///
/// WatchConnectivity delivers what the watch queued while this app was not running as soon
/// as the app starts. A session that arrives again replaces the earlier copy.
final class PhoneStore: NSObject, ObservableObject, WCSessionDelegate {
    /// Oldest first.
    @Published private(set) var sessions: [RecordedSession] = []

    private var log = ReceivedLog()
    private let fileURL: URL?

    /// `-PhoneDemo list|detail` shows example data in the simulator, for screenshots.
    static let demoArgument = "PhoneDemo"

    override init() {
        let isDemo = UserDefaults.standard.string(forKey: PhoneStore.demoArgument) != nil
        let url = isDemo ? nil : PhoneStore.makeFileURL()
        fileURL = url
        log = url.flatMap(PhoneStore.read) ?? ReceivedLog()
        super.init()
        sessions = log.sessions
        if isDemo {
            loadDemo()
            return
        }
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func session(id: UUID) -> RecordedSession? {
        log.session(id: id)
    }

    private func receive(_ session: RecordedSession) {
        log.upsert(session)
        sessions = log.sessions
        save()
    }

    // MARK: Storage

    private static func makeFileURL() -> URL? {
        guard let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("received-sessions.json")
    }

    private static func read(from url: URL) -> ReceivedLog? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ReceivedLog.self, from: data)
    }

    private func save() {
        guard let fileURL, let data = try? JSONEncoder().encode(log) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: WCSessionDelegate (called on a background queue)

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        // The iPhone was paired with another watch; listen to the new one.
        WCSession.default.activate()
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let received = SessionTransfer.session(fromUserInfo: userInfo) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.receive(received)
        }
    }

    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // The file is gone once this method returns, so it is read right here.
        guard SessionTransfer.isSession(file.metadata ?? [:]),
              let data = try? Data(contentsOf: file.fileURL),
              let received = SessionTransfer.decode(data) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.receive(received)
        }
    }

    // MARK: Demo

    private func loadDemo() {
        let start = Date().addingTimeInterval(-3 * 3600)
        var watch = MeasurementLog()
        let supply = watch.addLabel("Supply VCC", at: start, device: "PokitPro")
        watch.addValue(RecordedValue(
            time: start.addingTimeInterval(20), labelID: supply.id, mode: .dcVoltage,
            value: 4.987, unit: "V", text: "4.987 V", range: "10 V"
        ))
        let inputs = watch.addLabel("inputs G1 2G5", at: start.addingTimeInterval(60))
        let readings: [(Double, String, Bool)] = [
            (3.301, "3.301 V", false), (3.298, "3.298 V", false), (0.012, "0.012 V", true),
            (3.302, "3.302 V", false), (3.297, "3.297 V", false), (3.299, "3.299 V", false),
        ]
        for (index, reading) in readings.enumerated() {
            watch.addValue(RecordedValue(
                time: start.addingTimeInterval(70 + Double(index) * 9), labelID: inputs.id, mode: .dcVoltage,
                value: reading.0, unit: "V", text: reading.1, range: "10 V", manual: reading.2
            ))
        }
        let earlier = Date().addingTimeInterval(-26 * 3600)
        var older = MeasurementLog()
        let resistors = older.addLabel("pull-ups R1 to R3", at: earlier, device: "PokitMeter")
        for (index, ohms) in [10_020.0, 9_985.0, 10_010.0].enumerated() {
            older.addValue(RecordedValue(
                time: earlier.addingTimeInterval(15 + Double(index) * 8), labelID: resistors.id, mode: .resistance,
                value: ohms, unit: "Ω", text: String(format: "%.2f kΩ", ohms / 1000), range: "15 kΩ"
            ))
        }
        for session in older.sessions + watch.sessions {
            log.upsert(session)
        }
        sessions = log.sessions
    }
}
