import AppKit
import PandiCore
import SwiftUI

/// Settings tab for character notifications and quizzes answered by
/// replying to a notification.
struct CharacterDrillSettingsView: View {
    @ObservedObject var drill: CharacterDrillController
    let sync: ProgressSyncCenter?
    @State private var confirmingReset = false

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
                label("Notifications:")
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Show characters to learn", isOn: binding(\.isEnabled))
                    if drill.settings.isEnabled && drill.permission == .denied {
                        note("Notifications are turned off for Pandi.").foregroundStyle(.orange)
                        Button("Open Notification Settings…") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                    note("Pandi shows a character at a regular interval and quizzes you on the ones you have seen. Hover over a quiz and click Answer, or set Pandi's alert style to Alerts in System Settings so quizzes stay on screen.")
                }
            }
            divider()
            GridRow {
                label("Schedule:")
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Show a character every", selection: showIntervalBinding) {
                        ForEach(CharacterDrillSettings.showIntervalChoices, id: \.self) { Text("\($0) minutes").tag($0) }
                    }
                    .frame(maxWidth: 320)
                    HStack {
                        Toggle("Quiz every", isOn: binding(\.quizzesEnabled))
                        Picker("Quiz every", selection: binding(\.quizIntervalMinutes)) {
                            ForEach(drill.settings.validQuizIntervalChoices, id: \.self) { Text(Self.intervalLabel($0)).tag($0) }
                        }
                        .labelsHidden()
                        .frame(width: 130)
                        .disabled(!drill.settings.quizzesEnabled)
                    }
                    HStack {
                        Picker("From", selection: binding(\.activeStartHour)) {
                            ForEach(0..<24, id: \.self) { Text(Self.hourLabel($0)).tag($0) }
                        }
                        .frame(width: 150)
                        Picker("until", selection: binding(\.activeEndHour)) {
                            ForEach(1...24, id: \.self) { Text(Self.hourLabel($0)).tag($0) }
                        }
                        .frame(width: 150)
                    }
                }
            }
            divider()
            GridRow {
                label("Characters:")
                VStack(alignment: .leading, spacing: 8) {
                    Picker("New characters per day", selection: binding(\.newCharactersPerDay)) {
                        ForEach(CharacterDrillSettings.newCharactersPerDayChoices, id: \.self) { Text("\($0)").tag($0) }
                    }
                    .frame(maxWidth: 260)
                    Picker("Skip the most common", selection: binding(\.skipMostCommon)) {
                        ForEach(CharacterDrillSettings.skipMostCommonChoices, id: \.self) { count in
                            Text(count == 0 ? "None" : "\(count) characters").tag(count)
                        }
                    }
                    .frame(maxWidth: 300)
                    note("Common characters come in frequency order. Click “I know this” on a notification to skip one; three correct answers in a row retire it.")
                }
            }
            if let sync {
                divider()
                GridRow {
                    label("Sync:")
                    ProgressSyncSettingsView(sync: sync)
                }
            }
            divider()
            GridRow {
                label("Progress:")
                VStack(alignment: .leading, spacing: 8) {
                    Text("Learning \(drill.state.learningCount) · Known or mastered \(drill.state.masteredCount)")
                    if let next = drill.state.nextFireDate {
                        note("Next notification at \(next.formatted(date: .omitted, time: .shortened)).")
                    }
                    HStack {
                        Button("Send a Quiz Now") { Task { await drill.sendQuizNow() } }
                            .disabled(drill.permission != .allowed)
                        Button("Reset Progress…") { confirmingReset = true }
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 600)
        .task { drill.refresh() }
        .confirmationDialog("Reset character progress?", isPresented: $confirmingReset) {
            Button("Reset Progress", role: .destructive) { drill.resetProgress() }
        } message: {
            Text("Pandi forgets which characters you have seen, answered, or marked as known.")
        }
    }

    private var showIntervalBinding: Binding<Int> {
        Binding(
            get: { drill.settings.showIntervalMinutes },
            set: { value in
                drill.updateSettings { settings in
                    settings.showIntervalMinutes = value
                    if !settings.validQuizIntervalChoices.contains(settings.quizIntervalMinutes) {
                        settings.quizIntervalMinutes = settings.validQuizIntervalChoices.first ?? settings.effectiveQuizInterval
                    }
                }
            }
        )
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<CharacterDrillSettings, Value>) -> Binding<Value> {
        Binding(
            get: { drill.settings[keyPath: keyPath] },
            set: { value in drill.updateSettings { $0[keyPath: keyPath] = value } }
        )
    }

    private func label(_ text: String) -> some View {
        Text(text).gridColumnAlignment(.trailing)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func divider() -> some View {
        Divider().gridCellUnsizedAxes(.horizontal).padding(.vertical, 4)
    }

    static func intervalLabel(_ minutes: Int) -> String {
        minutes % 60 == 0 ? (minutes == 60 ? "hour" : "\(minutes / 60) hours") : "\(minutes) minutes"
    }

    static func hourLabel(_ hour: Int) -> String {
        guard let date = Calendar.current.date(from: DateComponents(hour: hour % 24)) else { return "\(hour):00" }
        let label = date.formatted(date: .omitted, time: .shortened)
        return hour == 24 ? "\(label) (midnight)" : label
    }
}
