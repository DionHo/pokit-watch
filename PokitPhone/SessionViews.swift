import PokitKit
import SwiftUI

/// The iPhone app's main screen: the sessions recorded on the watch, newest first.
struct SessionListView: View {
    @EnvironmentObject private var store: PhoneStore
    @State private var path: [UUID] = []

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
                                SessionRow(session: session)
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
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        HostInfoView()
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .accessibilityLabel(Text("About"))
                }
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

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let start = session.start {
                Text(start, format: .dateTime.weekday(.abbreviated).day().month().year().hour().minute())
                    .font(.headline)
            }
            Text(verbatim: session.labels.map(\.text).joined(separator: " · "))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            HStack(spacing: 4) {
                Text("\(session.values.count) values")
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

/// One session: each dictated label as it was said, with the values saved under it.
struct SessionDetailView: View {
    @EnvironmentObject private var store: PhoneStore
    let sessionID: UUID

    var body: some View {
        Group {
            if let session = store.session(id: sessionID) {
                List {
                    ForEach(session.labels) { label in
                        Section {
                            let values = session.values(for: label.id)
                            if values.isEmpty {
                                Text("No values")
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(values) { value in
                                ValueRow(value: value)
                            }
                        } header: {
                            LabelHeader(label: label)
                        }
                    }
                }
                .navigationTitle(Text(session.start ?? Date(), format: .dateTime.day().month().hour().minute()))
            } else {
                ContentUnavailableView("Session not found", systemImage: "questionmark.circle")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LabelHeader: View {
    let label: RecordedLabel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Exactly as dictated; naming the values properly is done further down.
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
        .textCase(nil)
    }
}

private struct ValueRow: View {
    let value: RecordedValue

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: value.provisionalName ?? "—")
                    .foregroundStyle(value.provisionalName == nil ? Color.secondary : Color.primary)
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
        }
    }
}
