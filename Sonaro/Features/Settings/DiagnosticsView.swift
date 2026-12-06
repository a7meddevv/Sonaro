import SwiftUI
import UIKit

/// Shows the local record of recording commands (`RecordingDiagnostics`), so a failed widget or
/// control tap can be traced on this iPhone. Holds no audio, names or keys; nothing is sent anywhere.
/// Copy puts plain text on the clipboard only when the person taps it.
struct DiagnosticsView: View {
    @State private var events: [RecordingDiagnostics.Event] = []
    @State private var confirmingClear = false
    @State private var copied = false

    var body: some View {
        List {
            Section {
                if events.isEmpty {
                    Text("No commands recorded yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(events.reversed()) { event in
                        DiagnosticsRow(event: event)
                    }
                }
            } footer: {
                Text("Steps of recent recording commands from widgets, controls, shortcuts and the app. Contains no audio, names or keys and never leaves this iPhone.")
            }
        }
        .navigationTitle("Diagnostics")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    UIPasteboard.general.string = RecordingDiagnostics.report(events)
                    copied = true
                } label: {
                    Label(copied ? LocalizedStringKey("Copied") : LocalizedStringKey("Copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .disabled(events.isEmpty)
                .accessibilityIdentifier("diagnostics-copy")
                Button(role: .destructive) {
                    confirmingClear = true
                } label: {
                    Label("Clear", systemImage: "trash")
                }
                .disabled(events.isEmpty)
            }
        }
        .confirmationDialog("Clear diagnostics?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) {
                RecordingDiagnostics.clear()
                events = []
            }
        }
        .task { events = RecordingDiagnostics.events() }
        .refreshable { events = RecordingDiagnostics.events() }
    }
}

private struct DiagnosticsRow: View {
    var event: RecordingDiagnostics.Event

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: event.stage.rawValue)
                    .font(.subheadline.weight(.semibold).monospaced())
                    .foregroundStyle(event.stage.isProblem ? Theme.record : .primary)
                Spacer(minLength: 8)
                Text(event.date, format: .dateTime.hour().minute().second())
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(verbatim: [event.command, event.process, event.appState, event.code]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
        }
        // Technical identifiers: always left to right, also in Arabic.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .combine)
    }
}

extension RecordingDiagnostics.Stage {
    var isProblem: Bool {
        switch self {
        case .ranInWidgetExtension, .microphoneNotDetermined, .microphoneDenied, .liveActivitiesOff,
             .liveActivityFailed, .audioSessionFailed, .keyUnavailable, .noInput, .engineFailed,
             .storageFailed, .noSamples, .stoppedWithoutLiveActivity, .failed:
            true
        default:
            false
        }
    }
}
