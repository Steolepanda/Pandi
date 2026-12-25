import PandiCore
import SwiftUI
import UniformTypeIdentifiers

struct PandiRootView: View {
    @ObservedObject var store: IOSAppStore
    let drill: CharacterDrillController
    let sync: ProgressSyncCenter
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            KeyboardPlaygroundView(store: store)
                .tabItem { Label("Type", systemImage: "keyboard") }
            VocabularyReviewView(store: store)
                .tabItem { Label("Review", systemImage: "text.book.closed") }
            CharacterDrillView(drill: drill, sync: sync)
                .tabItem { Label("Characters", systemImage: "bell.badge") }
            LearningSettingsView(store: store)
                .tabItem { Label("Settings", systemImage: "slider.horizontal.3") }
            PrivacyAndStatusView(store: store)
                .tabItem { Label("Privacy", systemImage: "hand.raised") }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                store.refreshSharedState()
                drill.refresh()
            }
            sync.update(active: phase == .active)
        }
        .alert("Pandi", isPresented: Binding(
            get: { store.statusMessage != nil },
            set: { if !$0 { store.statusMessage = nil } }
        )) {
            Button("OK", role: .cancel) { store.statusMessage = nil }
        } message: {
            Text(store.statusMessage ?? "")
        }
    }
}

private struct KeyboardPlaygroundView: View {
    @ObservedObject var store: IOSAppStore
    @State private var text = "我很喜欢吃ice cream"
    @State private var showInstallSteps = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Try Learn While Typing") {
                    TextEditor(text: $text)
                        .frame(minHeight: 110)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityLabel("Pandi keyboard playground")
                    Text("Switch to the Pandi keyboard, type English in a Chinese sentence, then use Learn & Replace to change only that phrase.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("Restore ice cream example") { text = "我很喜欢吃ice cream" }
                }

                Section("Keyboard setup") {
                    Label("Current module: \(store.activeModule.name)", systemImage: "books.vertical")
                    Button("How to enable Pandi Keyboard", systemImage: "keyboard.badge.ellipsis") {
                        showInstallSteps = true
                    }
                }

                Section("Offline examples") {
                    example("我想喝coffee", chinese: "咖啡 · kā fēi")
                    example("我想喝iced coffee", chinese: "冰咖啡 · bīng kā fēi")
                    example("我喜欢吃chocolate", chinese: "巧克力 · qiǎo kè lì")
                    example("我昨天went to海边", chinese: "去了 · qù le")
                }
            }
            .navigationTitle("Pandi")
            .sheet(isPresented: $showInstallSteps) {
                KeyboardInstallInstructions()
            }
        }
    }

    private func example(_ input: String, chinese: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(input).font(.body)
            Text(chinese).font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct KeyboardInstallInstructions: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Install") {
                    step("Open iPhone or iPad Settings.")
                    step("Go to General → Keyboard → Keyboards.")
                    step("Tap Add New Keyboard… and choose Pandi.")
                    step("In any text field, hold the globe key and select Pandi.")
                }
                Section("Full Access") {
                    Text("Full Access is optional. Pandi types and looks up bundled vocabulary without it. With Share progress enabled, the keyboard can read the app's shared settings and modules; turn on Allow Full Access in iOS Settings → General → Keyboard → Keyboards → Pandi if you also want keyboard learning events written back to the app. Pandi does not use Full Access for networking or to collect surrounding text.")
                        .font(.callout)
                }
            }
            .navigationTitle("Enable Pandi Keyboard")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func step(_ text: String) -> some View {
        Label(text, systemImage: "circle")
            .labelStyle(.titleAndIcon)
            .font(.body)
            .padding(.vertical, 4)
    }
}

private struct VocabularyReviewView: View {
    @ObservedObject var store: IOSAppStore
    @State private var showAnswer = false
    @State private var chineseToEnglish = false
    @State private var index = 0

    private var queue: [SavedVocabulary] { store.ledger.reviewQueue }
    private var current: SavedVocabulary? { queue.isEmpty ? nil : queue[index % queue.count] }

    var body: some View {
        NavigationStack {
            Group {
                if let item = current {
                    VStack(spacing: 20) {
                        Picker("Recall direction", selection: $chineseToEnglish) {
                            Text("Chinese → English").tag(true)
                            Text("English → Chinese").tag(false)
                        }
                        .pickerStyle(.segmented)

                        VStack(spacing: 12) {
                            Text(chineseToEnglish ? item.chinese : item.originalText)
                                .font(.largeTitle.weight(.semibold))
                                .multilineTextAlignment(.center)
                                .accessibilityAddTraits(.isHeader)
                            if showAnswer {
                                Text(chineseToEnglish ? item.meaning : item.chinese)
                                    .font(.title2)
                                    .multilineTextAlignment(.center)
                                if !chineseToEnglish, !item.pinyin.isEmpty {
                                    Text(item.pinyin).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 180)
                        .padding()
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))

                        if showAnswer {
                            HStack {
                                Button("Need more practice") { review(item, correctly: false) }
                                    .buttonStyle(.bordered)
                                Button("I recalled it") { review(item, correctly: true) }
                                    .buttonStyle(.borderedProminent)
                            }
                        } else {
                            Button("Reveal answer") { showAnswer = true }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding()
                } else {
                    ContentUnavailableView(
                        "No saved vocabulary yet",
                        systemImage: "text.book.closed",
                        description: Text("Use Save on a keyboard suggestion, or enable optional progress sharing to review words saved by the keyboard.")
                    )
                }
            }
            .navigationTitle("Review")
        }
    }

    private func review(_ item: SavedVocabulary, correctly: Bool) {
        store.review(item, correctly: correctly)
        showAnswer = false
        if !queue.isEmpty { index = (index + 1) % queue.count }
    }
}

private struct LearningSettingsView: View {
    @ObservedObject var store: IOSAppStore
    @State private var importingModule = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Learning") {
                    Picker("Mode", selection: binding(\.mode)) {
                        Text("Assist").tag(LearningMode.assist)
                        Text("Challenge").tag(LearningMode.challenge)
                        Text("Adaptive").tag(LearningMode.adaptive)
                    }
                    Text(modeDescription).font(.footnote).foregroundStyle(.secondary)
                    Picker("Source language", selection: binding(\.sourceLanguage)) {
                        Text("English").tag("en")
                        Text("French · prepared").tag("fr")
                    }
                    LabeledContent("Target language", value: "Simplified Chinese")
                    Toggle("Show Pinyin", isOn: binding(\.showsPinyin))
                    Toggle("Suggest vocabulary automatically", isOn: binding(\.automaticSuggestions))
                    VStack(alignment: .leading) {
                        Text("Minimum confidence: \(store.settings.minimumSuggestionConfidence, format: .percent.precision(.fractionLength(0)))")
                        Slider(value: binding(\.minimumSuggestionConfidence), in: 0.55...0.99, step: 0.01)
                    }
                }

                Section("Topic module") {
                    Picker("Active module", selection: binding(\.activeModuleID)) {
                        ForEach(store.modules) { module in
                            Text("\(module.icon) \(module.name)").tag(module.id.rawValue)
                        }
                    }
                    Button("Import .pandi-module…") { importingModule = true }
                    Text("Imported modules are validated against the existing data-only module format.")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                Section("Vocabulary") {
                    Toggle("Save accepted suggestions automatically", isOn: binding(\.autoSaveAcceptedSuggestions))
                    Text("Accepting a replacement is not recorded as proof that you know the word.")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                Section("Optional app sharing") {
                    Toggle("Share progress with Pandi Keyboard", isOn: binding(\.shareWithKeyboard))
                    Text("Pandi prepares a local App Group file. The keyboard can read shared settings and modules without Full Access; writing keyboard learning progress back to the app requires Allow Full Access in iOS Settings. Full Access is never needed for typing, phrase lookup, or replacement.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .fileImporter(isPresented: $importingModule, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
                switch result {
                case let .success(urls):
                    guard let url = urls.first else { return }
                    do { try store.importModule(from: url) }
                    catch { store.statusMessage = error.localizedDescription }
                case let .failure(error):
                    store.statusMessage = "Module import failed: \(error.localizedDescription)"
                }
            }
        }
    }

    private var modeDescription: String {
        switch store.settings.mode {
        case .assist: "Shows Chinese and Pinyin right away."
        case .challenge: "Hides the answer for words you have already encountered."
        case .adaptive: "Uses the local review history to decide when to hide a familiar answer."
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<KeyboardLearningSettings, Value>) -> Binding<Value> {
        Binding(
            get: { store.settings[keyPath: keyPath] },
            set: { value in store.updateSettings { $0[keyPath: keyPath] = value } }
        )
    }
}

private struct PrivacyAndStatusView: View {
    @ObservedObject var store: IOSAppStore

    var body: some View {
        NavigationStack {
            List {
                Section("Keyboard status") {
                    LabeledContent("Active module", value: store.activeModule.name)
                    LabeledContent("Offline dictionary", value: "Ready")
                    LabeledContent("Full Access", value: store.settings.shareWithKeyboard ? "Optional; enable in iOS Settings to sync" : "Not requested")
                    Text("iOS does not expose whether a third-party keyboard is installed to the containing app. Follow the setup instructions on the Type tab.")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                Section("Privacy") {
                    Text("Pandi analyzes only the limited text context supplied to its keyboard through UITextDocumentProxy. Context is kept in memory for the current suggestion and is not saved. Saved vocabulary and review events contain vocabulary entries and counts, not complete sentences.")
                    Text("The keyboard works offline and starts with RequestsOpenAccess set to false. It makes no network requests, has no account or telemetry, and never monitors the clipboard.")
                    Text("Without Full Access, keyboard learning history stays in the keyboard extension’s own app container and is not visible to Pandi iOS. The keyboard can still read settings and modules from the App Group; writing its learning history back requires Full Access.")
                }

                Section("Storage") {
                    LabeledContent("Saved words", value: "\(store.ledger.savedVocabulary.count)")
                    LabeledContent("Recent learning events", value: "\(store.ledger.events.count)")
                    Button("Refresh shared progress") { store.refreshSharedState() }
                        .disabled(!store.settings.shareWithKeyboard)
                }
            }
            .navigationTitle("Privacy & Status")
        }
    }
}
