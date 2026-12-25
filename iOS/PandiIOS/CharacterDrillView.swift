import PandiCore
import SwiftUI
import UIKit

/// Settings and progress for character notifications and hourly quizzes.
struct CharacterDrillView: View {
    @ObservedObject var drill: CharacterDrillController
    @ObservedObject var sync: ProgressSyncCenter
    @State private var confirmingReset = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Character notifications", isOn: binding(\.isEnabled))
                    if drill.settings.isEnabled && drill.permission == .denied {
                        Label("Notifications are turned off for Pandi.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                        Button("Open Notification Settings") {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                    }
                } footer: {
                    Text("Pandi shows a character you are learning at a regular interval, then quizzes you. Notifications are planned on this iPhone; nothing is sent anywhere.")
                }

                Section("Schedule") {
                    Picker("Show a character every", selection: showIntervalBinding) {
                        ForEach(CharacterDrillSettings.showIntervalChoices, id: \.self) { Text("\($0) minutes").tag($0) }
                    }
                    Toggle("Quizzes", isOn: binding(\.quizzesEnabled))
                    if drill.settings.quizzesEnabled {
                        Picker("Quiz every", selection: binding(\.quizIntervalMinutes)) {
                            ForEach(drill.settings.validQuizIntervalChoices, id: \.self) { Text(Self.intervalLabel($0)).tag($0) }
                        }
                    }
                    Picker("From", selection: binding(\.activeStartHour)) {
                        ForEach(0..<24, id: \.self) { Text(Self.hourLabel($0)).tag($0) }
                    }
                    Picker("Until", selection: binding(\.activeEndHour)) {
                        ForEach(1...24, id: \.self) { Text(Self.hourLabel($0)).tag($0) }
                    }
                }

                Section {
                    Picker("New characters per day", selection: binding(\.newCharactersPerDay)) {
                        ForEach(CharacterDrillSettings.newCharactersPerDayChoices, id: \.self) { Text("\($0)").tag($0) }
                    }
                    Picker("Skip the most common", selection: binding(\.skipMostCommon)) {
                        ForEach(CharacterDrillSettings.skipMostCommonChoices, id: \.self) { count in
                            Text(count == 0 ? "None" : "\(count) characters").tag(count)
                        }
                    }
                } header: {
                    Text("Characters")
                } footer: {
                    Text("Characters from your saved words come first, then common characters in frequency order. Tap “I know this” on a notification to skip a character. Three correct answers in a row retire it.")
                }

                Section("Progress") {
                    LabeledContent("Learning", value: "\(drill.state.learningCount)")
                    LabeledContent("Known or mastered", value: "\(drill.state.masteredCount)")
                    if let next = drill.state.nextFireDate {
                        LabeledContent("Next notification", value: next.formatted(date: .omitted, time: .shortened))
                    }
                    Button("Send a quiz now") { Task { await drill.sendQuizNow() } }
                        .disabled(drill.permission != .allowed)
                    Button("Reset progress", role: .destructive) { confirmingReset = true }
                }

                Section {
                    NavigationLink {
                        ProgressSyncView(sync: sync)
                    } label: {
                        LabeledContent("Sync with other devices", value: syncSummary)
                    }
                }

                Section("Answering a quiz") {
                    Text("Touch and hold the quiz notification (or swipe it down on the Lock Screen), tap Answer, and type the English meaning. Pandi replies with a notification saying whether you were right. Small typos and any listed meaning count.")
                        .font(.footnote)
                }
            }
            .navigationTitle("Characters")
            .confirmationDialog("Reset character progress?", isPresented: $confirmingReset, titleVisibility: .visible) {
                Button("Reset progress", role: .destructive) { drill.resetProgress() }
            } message: {
                Text("Pandi forgets which characters you have seen, answered, or marked as known.")
            }
            .task { drill.refresh() }
        }
    }

    private var syncSummary: String {
        guard sync.isEnabled else { return "Off" }
        if !sync.connectedPeers.isEmpty { return "Connected" }
        return sync.peers.isEmpty ? "Not paired" : "On"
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

    static func intervalLabel(_ minutes: Int) -> String {
        minutes % 60 == 0 ? (minutes == 60 ? "hour" : "\(minutes / 60) hours") : "\(minutes) minutes"
    }

    static func hourLabel(_ hour: Int) -> String {
        let components = DateComponents(hour: hour % 24)
        guard let date = Calendar.current.date(from: components) else { return "\(hour):00" }
        let label = date.formatted(date: .omitted, time: .shortened)
        return hour == 24 ? "\(label) (midnight)" : label
    }
}
