import PokitKit
import SwiftUI

/// The iPhone app's main screen: the sessions recorded on the watch, newest first.
struct SessionListView: View {
    @EnvironmentObject private var store: PhoneStore
    @State private var path: [UUID] = []
    @State private var pendingDeletion: UUID?

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if store.sessions.isEmpty {
                    ContentUnavailableView {
                        Label("No measurements yet", systemImage: "applewatch")
                    } description: {
                        Text("On the watch, tap the microphone on the measuring screen and say what you measure. The saved values appear here once the watch has sent them.")
                    }
                } else {
                    List {
                        ForEach(Array(store.sessions.reversed())) { session in
                            NavigationLink(value: session.id) {
                                SessionRow(
                                    session: session,
                                    title: store.log.title(of: session.id) ?? store.log.board(of: session.id),
                                    valueCount: store.log.values(in: session).count
                                )
                            }
                            .swipeActions {
                                // Not a destructive role: that would remove the row before
                                // the deletion is confirmed.
                                Button {
                                    pendingDeletion = session.id
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                                .tint(.red)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Wristmeter")
            .navigationDestination(for: UUID.self) { id in
                SessionDetailView(sessionID: id)
            }
            .toolbar {
                if !store.sessions.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        let file = store.csvFile(for: store.sessions.map(\.id))
                        ShareLink(item: file, preview: SharePreview(file.name)) {
                            Label("Share all as CSV", systemImage: "square.and.arrow.up")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        HostInfoView()
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .accessibilityLabel(Text("About"))
                }
            }
            .confirmationDialog(
                "Delete this session?",
                isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
                titleVisibility: .visible
            ) {
                Button("Delete session", role: .destructive) {
                    if let id = pendingDeletion {
                        store.deleteSession(id)
                    }
                    pendingDeletion = nil
                }
            } message: {
                Text("The values are removed from this iPhone. The watch keeps its own copy.")
            }
        }
        .onAppear {
            // `-PhoneDemo detail` opens the newest session, for simulator screenshots.
            if UserDefaults.standard.string(forKey: PhoneStore.demoArgument) == "detail",
               path.isEmpty, let newest = store.sessions.last {
                path = [newest.id]
            }
        }
    }
}

private struct SessionRow: View {
    let session: RecordedSession
    let title: String?
    let valueCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let title {
                Text(verbatim: title)
                    .font(.headline)
                if let start = session.start {
                    Text(start, format: .dateTime.weekday(.abbreviated).day().month().year().hour().minute())
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else if let start = session.start {
                Text(start, format: .dateTime.weekday(.abbreviated).day().month().year().hour().minute())
                    .font(.headline)
            }
            Text(verbatim: session.labels.map(\.text).joined(separator: " · "))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            HStack(spacing: 4) {
                Text("\(valueCount) values")
                if let device = session.device {
                    Text(verbatim: "· \(device)")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

/// One session: each dictated label as it was said, with the values saved under it. Values
/// can be named and removed, a label's values named at once, the session renamed, shared as
/// CSV or deleted.
struct SessionDetailView: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    let sessionID: UUID

    private enum Editing: Equatable {
        case session
        case board
        case label(UUID)
        case value(UUID)
    }

    @State private var editing: Editing?
    @State private var draft = ""
    @State private var confirmsDeletion = false

    var body: some View {
        Group {
            if let session = store.session(id: sessionID) {
                List {
                    // A board given on the iPhone to a session whose first label is not one.
                    if let board = store.log.board(of: sessionID), !session.labels.contains(where: \.isBoard) {
                        Section {
                        } header: {
                            BoardHeader(board: board, dictated: nil) {
                                draft = board
                                editing = .board
                            }
                        }
                    }
                    ForEach(session.labels) { label in
                        Section {
                            let values = store.log.values(for: label.id, in: session)
                            if values.isEmpty {
                                Text("No values")
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(values) { value in
                                Button {
                                    draft = store.log.name(of: value, in: sessionID)?.text ?? ""
                                    editing = .value(value.id)
                                } label: {
                                    ValueRow(value: value, name: store.log.displayName(of: value, in: sessionID))
                                }
                                .buttonStyle(.plain)
                                .swipeActions {
                                    Button {
                                        store.removeValue(value.id, inSession: sessionID)
                                    } label: {
                                        Label("Remove", systemImage: "trash")
                                    }
                                    .tint(.red)
                                }
                            }
                        } header: {
                            if label.isBoard, let board = store.log.board(of: sessionID) {
                                BoardHeader(board: board, dictated: label.text) {
                                    draft = board
                                    editing = .board
                                }
                            } else {
                                // Also a board label whose board was removed: it is an ordinary
                                // label then.
                                LabelHeader(
                                    label: label,
                                    nameValues: {
                                        draft = suggestedNames(for: label)
                                        editing = .label(label.id)
                                    },
                                    startSession: label.id == session.labels.first?.id ? nil : {
                                        store.startSession(atLabel: label.id)
                                    }
                                )
                            }
                        }
                    }
                    Section {
                    } footer: {
                        Text("Grey names are the watch's guesses. Tap a value to name it, swipe it to remove it. “Name values” names all values of a label at once, the scissors start a new session from that label. The board, the first label of a session, goes in front of every name.")
                    }
                }
                .navigationTitle(title(of: session))
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button {
                                draft = store.log.title(of: sessionID) ?? ""
                                editing = .session
                            } label: {
                                Label("Rename session", systemImage: "pencil")
                            }
                            Button {
                                draft = store.log.board(of: sessionID) ?? ""
                                editing = .board
                            } label: {
                                Label("Name the board", systemImage: "cpu")
                            }
                            if store.log.isCutOff(sessionID) {
                                Button {
                                    store.joinWithPrevious(sessionID)
                                    dismiss()
                                } label: {
                                    Label("Join with previous session", systemImage: "arrow.up.to.line")
                                }
                            }
                            let file = store.csvFile(for: [sessionID])
                            ShareLink(item: file, preview: SharePreview(file.name)) {
                                Label("Share as CSV", systemImage: "square.and.arrow.up")
                            }
                            Button(role: .destructive) {
                                confirmsDeletion = true
                            } label: {
                                Label("Delete session", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel(Text("Options"))
                    }
                }
            } else {
                ContentUnavailableView("Session not found", systemImage: "questionmark.circle")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .alert(alertTitle, isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("Name", text: $draft)
            Button("Save") {
                commit()
            }
            Button("Cancel", role: .cancel) {
                editing = nil
            }
        } message: {
            Text(alertMessage)
        }
        .confirmationDialog("Delete this session?", isPresented: $confirmsDeletion, titleVisibility: .visible) {
            Button("Delete session", role: .destructive) {
                store.deleteSession(sessionID)
                dismiss()
            }
        } message: {
            Text("The values are removed from this iPhone. The watch keeps its own copy.")
        }
    }

    private func title(of session: RecordedSession) -> Text {
        if let title = store.log.title(of: session.id) ?? store.log.board(of: session.id) {
            return Text(verbatim: title)
        }
        return Text(session.start ?? Date(), format: .dateTime.day().month().hour().minute())
    }

    /// The series the watch read into the label ("G1 – G5", "G13, G11, G12"), otherwise the
    /// label as dictated.
    private func suggestedNames(for label: RecordedLabel) -> String {
        label.seriesNames.isEmpty ? label.text : SeriesLabel.compactText(label.seriesNames)
    }

    private var alertTitle: LocalizedStringKey {
        switch editing {
        case .session: return "Rename session"
        case .board: return "Name the board"
        case .label: return "Name values"
        case .value, nil: return "Name value"
        }
    }

    private var alertMessage: LocalizedStringKey {
        switch editing {
        case .session: return "Leave empty to show the date."
        case .board: return "Put in front of every name in this session. Leave empty for no board."
        case .label: return "Names for the values in order, e.g. “G1 to G5”. A single name is given to every value."
        case .value, nil: return "Leave empty to use the watch's guess."
        }
    }

    private func commit() {
        switch editing {
        case .session:
            store.renameSession(sessionID, to: draft)
        case .board:
            store.renameBoard(sessionID, to: draft)
        case .label(let id):
            store.nameValues(ofLabel: id, inSession: sessionID, from: draft)
        case .value(let id):
            store.setName(draft, forValue: id, inSession: sessionID)
        case nil:
            break
        }
        editing = nil
    }
}

/// The first label of a session: the board the points belong to, correctable here.
private struct BoardHeader: View {
    /// As corrected on the iPhone, or as dictated.
    let board: String
    /// The label it was dictated as; `nil` when the board was only given on the iPhone.
    let dictated: String?
    let rename: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Label {
                    Text(verbatim: board)
                } icon: {
                    Image(systemName: "cpu")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                HStack(spacing: 4) {
                    Text("Board")
                    if let dictated, dictated != board {
                        // What was dictated stays visible next to the correction.
                        Text("· dictated: \(dictated)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Change", action: rename)
                .font(.caption)
                .buttonStyle(.borderless)
        }
        .textCase(nil)
    }
}

private struct LabelHeader: View {
    let label: RecordedLabel
    let nameValues: () -> Void
    /// `nil` for the first label of a session, which starts one already.
    let startSession: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                // Exactly as dictated; the names below are what was made of it.
                Text(verbatim: label.text)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                HStack(spacing: 4) {
                    Text(label.time, format: .dateTime.hour().minute().second())
                    if !label.seriesNames.isEmpty {
                        Text(verbatim: "· \(SeriesLabel.compactText(label.seriesNames))")
                            .lineLimit(2)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Name values", action: nameValues)
                .font(.caption)
                .buttonStyle(.borderless)
            if let startSession {
                // A menu, not a button: cutting a session should not happen by a stray tap.
                Menu {
                    Button(action: startSession) {
                        Label("New session from here", systemImage: "scissors")
                    }
                } label: {
                    Image(systemName: "scissors")
                        .font(.caption)
                }
                .accessibilityLabel(Text("New session from here"))
            }
        }
        .textCase(nil)
    }
}

private struct ValueRow: View {
    let value: RecordedValue
    let name: (text: String, confirmed: Bool)?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name?.text ?? "—")
                    .foregroundStyle(name?.confirmed == true ? Color.primary : Color.secondary)
                HStack(spacing: 4) {
                    Text(value.time, format: .dateTime.hour().minute().second())
                    Text(verbatim: value.mode.symbol)
                    if let range = value.range {
                        Text(verbatim: range)
                    }
                    if value.manual {
                        Image(systemName: "hand.tap")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(verbatim: value.text)
                .font(.body.monospacedDigit())
                .foregroundStyle(.primary)
        }
        .contentShape(Rectangle())
    }
}
