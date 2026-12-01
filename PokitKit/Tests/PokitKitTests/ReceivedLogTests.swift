import XCTest
@testable import PokitKit

final class ReceivedLogTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let utc = TimeZone(identifier: "UTC")!

    /// A session as the watch sends it: "inputs G1 2G5" with six values, the third saved
    /// twice by mistake, and "VCC" with one.
    private func received() -> (log: ReceivedLog, session: RecordedSession) {
        var watch = MeasurementLog()
        let inputs = watch.addLabel("inputs G1 2G5", at: start, device: "PokitPro")
        for (index, volts) in [3.301, 3.298, 0.5, 3.302, 3.297, 3.299].enumerated() {
            watch.addValue(RecordedValue(
                time: start.addingTimeInterval(Double(index + 1) * 10), labelID: inputs.id, mode: .dcVoltage,
                value: volts, unit: "V", text: String(format: "%.3f V", volts), range: "10 V"
            ))
        }
        let vcc = watch.addLabel("VCC", at: start.addingTimeInterval(100))
        watch.addValue(RecordedValue(
            time: start.addingTimeInterval(110), labelID: vcc.id, mode: .dcVoltage,
            value: 4.987, unit: "V", text: "4.987 V", range: "10 V", manual: true
        ))
        var log = ReceivedLog()
        log.upsert(watch.sessions[0])
        return (log, watch.sessions[0])
    }

    private func names(_ log: ReceivedLog, _ session: RecordedSession, label index: Int) -> [String] {
        log.values(for: session.labels[index].id, in: session).map { log.name(of: $0, in: session.id)?.text ?? "" }
    }

    func testWatchGuessesUntilNamedOnThePhone() throws {
        var (log, session) = received()
        let third = log.values(for: session.labels[0].id, in: session)[2]
        XCTAssertEqual(log.name(of: third, in: session.id)?.text, "G3")
        XCTAssertEqual(log.name(of: third, in: session.id)?.confirmed, false)

        log.setName("G2 again", forValue: third.id, inSession: session.id)
        XCTAssertEqual(log.name(of: third, in: session.id)?.text, "G2 again")
        XCTAssertEqual(log.name(of: third, in: session.id)?.confirmed, true)

        // An empty name goes back to the guess.
        log.setName("  ", forValue: third.id, inSession: session.id)
        XCTAssertEqual(log.name(of: third, in: session.id)?.confirmed, false)
    }

    func testCleanupOfAShiftedSeries() {
        var (log, session) = received()
        let label = session.labels[0]
        // The third value was a slip; removing it and naming the series again puts G3 to G5
        // where they belong.
        let slip = log.values(for: label.id, in: session)[2]
        log.removeValue(slip.id, inSession: session.id)
        XCTAssertEqual(names(log, session, label: 0), ["G1", "G2", "G4", "G5", ""])
        log.nameValues(ofLabel: label.id, inSession: session.id, from: "G1 to G5")
        XCTAssertEqual(names(log, session, label: 0), ["G1", "G2", "G3", "G4", "G5"])
        XCTAssertEqual(log.values(in: session).count, 6)
    }

    func testOneNameForEveryValueOfALabel() {
        var (log, session) = received()
        log.nameValues(ofLabel: session.labels[1].id, inSession: session.id, from: "Supply")
        XCTAssertEqual(names(log, session, label: 1), ["Supply"])
        log.nameValues(ofLabel: session.labels[0].id, inSession: session.id, from: "Input")
        XCTAssertEqual(Set(names(log, session, label: 0)), ["Input"])
    }

    func testResendKeepsTheEdits() {
        var (log, session) = received()
        let first = session.values[0]
        log.setName("A", forValue: first.id, inSession: session.id)
        log.removeValue(session.values[1].id, inSession: session.id)
        log.renameSession(session.id, to: "Board rev B")

        var resent = session
        resent.values.append(RecordedValue(
            time: start.addingTimeInterval(200), labelID: session.labels[1].id, mode: .dcVoltage,
            value: 5, unit: "V", text: "5.000 V"
        ))
        log.upsert(resent)
        XCTAssertEqual(log.name(of: first, in: session.id)?.text, "A")
        XCTAssertEqual(log.values(in: resent).count, 7)
        XCTAssertEqual(log.title(of: session.id), "Board rev B")
    }

    func testBoardInFrontOfEveryName() throws {
        var watch = MeasurementLog()
        let board = watch.addLabel("M5StickS3", at: start)
        XCTAssertTrue(board.isBoard)
        let inputs = watch.addLabel("G1 bis G2", at: start.addingTimeInterval(10))
        for index in 0..<2 {
            watch.addValue(RecordedValue(
                time: start.addingTimeInterval(20 + Double(index)), labelID: inputs.id, mode: .dcVoltage,
                value: 3.3, unit: "V", text: "3.300 V"
            ))
        }
        var log = ReceivedLog()
        let session = watch.sessions[0]
        log.upsert(session)
        let first = session.values[0]
        XCTAssertEqual(log.board(of: session.id), "M5StickS3")
        XCTAssertEqual(log.displayName(of: first, in: session.id)?.text, "M5StickS3 G1")
        // Names edited on the iPhone get the board too; editing shows the name without it.
        log.setName("SDA", forValue: first.id, inSession: session.id)
        XCTAssertEqual(log.displayName(of: first, in: session.id)?.text, "M5StickS3 SDA")
        XCTAssertEqual(log.name(of: first, in: session.id)?.text, "SDA")

        // A misheard board is corrected once, and every name follows.
        log.renameBoard(session.id, to: "M5StickC")
        XCTAssertEqual(log.displayName(of: session.values[1], in: session.id)?.text, "M5StickC G2")
        let csv = CSVExport.make(log, sessionIDs: [session.id], decimalSeparator: ".", timeZone: utc)
        XCTAssertTrue(csv.contains(",M5StickC SDA,3.3,"), csv)
        // Empty: no board at all.
        log.renameBoard(session.id, to: " ")
        XCTAssertNil(log.board(of: session.id))
        XCTAssertEqual(log.displayName(of: first, in: session.id)?.text, "SDA")
    }

    /// The owner's case: the continuity check at the USB port and the battery check ended up
    /// in one session, the first label taken for the board.
    private func mixedSession() -> (log: ReceivedLog, session: RecordedSession) {
        var watch = MeasurementLog()
        let usb = watch.addLabel("Am USB Port den Durchgang", at: start)
        watch.addValue(RecordedValue(
            time: start.addingTimeInterval(10), labelID: usb.id, mode: .continuity,
            value: 0.082, unit: "Ω", text: "0.082 Ω", hasContinuity: true
        ))
        let battery = watch.addLabel("Batterien ob die noch leer sind oder noch voll", at: start.addingTimeInterval(60))
        watch.addValue(RecordedValue(
            time: start.addingTimeInterval(70), labelID: battery.id, mode: .dcVoltage,
            value: 0.484, unit: "V", text: "0.484 V", range: "2 V"
        ))
        var log = ReceivedLog()
        log.upsert(watch.sessions[0])
        return (log, watch.sessions[0])
    }

    func testStartingANewSessionFromALabel() throws {
        var (log, session) = mixedSession()
        let battery = session.labels[1]
        let batteryValue = session.values[1]
        log.setName("Batterie 1", forValue: batteryValue.id, inSession: session.id)
        XCTAssertEqual(log.displayName(of: batteryValue, in: session.id)?.text, "Am USB Port den Durchgang Batterie 1")

        log.startSession(atLabel: battery.id)
        XCTAssertEqual(log.sessions.count, 2)
        let first = try XCTUnwrap(log.session(id: session.id))
        let second = try XCTUnwrap(log.session(id: battery.id))
        XCTAssertEqual(first.labels.map(\.text), ["Am USB Port den Durchgang"])
        XCTAssertEqual(first.values.count, 1)
        XCTAssertEqual(second.labels.map(\.text), ["Batterien ob die noch leer sind oder noch voll"])
        XCTAssertEqual(second.values.map(\.id), [batteryValue.id])
        XCTAssertTrue(log.isCutOff(battery.id))
        XCTAssertFalse(log.isCutOff(session.id))

        // The new session has no board, so the name loses the prefix but keeps what was given.
        XCTAssertNil(log.board(of: battery.id))
        XCTAssertEqual(log.displayName(of: batteryValue, in: battery.id)?.text, "Batterie 1")
        // Each part has its own title and board.
        log.renameSession(battery.id, to: "Batterien")
        log.renameBoard(battery.id, to: "Fernbedienung")
        XCTAssertEqual(log.title(of: battery.id), "Batterien")
        XCTAssertNil(log.title(of: session.id))
        XCTAssertEqual(log.displayName(of: batteryValue, in: battery.id)?.text, "Fernbedienung Batterie 1")
        // The mistaken board of the first part can be removed.
        log.renameBoard(session.id, to: "")
        XCTAssertNil(log.board(of: session.id))

        // A label that starts a session already cannot start another.
        log.startSession(atLabel: session.labels[0].id)
        log.startSession(atLabel: battery.id)
        XCTAssertEqual(log.sessions.count, 2)
    }

    func testResendFromTheWatchKeepsTheCut() throws {
        var (log, session) = mixedSession()
        log.startSession(atLabel: session.labels[1].id)
        var resent = session
        let more = RecordedLabel(time: start.addingTimeInterval(120), text: "Batterie zwei")
        resent.labels.append(more)
        resent.values.append(RecordedValue(
            time: start.addingTimeInterval(130), labelID: more.id, mode: .dcVoltage,
            value: 1.5, unit: "V", text: "1.500 V"
        ))
        log.upsert(resent)
        XCTAssertEqual(log.sessions.count, 2)
        // What the watch adds later belongs to the last part.
        XCTAssertEqual(log.session(id: session.labels[1].id)?.labels.count, 2)
        XCTAssertEqual(log.session(id: session.labels[1].id)?.values.count, 2)
    }

    func testJoiningBack() {
        var (log, session) = mixedSession()
        let battery = session.labels[1].id
        log.startSession(atLabel: battery)
        log.renameSession(battery, to: "Batterien")
        log.joinWithPrevious(battery)
        XCTAssertEqual(log.sessions.count, 1)
        XCTAssertEqual(log.sessions[0].labels.count, 2)
        XCTAssertNil(log.title(of: battery))
        // Joining something that was never cut does nothing.
        log.joinWithPrevious(session.id)
        XCTAssertEqual(log.sessions.count, 1)
    }

    func testDeletingOnePartKeepsTheOther() throws {
        var (log, session) = mixedSession()
        let battery = session.labels[1].id
        log.startSession(atLabel: battery)
        log.deleteSession(session.id)
        XCTAssertEqual(log.sessions.map(\.id), [battery])
        // A resend from the watch does not bring the deleted part back.
        log.upsert(session)
        XCTAssertEqual(log.sessions.map(\.id), [battery])
        // Deleting the last part removes the session; it stays deleted.
        log.deleteSession(battery)
        XCTAssertTrue(log.sessions.isEmpty)
        log.upsert(session)
        XCTAssertTrue(log.sessions.isEmpty)
    }

    func testCutsSurviveSaving() throws {
        var (log, session) = mixedSession()
        log.startSession(atLabel: session.labels[1].id)
        let decoded = try JSONDecoder().decode(ReceivedLog.self, from: JSONEncoder().encode(log))
        XCTAssertEqual(decoded, log)
        XCTAssertEqual(decoded.sessions.count, 2)
    }

    func testDeletedSessionStaysDeleted() {
        var (log, session) = received()
        log.renameSession(session.id, to: "X")
        log.deleteSession(session.id)
        XCTAssertTrue(log.sessions.isEmpty)
        XCTAssertNil(log.title(of: session.id))
        log.upsert(session)
        XCTAssertTrue(log.sessions.isEmpty)
    }

    func testEmptyTitleShowsTheDateAgain() {
        var (log, session) = received()
        log.renameSession(session.id, to: "  Board  ")
        XCTAssertEqual(log.title(of: session.id), "Board")
        log.renameSession(session.id, to: "")
        XCTAssertNil(log.title(of: session.id))
    }

    func testRoundTripAndOlderFiles() throws {
        var (log, session) = received()
        log.setName("A", forValue: session.values[0].id, inSession: session.id)
        log.removeValue(session.values[1].id, inSession: session.id)
        let other = RecordedSession(labels: [RecordedLabel(time: start, text: "gone")])
        log.upsert(other)
        log.deleteSession(other.id)
        let data = try JSONEncoder().encode(log)
        XCTAssertEqual(try JSONDecoder().decode(ReceivedLog.self, from: data), log)

        // A file written by 0.5.0, before editing existed.
        let older = try JSONEncoder().encode(["version": 1])
        let decoded = try JSONDecoder().decode(ReceivedLog.self, from: older)
        XCTAssertTrue(decoded.sessions.isEmpty)
        XCTAssertTrue(decoded.edits.isEmpty)
    }

    func testCSVForAGermanSpreadsheet() {
        var (log, session) = received()
        log.renameSession(session.id, to: "Board; rev \"B\"")
        log.removeValue(session.values[2].id, inSession: session.id)
        let csv = CSVExport.make(log, sessionIDs: [session.id], decimalSeparator: ",", timeZone: utc)
        XCTAssertTrue(csv.hasPrefix("\u{FEFF}Session;Started;Label;Name;Value;Unit;Shown;Mode;Range;Time;Manual\r\n"))
        let lines = csv.dropFirst().components(separatedBy: "\r\n").filter { !$0.isEmpty }
        // Header, five input values (one removed) and VCC.
        XCTAssertEqual(lines.count, 7)
        XCTAssertEqual(
            lines[1],
            "\"Board; rev \"\"B\"\"\";2026-05-09 06:13:20;inputs G1 2G5;G1;3,301;V;3.301 V;DC Voltage;10 V;2026-05-09 06:13:30;"
        )
        XCTAssertTrue(lines[6].hasSuffix(";4,987;V;4.987 V;DC Voltage;10 V;2026-05-09 06:15:10;yes"))
    }

    func testCSVWithDecimalPoint() {
        let (log, session) = received()
        let csv = CSVExport.make(log, sessionIDs: [session.id], decimalSeparator: ".", timeZone: utc)
        let lines = csv.dropFirst().components(separatedBy: "\r\n")
        XCTAssertEqual(lines[0], "Session,Started,Label,Name,Value,Unit,Shown,Mode,Range,Time,Manual")
        XCTAssertEqual(lines[1], ",2026-05-09 06:13:20,inputs G1 2G5,G1,3.301,V,3.301 V,DC Voltage,10 V,2026-05-09 06:13:30,")
    }

    func testCSVNumbersWithoutFloatNoise() {
        XCTAssertEqual(String(format: "%.7g", Double(Float(3.301))), "3.301")
        XCTAssertEqual(String(format: "%.7g", 4.7e-6), "4.7e-06")
    }

    func testFileName() {
        XCTAssertEqual(CSVExport.fileName(for: start, timeZone: utc), "Wristmeter 2026-05-09 0613.csv")
        XCTAssertEqual(CSVExport.fileName(for: nil), "Wristmeter.csv")
    }
}
