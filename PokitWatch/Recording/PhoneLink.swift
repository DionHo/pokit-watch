import Foundation
import PokitKit
import WatchConnectivity

/// Sends recorded sessions to the iPhone app over WatchConnectivity.
///
/// WatchConnectivity queues transfers and delivers them when it can, also while the iPhone
/// app is not running; the app gets them when it starts. A session is sent again after every
/// change, and a transfer still waiting for the same session is cancelled first, so only the
/// newest copy travels. Sessions not confirmed as delivered are remembered and sent again the
/// next time the app starts.
final class PhoneLink: NSObject, WCSessionDelegate {
    /// Called on the main queue whenever the set of sessions not yet on the iPhone changes.
    var onUnsentChange: ((Set<UUID>) -> Void)?
    /// Supplies the sessions to send after activation.
    var sessionsProvider: () -> [RecordedSession] = { [] }

    private(set) var unsent: Set<UUID> {
        didSet {
            guard unsent != oldValue else { return }
            defaults.set(unsent.map(\.uuidString), forKey: Keys.unsent)
            onUnsentChange?(unsent)
        }
    }

    private let defaults = UserDefaults.standard
    /// Files written for large sessions, deleted once their transfer has finished.
    private var pendingFiles: [URL] = []

    private enum Keys {
        static let unsent = "phone.unsent"
    }

    /// - Parameter existingSessions: everything recorded so far. On the first start with
    ///   this feature none of it has been sent yet.
    init(existingSessions: [RecordedSession]) {
        if let stored = UserDefaults.standard.stringArray(forKey: Keys.unsent) {
            unsent = Set(stored.compactMap(UUID.init(uuidString:)))
        } else {
            unsent = Set(existingSessions.map(\.id))
            UserDefaults.standard.set(unsent.map(\.uuidString), forKey: Keys.unsent)
        }
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// A session was created or changed: send its current state.
    func sessionChanged(_ session: RecordedSession) {
        unsent.insert(session.id)
        send(session)
    }

    // MARK: Sending

    private var isReady: Bool {
        WCSession.isSupported() && WCSession.default.activationState == .activated
    }

    private func sendUnsent() {
        let sessions = sessionsProvider()
        // Sessions that no longer exist on the watch (dropped as too old) cannot be sent.
        unsent = unsent.filter { id in sessions.contains { $0.id == id } }
        for session in sessions where unsent.contains(session.id) && !hasOutstandingTransfer(for: session.id) {
            send(session)
        }
    }

    private func send(_ session: RecordedSession) {
        guard isReady, let data = try? SessionTransfer.encode(session) else { return }
        cancelOutstandingTransfers(for: session.id)
        if data.count <= SessionTransfer.maximumUserInfoSize {
            WCSession.default.transferUserInfo(SessionTransfer.userInfo(for: session, data: data))
        } else {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("session-\(session.id.uuidString)-\(UUID().uuidString).json")
            guard (try? data.write(to: url, options: .atomic)) != nil else { return }
            pendingFiles.append(url)
            WCSession.default.transferFile(url, metadata: SessionTransfer.metadata(for: session))
        }
    }

    private func cancelOutstandingTransfers(for id: UUID) {
        for transfer in WCSession.default.outstandingUserInfoTransfers
            where SessionTransfer.sessionID(in: transfer.userInfo) == id {
            transfer.cancel()
        }
        for transfer in WCSession.default.outstandingFileTransfers
            where SessionTransfer.sessionID(in: transfer.file.metadata ?? [:]) == id {
            transfer.cancel()
        }
    }

    private func hasOutstandingTransfer(for id: UUID) -> Bool {
        WCSession.default.outstandingUserInfoTransfers.contains { SessionTransfer.sessionID(in: $0.userInfo) == id }
            || WCSession.default.outstandingFileTransfers.contains {
                SessionTransfer.sessionID(in: $0.file.metadata ?? [:]) == id
            }
    }

    /// A transfer for `id` reached the iPhone. Unless a newer copy is still on its way, the
    /// session is now there as it is.
    private func delivered(_ id: UUID?) {
        guard let id, !hasOutstandingTransfer(for: id) else { return }
        unsent.remove(id)
    }

    // MARK: WCSessionDelegate (called on a background queue)

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard activationState == .activated else { return }
        DispatchQueue.main.async { [weak self] in
            self?.sendUnsent()
        }
    }

    func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
        let id = SessionTransfer.sessionID(in: userInfoTransfer.userInfo)
        DispatchQueue.main.async { [weak self] in
            if error == nil {
                self?.delivered(id)
            }
        }
    }

    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        let id = SessionTransfer.sessionID(in: fileTransfer.file.metadata ?? [:])
        let url = fileTransfer.file.fileURL
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let index = self.pendingFiles.firstIndex(where: { $0.lastPathComponent == url.lastPathComponent }) {
                try? FileManager.default.removeItem(at: self.pendingFiles.remove(at: index))
            }
            if error == nil {
                self.delivered(id)
            }
        }
    }
}
