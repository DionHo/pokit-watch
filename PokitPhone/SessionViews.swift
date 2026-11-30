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
                                    title: store.log.title(of: session.id),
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
                                    ValueRow(value: value, name: store.log.name(of: value, in: sessionID))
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
                            LabelHeader(label: label) {
                                draft = suggestedNames(for: label)
                                editing = .label(label.id)
                            }
                        }
                    }
                    Section {
                    } footer: {
                        Text("Grey names are the watch's guesses. Tap a value to name it, swipe it to remove it. “Name values” names all values of a label at once.")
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
        if let title = store.log.title(of: session.id) {
            return Text(verbatim: title)
        }
        return Text(session.start ?? Date(), format: .dateTime.day().month().hour().minute())
    }

    /// "G1 to G5" for a label that names a series, otherwise the label as dictated.
    private func suggestedNames(for label: RecordedLabel) -> String {
        if let first = label.seriesNames.first, let last = label.seriesNames.last {
            return "\(first) – \(last)"
        }
        return label.text
    }

    private var alertTitle: LocalizedStringKey {
        switch editing {
        case .session: return "Rename session"
        case .label: return "Name values"
        case .value, nil: return "Name value"
        }
    }

    private var alertMessage: LocalizedStringKey {
        switch editing {
        case .session: return "Leave empty to show the date."
        case .label: return "Names for the values in order, e.g. “G1 to G5”. A single name is given to every value."
        case .value, nil: return "Leave empty to use the watch's guess."
        }
    }

    private func commit() {
        switch editing {
        case .session:
            store.renameSession(sessionID, to: draft)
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

private struct LabelHeader: View {
    let label: RecordedLabel
    let nameValues: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                // Exactly as dictated; the names below are what was made of it.
                Text(verbatim: label.text)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                HStack(spacing: 4) {
                    Text(label.time, format: .dateTime.hour().minute().second())
                    if let first = label.seriesNames.first, let last = label.seriesNames.last {
                        Text(verbatim: "· \(first)…\(last)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Name values", action: nameValues)
                .font(.caption)
                .buttonStyle(.borderless)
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
