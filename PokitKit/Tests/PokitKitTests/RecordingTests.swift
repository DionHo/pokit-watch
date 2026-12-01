import XCTest
@testable import PokitKit

final class SeriesLabelTests: XCTestCase {
    func testSeriesWithLetterPrefix() {
        XCTAssertEqual(SeriesLabel.names(in: "inputs G1 to G5"), ["G1", "G2", "G3", "G4", "G5"])
        XCTAssertEqual(SeriesLabel.names(in: "Eingänge G1 bis G3"), ["G1", "G2", "G3"])
        XCTAssertEqual(SeriesLabel.names(in: "R12-R14"), ["R12", "R13", "R14"])
        XCTAssertEqual(SeriesLabel.names(in: "J3 – J4"), ["J3", "J4"])
        XCTAssertEqual(SeriesLabel.names(in: "g1 through g3"), ["g1", "g2", "g3"])
    }

    func testToMisheardAsTwo() {
        // What the watch's dictation made of "inputs G1 to G5".
        XCTAssertEqual(SeriesLabel.names(in: "inputs G1 2G5"), ["G1", "G2", "G3", "G4", "G5"])
        XCTAssertEqual(SeriesLabel.names(in: "G1 2 G3"), ["G1", "G2", "G3"])
        XCTAssertEqual(SeriesLabel.names(in: "G1 too G3"), ["G1", "G2", "G3"])
        // Without letters on both sides a 2 is just a number.
        XCTAssertEqual(SeriesLabel.names(in: "1 2 5"), [])
        XCTAssertEqual(SeriesLabel.names(in: "G1 2 5"), [])
        XCTAssertEqual(SeriesLabel.names(in: "G1 2H5"), [])
        // A real 2 in a series still works.
        XCTAssertEqual(SeriesLabel.names(in: "G2 to G4"), ["G2", "G3", "G4"])
        XCTAssertEqual(SeriesLabel.names(in: "G12 to G14"), ["G12", "G13", "G14"])
    }

    func testDotFromGermanDictation() {
        // What German dictation made of "Eingänge G1 bis G3".
        XCTAssertEqual(SeriesLabel.names(in: "Eingänge, G.1 bis G3"), ["G1", "G2", "G3"])
        XCTAssertEqual(SeriesLabel.names(in: "G.1 bis G.3"), ["G1", "G2", "G3"])
        XCTAssertEqual(SeriesLabel.names(in: "G. 1 to G. 2"), ["G1", "G2"])
        // A dot at the end of a sentence or in a decimal is not a prefix separator.
        XCTAssertEqual(SeriesLabel.names(in: "Messung G1 bis G2."), ["G1", "G2"])
        XCTAssertEqual(SeriesLabel.names(in: "Spannung 3.3 bis 5"), [])
    }

    /// Everything the owner dictated on 2026-11-30, with what was meant.
    func testOwnersGermanExamples() {
        XCTAssertEqual(SeriesLabel.names(in: "G5 bis sieben"), ["G5", "G6", "G7"])
        XCTAssertEqual(SeriesLabel.names(in: "Aus 3-11"), (3...11).map { "Aus \($0)" })
        XCTAssertEqual(SeriesLabel.names(in: "Ausgänge 3-11"), (3...11).map { "\($0)" })
        XCTAssertEqual(SeriesLabel.names(in: "Eingänge G. Elf bis G.6"), ["G11", "G10", "G9", "G8", "G7", "G6"])
        XCTAssertEqual(SeriesLabel.names(in: "Ausgänge G.7 bis G8"), ["G7", "G8"])
        XCTAssertEqual(
            SeriesLabel.names(in: "Ausgang G. 13, G elf G zwölf und G 23-24"),
            ["G13", "G11", "G12", "G23", "G24"]
        )
        XCTAssertEqual(SeriesLabel.names(in: "From G1 2G3"), ["G1", "G2", "G3"])
    }

    func testBoardNamesAreNotPoints() {
        XCTAssertEqual(SeriesLabel.names(in: "M5StickS3 G1 bis G5"), ["G1", "G2", "G3", "G4", "G5"])
        XCTAssertEqual(SeriesLabel.names(in: "ESP32 G1 bis G4"), ["G1", "G2", "G3", "G4"])
        XCTAssertEqual(SeriesLabel.names(in: "presenter-board G1 bis G3"), ["G1", "G2", "G3"])
        XCTAssertEqual(SeriesLabel.names(in: "STM32F4 Pins 3 und 4"), ["3", "4"])
        XCTAssertEqual(SeriesLabel.names(in: "M5StickS3"), [])
        XCTAssertEqual(SeriesLabel.names(in: "Board M5StickS3"), [])
        XCTAssertEqual(SeriesLabel.names(in: "Roboterschrank E As"), [])
    }

    func testLists() {
        XCTAssertEqual(SeriesLabel.names(in: "G13, 14 und 15"), ["G13", "G14", "G15"])
        XCTAssertEqual(SeriesLabel.names(in: "R1, C3 und L2"), ["R1", "C3", "L2"])
        XCTAssertEqual(SeriesLabel.names(in: "Kanal 1 und 2"), ["1", "2"])
        XCTAssertEqual(SeriesLabel.names(in: "G1 to G3 and G7"), ["G1", "G2", "G3", "G7"])
        XCTAssertEqual(SeriesLabel.names(in: "Kanal 2 bis 4"), ["2", "3", "4"])
        // Ordinary sentences with numbers are not lists.
        XCTAssertEqual(SeriesLabel.names(in: "Messung 2 von 3"), [])
        XCTAssertEqual(SeriesLabel.names(in: "Spannung 3,3 und 5 V"), [])
        XCTAssertEqual(SeriesLabel.names(in: "VCC und GND"), [])
    }

    func testCompactTextReadsBackTheSameNames() {
        let cases: [([String], String)] = [
            (["G1", "G2", "G3", "G4", "G5"], "G1 – G5"),
            (["G13", "G11", "G12", "G23", "G24"], "G13, G11, G12, G23, G24"),
            (["G11", "G10", "G9", "G8", "G7", "G6"], "G11 – G6"),
            ((3...11).map { "Aus \($0)" }, "Aus 3 – Aus 11"),
            (["G1", "G2", "G4", "G5", "G6"], "G1, G2, G4 – G6"),
            (["R1", "C3", "L2"], "R1, C3, L2"),
        ]
        for (names, text) in cases {
            XCTAssertEqual(SeriesLabel.compactText(names), text)
            XCTAssertEqual(SeriesLabel.names(in: text), names, text)
        }
    }

    func testPrefixOnlyOnTheFirstItem() {
        XCTAssertEqual(SeriesLabel.names(in: "G1 to 3"), ["G1", "G2", "G3"])
    }

    func testShortPrefixJoinsItsNumberAndAWordKeepsItsSpace() {
        XCTAssertEqual(SeriesLabel.names(in: "Pin 3 to 5"), ["Pin 3", "Pin 4", "Pin 5"])
        XCTAssertEqual(SeriesLabel.names(in: "G 1 to G 3"), ["G1", "G2", "G3"])
    }

    func testPlainNumbers() {
        XCTAssertEqual(SeriesLabel.names(in: "inputs 3 to 5"), ["3", "4", "5"])
    }

    func testCountingDown() {
        XCTAssertEqual(SeriesLabel.names(in: "G3 to G1"), ["G3", "G2", "G1"])
    }

    func testNumberWords() {
        XCTAssertEqual(SeriesLabel.names(in: "G one to G three"), ["G1", "G2", "G3"])
        XCTAssertEqual(SeriesLabel.names(in: "Eingang eins bis drei"), ["1", "2", "3"])
        // Only whole words count.
        XCTAssertEqual(SeriesLabel.replacingNumberWords(in: "Achtung acht"), "Achtung 8")
    }

    func testNoSeries() {
        XCTAssertEqual(SeriesLabel.names(in: "VCC"), [])
        XCTAssertEqual(SeriesLabel.names(in: "R12"), [])
        XCTAssertEqual(SeriesLabel.names(in: "A1 to B5"), [])
        XCTAssertEqual(SeriesLabel.names(in: "supply between 3.3-5 V"), [])
        XCTAssertEqual(SeriesLabel.names(in: "G1 to G1"), [])
        XCTAssertEqual(SeriesLabel.names(in: "G1 to G500"), [])
        XCTAssertEqual(SeriesLabel.names(in: ""), [])
    }

    func testFirstSeriesWins() {
        XCTAssertEqual(SeriesLabel.names(in: "A1 to B2 then G1 to G2"), ["G1", "G2"])
        // Two ranges joined by "and" make one list.
        XCTAssertEqual(SeriesLabel.names(in: "G1 to G2 and H1 to H3"), ["G1", "G2", "H1", "H2", "H3"])
    }
}

final class MeasurementLogTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func value(_ number: Double, label: RecordedLabel, after seconds: TimeInterval) -> RecordedValue {
        RecordedValue(
            time: start.addingTimeInterval(seconds),
            labelID: label.id,
            mode: .dcVoltage,
            value: number,
            unit: "V",
            text: String(format: "%.3f V", number),
            range: "6 V"
        )
    }

    func testValuesAreNamedAfterTheSeriesInOrder() throws {
        var log = MeasurementLog()
        let label = log.addLabel("inputs G1 to G3", at: start)
        XCTAssertEqual(label.expectedCount, 3)
        let names = [3.30, 3.29, 0.51, 3.31].enumerated().map { index, number in
            log.addValue(value(number, label: label, after: Double(index + 1)))?.provisionalName
        }
        // The fourth value is one too many; it keeps no name.
        XCTAssertEqual(names, ["G1", "G2", "G3", nil])
        XCTAssertEqual(log.sessions.count, 1)
        XCTAssertEqual(log.sessions[0].values(for: label.id).count, 4)
    }

    func testLabelWithoutSeries() throws {
        var log = MeasurementLog()
        let label = log.addLabel("VCC", at: start)
        XCTAssertNil(label.expectedCount)
        XCTAssertNil(log.addValue(value(4.99, label: label, after: 1))?.provisionalName)
    }

    func testNewSessionAfterAPause() {
        var log = MeasurementLog()
        let first = log.addLabel("A", at: start)
        log.addValue(value(1, label: first, after: 60))
        // Within 30 minutes of the last value: same session.
        log.addLabel("B", at: start.addingTimeInterval(60 + 29 * 60))
        XCTAssertEqual(log.sessions.count, 1)
        // More than 30 minutes after the last activity: a new one.
        log.addLabel("C", at: start.addingTimeInterval(60 + 29 * 60 + 31 * 60))
        XCTAssertEqual(log.sessions.count, 2)
        XCTAssertEqual(log.sessions.map { $0.labels.map(\.text) }, [["A", "B"], ["C"]])
    }

    func testDroppingTheSeries() throws {
        var log = MeasurementLog()
        let label = log.addLabel("G1 to G3", at: start)
        log.addValue(value(1, label: label, after: 1))
        let dropped = try XCTUnwrap(log.dropSeries(ofLabel: label.id))
        XCTAssertEqual(dropped.seriesNames, [])
        XCTAssertNil(dropped.expectedCount)
        XCTAssertEqual(dropped.text, "G1 to G3")
        XCTAssertNil(log.sessions[0].values[0].provisionalName)
        XCTAssertNil(log.addValue(value(2, label: label, after: 2))?.provisionalName)
    }

    func testFirstLabelOfASessionNamesTheBoard() {
        var log = MeasurementLog()
        let board = log.addLabel("M5StickS3", at: start)
        let points = log.addLabel("G1 bis G3", at: start.addingTimeInterval(10))
        let more = log.addLabel("VCC", at: start.addingTimeInterval(20))
        XCTAssertTrue(board.isBoard)
        XCTAssertFalse(points.isBoard)
        XCTAssertFalse(more.isBoard)
        XCTAssertEqual(log.sessions[0].board, "M5StickS3")
        XCTAssertEqual(RecordedSession.name("G1", onBoard: log.sessions[0].board), "M5StickS3 G1")

        // A label that names a series is never the board, even as the first one.
        var forgot = MeasurementLog()
        XCTAssertFalse(forgot.addLabel("G1 bis G3", at: start).isBoard)
        XCTAssertNil(forgot.sessions[0].board)
        XCTAssertEqual(RecordedSession.name("G1", onBoard: nil), "G1")

        // Only for that session: after a pause the next first label names the next board.
        let later = log.addLabel("presenter-board", at: start.addingTimeInterval(20 + 31 * 60))
        XCTAssertTrue(later.isBoard)
        XCTAssertEqual(log.sessions.map(\.board), ["M5StickS3", "presenter-board"])
    }

    func testLabelsFromBeforeBoardsStillLoad() throws {
        let old = #"{"id":"3F2504E0-4F89-11D3-9A0C-0305E82C3301","time":800000000,"text":"VCC","seriesNames":[]}"#
        let label = try JSONDecoder().decode(RecordedLabel.self, from: Data(old.utf8))
        XCTAssertFalse(label.isBoard)
        XCTAssertEqual(label.text, "VCC")
    }

    func testRemovingAValue() throws {
        var log = MeasurementLog()
        let label = log.addLabel("G1 to G2", at: start)
        let first = try XCTUnwrap(log.addValue(value(1, label: label, after: 1)))
        XCTAssertTrue(log.removeValue(id: first.id))
        XCTAssertFalse(log.removeValue(id: first.id))
        // Positions count from what is left.
        XCTAssertEqual(log.addValue(value(2, label: label, after: 2))?.provisionalName, "G1")
    }

    func testUnknownLabelAndNonFiniteValuesAreRefused() {
        var log = MeasurementLog()
        let label = log.addLabel("A", at: start)
        let stranger = RecordedLabel(time: start, text: "B")
        XCTAssertNil(log.addValue(value(1, label: stranger, after: 1)))
        XCTAssertNil(log.addValue(value(.infinity, label: label, after: 1)))
        XCTAssertTrue(log.sessions[0].values.isEmpty)
    }

    func testRoundTripThroughJSON() throws {
        var log = MeasurementLog()
        let label = log.addLabel("inputs G1 to G2", at: start, device: "PokitPro")
        log.addValue(value(3.3, label: label, after: 1))
        let data = try JSONEncoder().encode(log)
        let decoded = try JSONDecoder().decode(MeasurementLog.self, from: data)
        XCTAssertEqual(decoded, log)
        XCTAssertEqual(decoded.sessions[0].device, "PokitPro")
        XCTAssertEqual(decoded.sessions[0].labels[0].seriesNames, ["G1", "G2"])
    }

    func testOldSessionsAreDropped() {
        var log = MeasurementLog()
        for index in 0...MeasurementLog.maximumSessions {
            log.addLabel("\(index)", at: start.addingTimeInterval(Double(index) * 3600))
        }
        XCTAssertEqual(log.sessions.count, MeasurementLog.maximumSessions)
        XCTAssertEqual(log.sessions.first?.labels.first?.text, "1")
    }
}

final class StableReadingDetectorTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    /// Feeds readings 250 ms apart (the app's update interval) and returns the indices of
    /// the readings that were found worth saving.
    private func saves(
        _ values: [Double],
        mode: MultimeterMode = .dcVoltage,
        interval: TimeInterval = 0.25,
        detector: inout StableReadingDetector,
        offset: Int = 0
    ) -> [Int] {
        var result: [Int] = []
        for (index, value) in values.enumerated() {
            let time = start.addingTimeInterval(Double(index + offset) * interval)
            let condition: MeterDisplay.Condition = value.isFinite ? .normal : .overload
            if detector.feed(value, mode: mode, condition: condition, at: time) {
                result.append(index)
            }
        }
        return result
    }

    func testSavesASteadyValueOnceAfterASecond() {
        var detector = StableReadingDetector()
        let readings = [3.301, 3.302, 3.300, 3.301, 3.302, 3.301, 3.300, 3.301, 3.302, 3.301]
        // Readings 0 to 4 span one second.
        XCTAssertEqual(saves(readings, detector: &detector), [4])
    }

    func testNoisyReadingsAreNotSaved() {
        var detector = StableReadingDetector()
        let readings = [3.30, 3.45, 3.20, 3.50, 3.10, 3.40, 3.25, 3.55]
        XCTAssertEqual(saves(readings, detector: &detector), [])
    }

    func testLiftingTheProbesAllowsTheNextSave() {
        var detector = StableReadingDetector()
        let pin = Array(repeating: 3.30, count: 6)
        let lifted = Array(repeating: 0.002, count: 4)
        // The same voltage on the next pin is saved again because the probes were lifted
        // in between. Readings near 0 V are never saved.
        XCTAssertEqual(saves(pin + lifted + pin, detector: &detector), [4, 14])
    }

    func testMovingToAClearlyDifferentValueAllowsTheNextSave() {
        var detector = StableReadingDetector()
        let readings = Array(repeating: 3.30, count: 6) + Array(repeating: 5.00, count: 6)
        XCTAssertEqual(saves(readings, detector: &detector), [4, 10])
    }

    func testSmallDriftAfterASaveDoesNotSaveAgain() {
        var detector = StableReadingDetector()
        let readings = Array(repeating: 3.300, count: 6) + Array(repeating: 3.320, count: 8)
        XCTAssertEqual(saves(readings, detector: &detector), [4])
    }

    func testOverloadCountsAsLiftedProbes() {
        var detector = StableReadingDetector()
        let resistor = Array(repeating: 1_000.0, count: 6)
        let open = Array(repeating: Double.infinity, count: 3)
        XCTAssertEqual(saves(resistor + open + resistor, mode: .resistance, detector: &detector), [4, 13])
    }

    func testFasterUpdatesStillNeedASecond() {
        var detector = StableReadingDetector()
        let readings = Array(repeating: 12.0, count: 15)
        // 100 ms apart, as in continuity mode: reading 10 is the first one a second later.
        XCTAssertEqual(saves(readings, mode: .resistance, interval: 0.1, detector: &detector), [10])
    }

    func testOpenContinuityIsNotSaved() {
        var detector = StableReadingDetector()
        let time = start
        for step in 0..<10 {
            XCTAssertFalse(detector.feed(
                5_000, mode: .continuity, condition: .normal, hasContinuity: false,
                at: time.addingTimeInterval(Double(step) * 0.1)
            ))
        }
    }

    func testSavingByHandWaitsForTheReadingToMove() {
        var detector = StableReadingDetector()
        detector.markSaved(3.30, mode: .dcVoltage)
        let readings = Array(repeating: 3.30, count: 6) + Array(repeating: 0.0, count: 2) + Array(repeating: 3.30, count: 6)
        XCTAssertEqual(saves(readings, detector: &detector), [12])
    }

    func testChangingTheModeStartsOver() {
        var detector = StableReadingDetector()
        XCTAssertEqual(saves(Array(repeating: 3.30, count: 6), detector: &detector), [4])
        // Same number in another mode: a new measurement.
        XCTAssertEqual(saves(Array(repeating: 3.30, count: 6), mode: .acVoltage, detector: &detector, offset: 6), [4])
    }

    func testContactRules() {
        XCTAssertFalse(CaptureRules.isContact(value: 0.004, mode: .dcVoltage, condition: .normal))
        XCTAssertTrue(CaptureRules.isContact(value: -0.5, mode: .dcVoltage, condition: .normal))
        XCTAssertFalse(CaptureRules.isContact(value: 3.3, mode: .dcVoltage, condition: .error))
        XCTAssertFalse(CaptureRules.isContact(value: 20e6, mode: .resistance, condition: .normal))
        XCTAssertTrue(CaptureRules.isContact(value: 23.5, mode: .temperature, condition: .normal))
        XCTAssertTrue(CaptureRules.isContact(value: 0.4, mode: .continuity, condition: .normal, hasContinuity: true))
    }
}
