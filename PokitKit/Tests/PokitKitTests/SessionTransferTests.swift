import XCTest
@testable import PokitKit

final class SessionTransferTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func session(labels: [String], at offset: TimeInterval = 0) -> RecordedSession {
        var log = MeasurementLog()
        for (index, text) in labels.enumerated() {
            let label = log.addLabel(text, at: start.addingTimeInterval(offset + Double(index)), device: "PokitPro")
            log.addValue(RecordedValue(
                time: start.addingTimeInterval(offset + Double(index) + 0.5), labelID: label.id,
                mode: .dcVoltage, value: 3.3, unit: "V", text: "3.300 V", range: "10 V"
            ))
        }
        return log.sessions[0]
    }

    func testUserInfoRoundTrip() throws {
        let original = session(labels: ["inputs G1 2G5", "VCC"])
        let data = try SessionTransfer.encode(original)
        let info = SessionTransfer.userInfo(for: original, data: data)
        XCTAssertEqual(SessionTransfer.sessionID(in: info), original.id)
        XCTAssertEqual(SessionTransfer.session(fromUserInfo: info), original)
        // Only property-list types travel through WatchConnectivity.
        XCTAssertTrue(info.values.allSatisfy { $0 is String || $0 is Int || $0 is Data })
    }

    func testFileMetadataNamesTheSession() throws {
        let original = session(labels: ["A"])
        let metadata = SessionTransfer.metadata(for: original)
        XCTAssertEqual(SessionTransfer.sessionID(in: metadata), original.id)
        XCTAssertNil(SessionTransfer.session(fromUserInfo: metadata))
        let data = try SessionTransfer.encode(original)
        XCTAssertEqual(SessionTransfer.decode(data), original)
    }

    func testOtherDictionariesAreIgnored() {
        XCTAssertNil(SessionTransfer.session(fromUserInfo: [:]))
        XCTAssertNil(SessionTransfer.session(fromUserInfo: ["kind": "other", "session": Data()]))
        XCTAssertNil(SessionTransfer.session(fromUserInfo: ["kind": "session", "session": Data("x".utf8)]))
        XCTAssertNil(SessionTransfer.sessionID(in: ["kind": "session", "sessionID": "not a uuid"]))
    }

    func testTypicalSessionFitsIntoUserInfo() throws {
        var log = MeasurementLog()
        let label = log.addLabel("inputs G1 to G5", at: start)
        for index in 0..<100 {
            log.addValue(RecordedValue(
                time: start.addingTimeInterval(Double(index)), labelID: label.id, mode: .dcVoltage,
                value: 3.3, unit: "V", text: "3.300 V", range: "10 V"
            ))
        }
        let data = try SessionTransfer.encode(log.sessions[0])
        XCTAssertLessThan(data.count, SessionTransfer.maximumUserInfoSize)
    }

    func testReceivedLogReplacesAndSortsAgain() {
        var received = ReceivedLog()
        let later = session(labels: ["later"], at: 3600)
        var earlier = session(labels: ["earlier"])
        received.upsert(later)
        received.upsert(earlier)
        XCTAssertEqual(received.sessions.map(\.id), [earlier.id, later.id])

        // The watch sends the session again after every change; the newer copy wins.
        earlier.labels.append(RecordedLabel(time: start.addingTimeInterval(10), text: "more"))
        received.upsert(earlier)
        XCTAssertEqual(received.sessions.count, 2)
        XCTAssertEqual(received.session(id: earlier.id)?.labels.count, 2)
    }
}
