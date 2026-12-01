import PokitKit
import SwiftUI

/// The microphone in the meter screen's top-right corner: a tap opens the system text input
/// (dictation, scribble or keyboard) for a label. Red while values are being saved.
struct LabelButton: View {
    @EnvironmentObject private var pokit: PokitCentral
    @ObservedObject var recorder: Recorder

    var body: some View {
        TextFieldLink(
            prompt: Text("What are you measuring?"),
            label: {
                Image(systemName: recorder.isRecording ? "mic.fill" : "mic")
                    .foregroundStyle(recorder.isRecording ? Color.red : Color.primary)
            },
            onSubmit: { text in
                pokit.beginLabel(text)
            }
        )
        .accessibilityLabel(Text("Dictate a label"))
    }
}

/// The line under the value while saving is on: within a series the name the next value
/// will get (the point to measure next), otherwise the label; and how many values it has.
struct ActiveLabelLine: View {
    let label: RecordedLabel
    let count: Int

    var body: some View {
        HStack(spacing: 3) {
            // A chip for the board label, the microphone for points.
            Image(systemName: label.isBoard ? "cpu" : "mic.fill")
                .foregroundStyle(.red)
            Text(verbatim: headline)
                .lineLimit(1)
            Text(verbatim: countText)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .layoutPriority(1)
        }
    }

    private var headline: String {
        if count < label.seriesNames.count {
            return "→ \(label.seriesNames[count])"
        }
        return label.text
    }

    private var countText: String {
        if let expected = label.expectedCount {
            return "· \(count)/\(expected)"
        }
        return "· \(count)"
    }
}

/// Shown when a label's series is complete ("G1 to G5" has five values): the obvious next
/// step is the next label, so it is one tap away.
struct NextLabelView: View {
    @EnvironmentObject private var pokit: PokitCentral
    @ObservedObject var recorder: Recorder

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.green)
                if let label = recorder.activeLabel {
                    Text(verbatim: label.text)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                }
                Text("All \(recorder.activeValues.count) values saved.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                TextFieldLink(
                    prompt: Text("What are you measuring?"),
                    label: {
                        Label("Next label", systemImage: "mic.fill")
                    },
                    onSubmit: { text in
                        pokit.beginLabel(text)
                    }
                )
                Button("Keep measuring") {
                    recorder.asksForNextLabel = false
                }
                Button("Stop saving", role: .destructive) {
                    recorder.stop()
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// Everything saved on the watch, newest session first.
struct RecordingsView: View {
    @ObservedObject var recorder: Recorder

    var body: some View {
        List {
            if recorder.sessions.isEmpty {
                Text("Nothing saved yet")
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(recorder.sessions.reversed())) { session in
                Section {
                    ForEach(session.labels) { label in
                        LabelRow(label: label, values: session.values(for: label.id), board: session.board)
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 1) {
                        if let start = session.start {
                            Text(start, format: .dateTime.day().month().hour().minute())
                        }
                        if recorder.showsPhoneStatus {
                            if recorder.unsentSessionIDs.contains(session.id) {
                                Label("Not on iPhone yet", systemImage: "clock")
                            } else {
                                Label("On iPhone", systemImage: "iphone")
                            }
                        }
                    }
                }
            }
            Section {
                EmptyView()
            } footer: {
                Text("Tap the microphone on the measuring screen and say what you measure next. Steady readings are saved under it until you leave the app. Press and hold the value to save it at once. The first label of a session names the board; it goes in front of the names.")
            }
        }
        // Short: a longer title scrolls in the top bar.
        .navigationTitle("Saved")
    }
}

private struct LabelRow: View {
    let label: RecordedLabel
    let values: [RecordedValue]
    let board: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                if label.isBoard {
                    Image(systemName: "cpu")
                }
                Text(verbatim: label.text)
            }
            .font(.headline)
            ForEach(values) { value in
                HStack(spacing: 4) {
                    Text(verbatim: value.provisionalName.map { RecordedSession.name($0, onBoard: board) } ?? "–")
                        .foregroundStyle(.secondary)
                    if value.manual {
                        Image(systemName: "hand.tap")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 2)
                    Text(verbatim: value.text)
                        .monospacedDigit()
                }
                .font(.footnote)
            }
        }
    }
}
