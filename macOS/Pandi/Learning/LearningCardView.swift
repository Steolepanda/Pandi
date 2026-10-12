import SwiftUI
#if canImport(Translation)
@preconcurrency import Translation
#endif

@MainActor
final class LearningCardModel: ObservableObject {
    enum Phase {
        case result(LearningResponse)
        case message(String)
    }

    @Published var phase: Phase {
        didSet {
            pronunciation.stop()
            requestID = UUID()
        }
    }
    let pronunciation = ChinesePronunciation()
    @Published var moduleLabel: String
    @Published var maximumCardHeight: CGFloat = 640
    /// Changes for every new phase. The learning card uses it to re-run the
    /// translation for a repeated request instead of leaving a stale result.
    @Published private(set) var requestID = UUID()
    var onClose: () -> Void = {}
    var onCopy: (String) -> Void = { _ in }
    var onDragEnded: (Bool) -> Void = { _ in }

    init(phase: Phase, moduleLabel: String) {
        self.phase = phase
        self.moduleLabel = moduleLabel
    }
}

struct LearningCardView: View {
    @ObservedObject var model: LearningCardModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        switch model.phase {
                        case let .message(message):
                            Text(message).foregroundStyle(.secondary)
                        case let .result(response):
                            ResultView(
                                response: response, requestID: model.requestID, pronunciation: model.pronunciation,
                                onShowStrokes: { scroll.scrollTo("stroke-order", anchor: .bottom) }
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: .infinity)
            }
        }
        .padding(16)
        .frame(width: 400, alignment: .leading)
        .frame(maxHeight: model.maximumCardHeight)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator))
    }

    private var header: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                Text(model.moduleLabel)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.quaternary, in: Capsule())
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .overlay(
                WindowDragHandle(
                    onDragEnded: model.onDragEnded
                )
            )
            .help("Drag to move the card")

            if case let .result(response) = model.phase {
                Button {
                    model.onCopy(response.originalText)
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .help("Copy text")
            }
            Button {
                model.onClose()
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(.cancelAction)
            .help("Close (Esc)")
        }
    }
}

/// A transparent header overlay that moves the floating card with AppKit's own
/// window-drag loop, so dragging does not fight the gesture's coordinates.
private struct WindowDragHandle: NSViewRepresentable {
    let onDragEnded: (Bool) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = DragView()
        view.onDragEnded = onDragEnded
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let view = nsView as? DragView else { return }
        view.onDragEnded = onDragEnded
    }

    private final class DragView: NSView {
        var onDragEnded: ((Bool) -> Void)?

        override func mouseDown(with event: NSEvent) {
            let initialOrigin = window?.frame.origin
            window?.performDrag(with: event)
            let finalOrigin = window?.frame.origin
            let moved = initialOrigin.flatMap { initial in
                finalOrigin.map { LearningCardPlacement.didMove(from: initial, to: $0) }
            } ?? false
            onDragEnded?(moved)
        }
    }
}

@MainActor
private struct ResultView: View {
    let response: LearningResponse
    let requestID: UUID
    @ObservedObject var pronunciation: ChinesePronunciation
    var onShowStrokes: () -> Void

    @SwiftUI.State private var hoveredCharacter: String?
    @SwiftUI.State private var selectedCharacter: String?
    @SwiftUI.State private var playbackID = UUID()
    @ObservedObject private var characterGlossary = HanCharacterGlossary.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(response.originalText)
                    .font(.title3)
                    .lineLimit(8)
                    .textSelection(.enabled)
                if let pinyin = response.pinyin {
                    Text(pinyin)
                        .foregroundStyle(.secondary)
                        .lineLimit(4)
                        .textSelection(.enabled)
                }
            }

            if let plan = response.translationPlan {
                Section(title: "Translation") {
                    TranslationContent(plan: plan, requestID: requestID)
                }
            }

            if !response.glossaryMatches.isEmpty {
                Section(title: "Glossary") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(response.glossaryMatches.prefix(6)) { match in
                            GlossaryMatchRow(match: match)
                        }
                    }
                }
            }

            if !response.characterBreakdown.isEmpty {
                Section(title: "Characters") {
                    VStack(alignment: .leading, spacing: 6) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 58), alignment: .leading)], alignment: .leading, spacing: 6) {
                            ForEach(response.characterBreakdown, id: \.character) { reading in
                                Button {
                                    selectedCharacter = reading.character
                                    playbackID = UUID()
                                    pronunciation.speak(reading.spokenText)
                                } label: {
                                    CharacterCell(
                                        reading: reading,
                                        isHighlighted: hoveredCharacter == reading.character || selectedCharacter == reading.character
                                    )
                                }
                                .buttonStyle(.plain)
                                .help("Pronounce \(reading.character) and animate its strokes")
                                .accessibilityLabel(reading.word.map { "\(reading.character), \(reading.pinyin) in \($0)" } ?? "\(reading.character), \(reading.pinyin)")
                                .accessibilityHint("Speak in Mandarin and show stroke order")
                                .onHover { hovering in
                                    if hovering {
                                        hoveredCharacter = reading.character
                                    } else if hoveredCharacter == reading.character {
                                        hoveredCharacter = nil
                                    }
                                }
                            }
                        }
                        characterDetail
                        if let message = pronunciation.message {
                            Text(message).font(.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let selectedCharacter {
                            HanStrokeAnimationView(
                                character: selectedCharacter, playbackID: playbackID, onShowStrokes: onShowStrokes
                            )
                                .id("stroke-order")
                                .onAppear { onShowStrokes() }
                        }
                    }
                }
            }
        }
        .task { characterGlossary.prepare() }
        .onChange(of: requestID) { _ in
            hoveredCharacter = nil
            selectedCharacter = nil
            pronunciation.stop()
        }
        .onDisappear { pronunciation.stop() }
    }

    private var hoveredReading: CharacterReading? {
        guard let character = hoveredCharacter ?? selectedCharacter else { return nil }
        return response.characterBreakdown.first { $0.character == character }
    }

    /// A fixed-height panel under the chips: reserving the space keeps the card
    /// from resizing under the pointer while the user reads a character.
    private var characterDetail: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let reading = hoveredReading {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(reading.character).font(.title3)
                    Text(reading.pinyin).font(.callout).foregroundStyle(.secondary)
                    if let word = reading.word, let alone = reading.isolatedPinyin {
                        Text("in \(word) · alone: \(alone)")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                Text(meaning(for: reading))
                    .font(.callout)
                    .lineLimit(3)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            } else {
                Text("Point for meaning. Click to hear Mandarin and see stroke order.")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: 76, alignment: .topLeading)
        .padding(8)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
    }

    /// The character's dictionary gloss plus any module meaning it carries.
    private func meaning(for reading: CharacterReading) -> String {
        guard characterGlossary.isReady else { return "Loading character glossary…" }
        var parts: [String] = []
        if let gloss = characterGlossary.gloss(for: reading.character) {
            parts.append(gloss)
        }
        if let context = moduleMeaning(for: reading.character) {
            parts.append(context)
        }
        return parts.isEmpty ? "No dictionary entry for this character." : parts.joined(separator: "\n")
    }

    /// If the character occurs inside a glossary term in this capture, the
    /// module's own definition is more useful than a generic gloss.
    private func moduleMeaning(for character: String) -> String? {
        guard let match = response.glossaryMatches.first(where: { $0.matchedText.contains(character) }) else { return nil }
        let entry = match.entry
        let translation = entry.translations.first?.text
        let label = [match.matchedText, translation].compactMap { $0 }.joined(separator: " · ")
        guard let definition = entry.domainDefinition ?? entry.definition else {
            return label.isEmpty ? nil : label
        }
        return label.isEmpty ? definition : "\(label): \(definition)"
    }
}

private struct CharacterCell: View {
    let reading: CharacterReading
    let isHighlighted: Bool

    var body: some View {
        VStack(spacing: 1) {
            Text(reading.character).font(.title3)
            Text(reading.pinyin).font(.caption).foregroundStyle(.secondary)
        }
        .frame(minWidth: 50)
        .padding(.vertical, 4)
        .background(
            isHighlighted ? Color.accentColor.opacity(0.30) : Color.secondary.opacity(0.12),
            in: RoundedRectangle(cornerRadius: 6)
        )
    }
}

private struct Section<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            content
        }
    }
}

private struct GlossaryMatchRow: View {
    let match: GlossaryMatch
    private let transliterator = PinyinTransliterator()

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(match.entry.term).font(.body.weight(.semibold))
                ForEach(match.entry.translations.prefix(2)) { translation in
                    Text(translationLabel(translation.text))
                        .foregroundStyle(.secondary)
                }
            }
            if let meaning = match.entry.domainDefinition ?? match.entry.definition {
                Text(meaning)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func translationLabel(_ text: String) -> String {
        guard let pinyin = transliterator.pinyin(for: text) else { return text }
        return "\(text) (\(pinyin))"
    }
}

private struct TranslationContent: View {
    let plan: TranslationPlan
    let requestID: UUID

    var body: some View {
        #if canImport(Translation)
        if #available(macOS 15.0, *) {
            OnDeviceTranslationView(plan: plan, requestID: requestID)
        } else {
            unavailable
        }
        #else
        unavailable
        #endif
    }

    private var unavailable: some View {
        Text("On-device translation requires macOS 15 or newer.")
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}

#if canImport(Translation)
@MainActor
@available(macOS 15.0, *)
private struct OnDeviceTranslationView: View {
    enum State: Equatable {
        case checking
        case needsDownload
        case preparingDownload
        case translating
        case translated(String, pinyin: String?)
        case unsupported
        case failed(String)
    }

    let plan: TranslationPlan
    /// A fresh id for every learning result. Re-learning the same text starts a
    /// new translation instead of leaving the previous one on screen.
    let requestID: UUID

    @SwiftUI.State private var state: State = .checking
    @SwiftUI.State private var configuration: TranslationSession.Configuration
    @SwiftUI.State private var configuredLanguagePair: LanguagePair
    @SwiftUI.State private var lifecycle: LearningTranslationLifecycle
    @SwiftUI.State private var watchdogTask: Task<Void, Never>?
    /// Set when the user asked to translate with a model that is not installed.
    @SwiftUI.State private var downloadRequested = false
    private let transliterator = PinyinTransliterator()

    private struct LanguagePair: Equatable {
        let source: String?
        let target: String

        init(plan: TranslationPlan) {
            source = plan.sourceLanguage
            target = plan.targetLanguage
        }
    }

    init(plan: TranslationPlan, requestID: UUID) {
        self.plan = plan
        self.requestID = requestID
        let pair = LanguagePair(plan: plan)
        _configuredLanguagePair = SwiftUI.State(initialValue: pair)
        _configuration = SwiftUI.State(initialValue: Self.makeConfiguration(for: plan))
        _lifecycle = SwiftUI.State(initialValue: LearningTranslationLifecycle(requestID: requestID))
    }

    var body: some View {
        let operation = lifecycle.currentOperation
        let shouldPrepareDownload = downloadRequested
        content
            .translationTask(configuration) { session in
                await run(session: session, operation: operation, shouldPrepareDownload: shouldPrepareDownload)
            }
            .onChange(of: requestID) { _ in beginNewRequest() }
            .onDisappear { cancelVisibleWatchdog() }
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .checking:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Checking translation availability…").foregroundStyle(.secondary)
            }
        case .needsDownload:
            HStack {
                Text("\(languageName(plan.targetLanguage)) isn't downloaded yet.")
                    .foregroundStyle(.secondary)
                Button("Download & Translate") { requestTranslation(download: true) }
                    .controlSize(.small)
            }
        case .preparingDownload:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Waiting for download approval or preparing the model…")
                    .foregroundStyle(.secondary)
            }
        case .translating:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Translating on device…").foregroundStyle(.secondary)
            }
        case let .translated(text, pinyin):
            VStack(alignment: .leading, spacing: 2) {
                Text(text).textSelection(.enabled)
                if let pinyin {
                    Text(pinyin).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
        case .unsupported:
            Text("Translation from this language to \(languageName(plan.targetLanguage)) isn't supported.")
                .foregroundStyle(.secondary)
        case let .failed(message):
            VStack(alignment: .leading, spacing: 4) {
                Text("Translation failed: \(message)").foregroundStyle(.secondary)
                Button("Try Again") { requestTranslation(download: downloadRequested) }
                    .controlSize(.small)
            }
        }
    }

    private func beginNewRequest() {
        cancelWatchdog(for: lifecycle.currentOperation)
        lifecycle.begin(requestID: requestID)
        state = .checking
        downloadRequested = false
        refreshConfiguration()
    }

    /// Starts a new attempt now. Invalidating the same language configuration
    /// is Apple's supported way to ask SwiftUI for a fresh translation session.
    private func requestTranslation(download: Bool) {
        cancelWatchdog(for: lifecycle.currentOperation)
        lifecycle.retry()
        downloadRequested = download
        state = .checking
        refreshConfiguration()
    }

    private func refreshConfiguration() {
        let pair = LanguagePair(plan: plan)
        if pair == configuredLanguagePair {
            var refreshed = configuration
            refreshed.invalidate()
            configuration = refreshed
        } else {
            configuredLanguagePair = pair
            configuration = Self.makeConfiguration(for: plan)
        }
    }

    private static func makeConfiguration(for plan: TranslationPlan) -> TranslationSession.Configuration {
        TranslationSession.Configuration(
            source: plan.sourceLanguage.map { Locale.Language(identifier: $0) },
            target: Locale.Language(identifier: plan.targetLanguage)
        )
    }

    private func run(
        session: TranslationSession,
        operation: LearningTranslationOperation,
        shouldPrepareDownload: Bool
    ) async {
        guard canContinue(operation) else { return }
        do {
            if shouldPrepareDownload {
                state = .preparingDownload
                try await session.prepareTranslation()
                guard canContinue(operation) else { return }
                downloadRequested = false
            } else {
                let target = Locale.Language(identifier: plan.targetLanguage)
                let availability = LanguageAvailability()
                let status: LanguageAvailability.Status
                if let source = plan.sourceLanguage {
                    status = await availability.status(from: Locale.Language(identifier: source), to: target)
                } else {
                    status = try await availability.status(for: plan.text, to: target)
                }
                guard canContinue(operation) else { return }

                switch status {
                case .installed:
                    break
                case .supported:
                    state = .needsDownload
                    return
                case .unsupported:
                    state = .unsupported
                    return
                @unknown default:
                    state = .unsupported
                    return
                }
            }

            guard canContinue(operation) else { return }
            state = .translating
            startWatchdog(for: operation)
            let response = try await session.translate(plan.text)
            guard canContinue(operation) else { return }
            cancelWatchdog(for: operation)
            state = .translated(response.targetText, pinyin: transliterator.pinyin(for: response.targetText))
        } catch {
            guard canContinue(operation) else { return }
            cancelWatchdog(for: operation)
            state = .failed(error.localizedDescription)
        }
    }

    private func canContinue(_ operation: LearningTranslationOperation) -> Bool {
        !Task.isCancelled && operation.requestID == requestID && lifecycle.isCurrent(operation)
    }

    private func startWatchdog(for operation: LearningTranslationOperation) {
        guard lifecycle.startWatchdog(for: operation) else { return }
        watchdogTask?.cancel()
        watchdogTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .seconds(30))
            } catch {
                return
            }
            guard lifecycle.finishWatchdog(for: operation) else { return }
            watchdogTask = nil
            state = .failed("The translation is taking longer than expected.")
        }
    }

    /// A callback may stop only the watchdog it started. A late callback from
    /// attempt 0 cannot cancel the watchdog belonging to attempt 1.
    private func cancelWatchdog(for operation: LearningTranslationOperation) {
        guard lifecycle.finishWatchdog(for: operation) else { return }
        watchdogTask?.cancel()
        watchdogTask = nil
    }

    private func cancelVisibleWatchdog() {
        if let operation = lifecycle.watchdogOperation {
            cancelWatchdog(for: operation)
        } else {
            watchdogTask?.cancel()
            watchdogTask = nil
        }
    }

    private func languageName(_ identifier: String) -> String {
        Locale.current.localizedString(forIdentifier: identifier) ?? identifier
    }
}
#endif
