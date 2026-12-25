import PandiCore
import UIKit

@MainActor
final class KeyboardViewController: UIInputViewController {
    private enum InputMode {
        case latin
        case pinyin
    }

    private let analyzer = TypingContextAnalyzer()
    private let pinyinEngine = PinyinCompositionEngine()
    private let builtInModules = [BuiltInModules.general, BuiltInModules.musicProduction]
    private var modules: [LearningModule] = []
    private var settings = KeyboardLearningSettings.default
    private var ledger = VocabularyLedger()
    private var knowledge = ModuleKnowledgeBuilder.build(activeModule: BuiltInModules.general, modules: [BuiltInModules.general])
    private var inputMode = InputMode.latin
    private var isShifted = true
    private var lastShiftContext: String?
    private var composition = ""
    private var currentSuggestion: VocabularySuggestion?
    private var activeReplacement: String?
    private var hasRevealed = false
    private var statusText: String?
    private var lastRecordedSuggestionID: String?
    private var analysisGeneration = UUID()
    private var analysisTask: Task<Void, Never>?
    private var repeatDeleteTimer: Timer?

    private let rootStack = UIStackView()
    private let suggestionPanel = UIView()
    private let moduleButton = UIButton(type: .system)
    private let vocabularyLabel = UILabel()
    private let detailLabel = UILabel()
    private let actionStack = UIStackView()
    private let compositionPanel = UIView()
    private let compositionLabel = UILabel()
    private let candidateStack = UIStackView()
    private var replaceButton = UIButton(type: .system)
    private var revealButton = UIButton(type: .system)
    private var rememberButton = UIButton(type: .system)
    private var saveButton = UIButton(type: .system)
    private var ignoreButton = UIButton(type: .system)
    private var backspaceButton = UIButton(type: .system)
    private var moduleWidthConstraint: NSLayoutConstraint?
    private var keyboardHeightConstraint: NSLayoutConstraint?
    private var suggestionPanelHeightConstraint: NSLayoutConstraint?
    private var compositionPanelHeightConstraint: NSLayoutConstraint?
    private var keyHeightConstraints: [NSLayoutConstraint] = []
    private var letterKeys: [UIButton] = []
    private var shiftButton: UIButton?

    override func viewDidLoad() {
        super.viewDidLoad()
        configureView()
        buildKeyboard()
        reloadLocalState()
        updateSuggestionPanel()
        updateCompositionPanel()
        scheduleAnalysis()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        analysisTask?.cancel()
        repeatDeleteTimer?.invalidate()
        repeatDeleteTimer = nil
        if !composition.isEmpty { finishCompositionAsPinyin() }
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        guard composition.isEmpty else { return }
        reloadSharedStateIfPermitted()
        scheduleAnalysis()
        updateAutomaticShift()
    }

    override func selectionDidChange(_ textInput: UITextInput?) {
        super.selectionDidChange(textInput)
        guard composition.isEmpty else { return }
        currentSuggestion = nil
        activeReplacement = nil
        hasRevealed = false
        scheduleAnalysis()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateKeyboardMetrics()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { [weak self] _ in self?.updateKeyboardMetrics() })
    }

    private func configureView() {
        view.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(white: 0.14, alpha: 1) : UIColor(white: 0.84, alpha: 1)
        }
        rootStack.axis = .vertical
        rootStack.spacing = 6
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(rootStack)
        keyboardHeightConstraint = view.heightAnchor.constraint(equalToConstant: UIDevice.current.userInterfaceIdiom == .pad ? 300 : 292)
        NSLayoutConstraint.activate([
            rootStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            rootStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
            rootStack.topAnchor.constraint(equalTo: view.topAnchor, constant: 5),
            rootStack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -5),
            keyboardHeightConstraint!
        ])
        buildSuggestionPanel()
        buildCompositionPanel()
    }

    private func buildSuggestionPanel() {
        suggestionPanel.backgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.84)
        suggestionPanel.layer.cornerRadius = 9
        suggestionPanel.translatesAutoresizingMaskIntoConstraints = false
        suggestionPanelHeightConstraint = suggestionPanel.heightAnchor.constraint(equalToConstant: 58)
        suggestionPanelHeightConstraint?.isActive = true

        moduleButton.setTitle("🐼 General ▾", for: .normal)
        moduleButton.titleLabel?.font = .systemFont(ofSize: 11, weight: .medium)
        moduleButton.accessibilityLabel = "Choose learning module"

        vocabularyLabel.font = .systemFont(ofSize: 18, weight: .semibold)
        vocabularyLabel.adjustsFontForContentSizeCategory = true
        vocabularyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        vocabularyLabel.numberOfLines = 1

        detailLabel.font = .systemFont(ofSize: 10)
        detailLabel.textColor = .secondaryLabel
        detailLabel.numberOfLines = 2
        detailLabel.adjustsFontForContentSizeCategory = true

        let labels = UIStackView(arrangedSubviews: [vocabularyLabel, detailLabel])
        labels.axis = .vertical
        labels.spacing = 0
        labels.alignment = .leading

        actionStack.axis = .horizontal
        actionStack.alignment = .center
        actionStack.distribution = .fill
        actionStack.spacing = 3
        replaceButton = actionButton("Replace", selector: #selector(acceptSuggestion))
        revealButton = actionButton("Reveal", selector: #selector(revealAnswer))
        rememberButton = actionButton("I knew it", selector: #selector(markRecallCorrect))
        saveButton = actionButton("Save", selector: #selector(saveSuggestion))
        ignoreButton = actionButton("×", selector: #selector(ignoreSuggestion))
        ignoreButton.accessibilityLabel = "Ignore suggestion"
        [replaceButton, revealButton, rememberButton, saveButton, ignoreButton].forEach { actionStack.addArrangedSubview($0) }

        let row = UIStackView(arrangedSubviews: [moduleButton, labels, actionStack])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 5
        row.translatesAutoresizingMaskIntoConstraints = false
        suggestionPanel.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: suggestionPanel.leadingAnchor, constant: 7),
            row.trailingAnchor.constraint(equalTo: suggestionPanel.trailingAnchor, constant: -5),
            row.topAnchor.constraint(equalTo: suggestionPanel.topAnchor, constant: 4),
            row.bottomAnchor.constraint(equalTo: suggestionPanel.bottomAnchor, constant: -4),
            actionStack.widthAnchor.constraint(lessThanOrEqualToConstant: 150)
        ])
        moduleWidthConstraint = moduleButton.widthAnchor.constraint(equalToConstant: 76)
        moduleWidthConstraint?.isActive = true
        rootStack.addArrangedSubview(suggestionPanel)
    }

    private func buildCompositionPanel() {
        compositionPanel.backgroundColor = UIColor.tertiarySystemBackground.withAlphaComponent(0.88)
        compositionPanel.layer.cornerRadius = 8
        compositionPanelHeightConstraint = compositionPanel.heightAnchor.constraint(equalToConstant: 31)
        compositionPanelHeightConstraint?.isActive = true
        compositionLabel.font = .systemFont(ofSize: 14, weight: .medium)
        compositionLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        candidateStack.axis = .horizontal
        candidateStack.alignment = .center
        candidateStack.distribution = .fillEqually
        candidateStack.spacing = 4
        let row = UIStackView(arrangedSubviews: [compositionLabel, candidateStack])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 4
        row.translatesAutoresizingMaskIntoConstraints = false
        compositionPanel.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: compositionPanel.leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: compositionPanel.trailingAnchor, constant: -8),
            row.topAnchor.constraint(equalTo: compositionPanel.topAnchor, constant: 2),
            row.bottomAnchor.constraint(equalTo: compositionPanel.bottomAnchor, constant: -2),
            compositionLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 26)
        ])
        rootStack.addArrangedSubview(compositionPanel)
    }

    private func buildKeyboard() {
        addLetterRow("qwertyuiop")
        addLetterRow("asdfghjkl", inset: 14)

        let third = UIStackView()
        third.axis = .horizontal
        third.spacing = 5
        third.distribution = .fillEqually
        shiftButton = makeKey("⇧", accessibility: "Shift") { [weak self] in
            guard let self else { return }
            self.isShifted.toggle()
            self.refreshShiftKey()
        }
        if let shiftButton { third.addArrangedSubview(shiftButton) }
        for character in "zxcvbnm" { third.addArrangedSubview(makeLetterKey(character)) }
        backspaceButton = makeKey("⌫", accessibility: "Delete") { }
        backspaceButton.addTarget(self, action: #selector(backspaceTouchDown), for: .touchDown)
        backspaceButton.addTarget(self, action: #selector(backspaceTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        third.addArrangedSubview(backspaceButton)
        rootStack.addArrangedSubview(third)

        let bottom = UIStackView()
        bottom.axis = .horizontal
        bottom.spacing = 5
        bottom.distribution = .fill
        let globe = makeKey("🌐", accessibility: "Next keyboard") { [weak self] in self?.advanceToNextInputMode() }
        globe.widthAnchor.constraint(equalToConstant: 42).isActive = true
        let mode = makeKey("EN", accessibility: "Switch English and Pinyin input") { [weak self] in self?.toggleInputMode() }
        mode.widthAnchor.constraint(equalToConstant: 48).isActive = true
        mode.tag = 8001
        let punctuation = makeKey(",", accessibility: "Comma or Chinese comma") { [weak self] in self?.insertPunctuation() }
        punctuation.widthAnchor.constraint(equalToConstant: 38).isActive = true
        let period = makeKey(".", accessibility: "Period or Chinese full stop") { [weak self] in self?.insertSentenceStop() }
        period.widthAnchor.constraint(equalToConstant: 34).isActive = true
        let space = makeKey("space", accessibility: "Space") { [weak self] in self?.insertSpace() }
        space.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let returnKey = makeKey("return", accessibility: "Return") { [weak self] in self?.insertReturn() }
        returnKey.widthAnchor.constraint(equalToConstant: 60).isActive = true
        [globe, mode, punctuation, period, space, returnKey].forEach(bottom.addArrangedSubview)
        rootStack.addArrangedSubview(bottom)
        refreshShiftKey()
    }

    private func addLetterRow(_ letters: String, inset: CGFloat = 0) {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 5
        row.distribution = .fillEqually
        row.layoutMargins = UIEdgeInsets(top: 0, left: inset, bottom: 0, right: inset)
        row.isLayoutMarginsRelativeArrangement = true
        for character in letters { row.addArrangedSubview(makeLetterKey(character)) }
        rootStack.addArrangedSubview(row)
    }

    private func makeLetterKey(_ character: Character) -> UIButton {
        let key = makeKey(String(character).uppercased(), accessibility: String(character)) { [weak self] in
            self?.insertLetter(character)
        }
        letterKeys.append(key)
        return key
    }

    private func makeKey(_ title: String, accessibility: String, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.setTitleColor(.label, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: title.count > 2 ? 14 : 18, weight: .regular)
        button.backgroundColor = UIColor.secondarySystemBackground
        button.layer.cornerRadius = 5
        button.accessibilityLabel = accessibility
        let height = button.heightAnchor.constraint(equalToConstant: 39)
        height.isActive = true
        keyHeightConstraints.append(height)
        button.addAction(UIAction { _ in action() }, for: .primaryActionTriggered)
        return button
    }

    private func actionButton(_ title: String, selector: Selector) -> UIButton {
        let button = UIButton(type: .system)
        var configuration = UIButton.Configuration.plain()
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 5, bottom: 4, trailing: 5)
        configuration.background.backgroundColor = UIColor.systemBackground
        // A configured button ignores `titleLabel.font`, so set the font here.
        configuration.titleLineBreakMode = .byClipping
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = .systemFont(ofSize: 10, weight: .semibold)
            return outgoing
        }
        button.configuration = configuration
        button.setTitle(title, for: .normal)
        button.layer.cornerRadius = 5
        button.addTarget(self, action: selector, for: .touchUpInside)
        return button
    }

    private func reloadLocalState() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: "Pandi.Keyboard.settings"),
           let saved = try? JSONDecoder().decode(KeyboardLearningSettings.self, from: data) {
            settings = saved
        }
        if let data = defaults.data(forKey: "Pandi.Keyboard.ledger"),
           let saved = try? JSONDecoder().decode(VocabularyLedger.self, from: data) {
            ledger = saved
        }
        modules = builtInModules
        reloadSharedStateIfPermitted()
        updateKnowledge()
    }

    private func reloadSharedStateIfPermitted() {
        guard let shared = KeyboardSharedStateFile.read(), shared.settings.shareWithKeyboard else { return }
        settings = shared.settings
        ledger = ledger.merging(shared.ledger)
        modules = uniqueModules(builtInModules + shared.modules)
        persistSettings()
        persistLedger()
        updateKnowledge()
    }

    private func updateKnowledge() {
        let active = modules.first(where: { $0.id.rawValue == settings.activeModuleID }) ?? BuiltInModules.general
        knowledge = ModuleKnowledgeBuilder.build(activeModule: active, modules: modules)
        moduleButton.setTitle("\(active.icon) \(active.name) ▾", for: .normal)
        moduleWidthConstraint?.constant = min(115, max(76, CGFloat(active.name.count * 6 + 24)))
        configureModuleMenu()
    }

    private func configureModuleMenu() {
        let actions = modules.map { module in
            UIAction(title: "\(module.icon) \(module.name)", state: module.id.rawValue == settings.activeModuleID ? .on : .off) { [weak self] _ in
                guard let self else { return }
                self.settings.activeModuleID = module.id.rawValue
                self.persistSettings()
                self.updateKnowledge()
                self.scheduleAnalysis()
            }
        }
        moduleButton.menu = UIMenu(title: "Learning module", children: actions)
        moduleButton.showsMenuAsPrimaryAction = true
    }

    private func scheduleAnalysis() {
        analysisTask?.cancel()
        analysisGeneration = UUID()
        let generation = analysisGeneration
        guard settings.automaticSuggestions, composition.isEmpty else {
            currentSuggestion = nil
            updateSuggestionPanel()
            return
        }
        let snapshot = readSnapshot()
        let currentKnowledge = knowledge
        let sourceLanguage = settings.sourceLanguage
        let threshold = settings.minimumSuggestionConfidence
        analysisTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .userInitiated) {
                TypingContextAnalyzer().analyze(
                    snapshot,
                    knowledge: currentKnowledge,
                    sourceLanguage: sourceLanguage,
                    minimumConfidence: threshold
                )
            }.value
            guard let self, !Task.isCancelled, self.analysisGeneration == generation else { return }
            let latest = self.readSnapshot()
            if let result,
               TypingContextAnalyzer.boundedSnapshot(latest) == result.documentSnapshot {
                self.currentSuggestion = result
                self.activeReplacement = result.replacement
                self.hasRevealed = false
                self.statusText = nil
                self.recordShownIfNeeded(result)
            } else {
                self.currentSuggestion = nil
                self.activeReplacement = nil
            }
            self.updateSuggestionPanel()
        }
    }

    private func readSnapshot() -> TypingContextSnapshot {
        TypingContextSnapshot(
            beforeInput: textDocumentProxy.documentContextBeforeInput ?? "",
            afterInput: textDocumentProxy.documentContextAfterInput ?? "",
            selectedText: textDocumentProxy.selectedText,
            documentIdentifier: currentDocumentIdentifier
        )
    }

    /// UIKit declares `documentIdentifier` as nonnull, but it is nil until the host
    /// document is attached (for example during `viewDidLoad`), and bridging that nil
    /// to `UUID` traps. Read it through Objective-C so a missing value stays nil.
    private var currentDocumentIdentifier: String? {
        let getter = #selector(getter: UITextDocumentProxy.documentIdentifier)
        return (textDocumentProxy.perform(getter)?.takeUnretainedValue() as? UUID)?.uuidString
    }

    private func recordShownIfNeeded(_ suggestion: VocabularySuggestion) {
        guard lastRecordedSuggestionID != suggestion.id else { return }
        lastRecordedSuggestionID = suggestion.id
        ledger.record(.suggestionShown, suggestion: suggestion, moduleID: knowledge.moduleID.rawValue)
        persistLedger()
    }

    private func updateSuggestionPanel() {
        actionStack.arrangedSubviews.filter { $0 !== replaceButton && $0 !== revealButton && $0 !== rememberButton && $0 !== saveButton && $0 !== ignoreButton }
            .forEach { actionStack.removeArrangedSubview($0); $0.removeFromSuperview() }
        guard let suggestion = currentSuggestion else {
            vocabularyLabel.text = "Learn while typing"
            detailLabel.text = statusText ?? "Type English in a Chinese sentence"
            replaceButton.isHidden = true
            revealButton.isHidden = true
            rememberButton.isHidden = true
            saveButton.isHidden = true
            ignoreButton.isHidden = true
            return
        }

        let challenge = ledger.shouldUseChallenge(for: suggestion.vocabularyID, mode: settings.mode)
        let hidden = challenge && !hasRevealed
        vocabularyLabel.text = hidden ? masked(suggestion.replacement) : (activeReplacement ?? suggestion.replacement)
        let pinyin = settings.showsPinyin && !hidden ? suggestion.pinyin : ""
        detailLabel.text = hidden ? "Recall the Chinese word · \(suggestion.meaning)" : [pinyin, suggestion.meaning].filter { !$0.isEmpty }.joined(separator: " · ")
        replaceButton.setTitle("Learn & Replace", for: .normal)
        replaceButton.accessibilityLabel = "Learn and replace \(suggestion.originalText)"
        replaceButton.isHidden = false
        replaceButton.isEnabled = canSafelyReplace(suggestion)
        revealButton.isHidden = !hidden
        rememberButton.isHidden = !hidden
        saveButton.isHidden = false
        ignoreButton.isHidden = false

        for alternative in suggestion.alternatives.prefix(2) {
            let choice = actionButton(alternative, selector: #selector(selectAlternative(_:)))
            choice.accessibilityLabel = "Use alternative \(alternative)"
            choice.tag = Self.alternativeTag(for: alternative)
            actionStack.insertArrangedSubview(choice, at: max(0, actionStack.arrangedSubviews.firstIndex(of: saveButton) ?? 1))
        }
    }

    private func canSafelyReplace(_ suggestion: VocabularySuggestion) -> Bool {
        SafeTextReplacementPlanner.makePlan(for: suggestion, currentSnapshot: readSnapshot()) != nil
    }

    private func updateCompositionPanel() {
        compositionLabel.text = inputMode == .latin ? "EN" : composition
        candidateStack.arrangedSubviews.forEach { candidateStack.removeArrangedSubview($0); $0.removeFromSuperview() }
        guard inputMode == .pinyin, !composition.isEmpty else {
            compositionPanel.isHidden = true
            return
        }
        compositionPanel.isHidden = false
        for candidate in pinyinEngine.candidates(for: composition, limit: 5) {
            let button = UIButton(type: .system)
            button.setTitle(candidate, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 18, weight: .medium)
            button.accessibilityLabel = "Insert Chinese candidate \(candidate)"
            button.addAction(UIAction { [weak self] _ in self?.commitPinyinCandidate(candidate) }, for: .primaryActionTriggered)
            candidateStack.addArrangedSubview(button)
        }
    }

    private func masked(_ value: String) -> String {
        var characters = Array(value)
        guard characters.count > 1 else { return "□" }
        characters[characters.count / 2] = "□"
        return String(characters)
    }

    @objc private func acceptSuggestion() {
        guard let suggestion = currentSuggestion, let replacement = activeReplacement else { return }
        guard let plan = SafeTextReplacementPlanner.makePlan(for: suggestionWithReplacement(suggestion, replacement), currentSnapshot: readSnapshot()) else {
            dismissStaleSuggestion()
            return
        }

        if plan.isSelectedText {
            guard SafeTextReplacementPlanner.validatesCurrentSnapshot(readSnapshot(), for: plan) else {
                dismissStaleSuggestion()
                return
            }
            textDocumentProxy.insertText(plan.replacement)
        } else {
            guard moveCursorToReplacementEnd(for: plan) else {
                currentSuggestion = nil
                statusText = "Text moved; no edit made"
                updateSuggestionPanel()
                return
            }
            for _ in 0..<plan.deleteCharacterCount { textDocumentProxy.deleteBackward() }
            textDocumentProxy.insertText(plan.replacement)
        }

        let acceptedSuggestion = suggestionWithReplacement(suggestion, replacement)
        ledger.record(.suggestionAccepted, suggestion: acceptedSuggestion, moduleID: knowledge.moduleID.rawValue)
        if settings.autoSaveAcceptedSuggestions {
            ledger.record(.saved, suggestion: acceptedSuggestion, moduleID: knowledge.moduleID.rawValue)
        }
        persistLedger()
        currentSuggestion = nil
        activeReplacement = nil
        scheduleAnalysis()
    }

    /// Moves the insertion point to the end of the target text. Hosts disagree
    /// on whether the offset counts graphemes or UTF-16 units, so both are
    /// tried. On failure the cursor is returned to where the user left it.
    private func moveCursorToReplacementEnd(for plan: SafeTextReplacementPlan) -> Bool {
        var offsets = [plan.cursorAdjustment]
        if plan.cursorAdjustmentUTF16 != plan.cursorAdjustment { offsets.append(plan.cursorAdjustmentUTF16) }
        for offset in offsets {
            textDocumentProxy.adjustTextPosition(byCharacterOffset: offset)
            if SafeTextReplacementPlanner.validatesMovedCursor(readSnapshot(), for: plan) { return true }
            textDocumentProxy.adjustTextPosition(byCharacterOffset: -offset)
        }
        return false
    }

    @objc private func revealAnswer() {
        guard let suggestion = currentSuggestion else { return }
        ledger.record(.revealed, suggestion: suggestion, moduleID: knowledge.moduleID.rawValue)
        hasRevealed = true
        persistLedger()
        updateSuggestionPanel()
    }

    @objc private func markRecallCorrect() {
        guard let suggestion = currentSuggestion else { return }
        ledger.record(.recalledCorrectly, suggestion: suggestion, moduleID: knowledge.moduleID.rawValue)
        hasRevealed = true
        persistLedger()
        updateSuggestionPanel()
    }

    @objc private func saveSuggestion() {
        guard let suggestion = currentSuggestion else { return }
        ledger.record(.saved, suggestion: suggestionWithReplacement(suggestion, activeReplacement ?? suggestion.replacement), moduleID: knowledge.moduleID.rawValue)
        persistLedger()
        saveButton.setTitle("Saved", for: .normal)
        scheduleSharedStateWriteIfEnabled()
    }

    @objc private func ignoreSuggestion() {
        if let suggestion = currentSuggestion {
            ledger.record(.dismissed, suggestion: suggestion, moduleID: knowledge.moduleID.rawValue)
            persistLedger()
        }
        currentSuggestion = nil
        activeReplacement = nil
        updateSuggestionPanel()
    }

    @objc private func selectAlternative(_ sender: UIButton) {
        guard let suggestion = currentSuggestion,
              let replacement = suggestion.alternatives.first(where: { Self.alternativeTag(for: $0) == sender.tag }) else { return }
        activeReplacement = replacement
        updateSuggestionPanel()
    }

    private func suggestionWithReplacement(_ suggestion: VocabularySuggestion, _ replacement: String) -> VocabularySuggestion {
        let transliterator = PinyinTransliterator()
        return VocabularySuggestion(
            vocabularyID: suggestion.vocabularyID,
            originalText: suggestion.originalText,
            replacement: replacement,
            pinyin: transliterator.spacedPinyin(for: replacement) ?? suggestion.pinyin,
            meaning: suggestion.meaning,
            contextBefore: suggestion.contextBefore,
            contextAfter: suggestion.contextAfter,
            exampleSentence: suggestion.contextBefore + replacement + suggestion.contextAfter,
            alternatives: suggestion.alternatives,
            confidence: suggestion.confidence,
            source: suggestion.source,
            replacementRange: suggestion.replacementRange,
            documentSnapshot: suggestion.documentSnapshot,
            isSelectedText: suggestion.isSelectedText
        )
    }

    private func dismissStaleSuggestion() {
        currentSuggestion = nil
        activeReplacement = nil
        statusText = "Text changed; no edit made"
        updateSuggestionPanel()
    }

    private static func alternativeTag(for value: String) -> Int {
        abs(value.unicodeScalars.reduce(17) { ($0 &* 31) &+ Int($1.value) }) % 10_000 + 100
    }

    private func persistSettings() {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        UserDefaults.standard.set(data, forKey: "Pandi.Keyboard.settings")
        scheduleSharedStateWriteIfEnabled()
    }

    private func persistLedger() {
        guard let data = try? JSONEncoder().encode(ledger) else { return }
        UserDefaults.standard.set(data, forKey: "Pandi.Keyboard.ledger")
        scheduleSharedStateWriteIfEnabled()
    }

    private func scheduleSharedStateWriteIfEnabled() {
        guard hasFullAccess, settings.shareWithKeyboard else { return }
        let current = KeyboardSharedStateFile.read()
        let sharedLedger = ledger.merging(current?.ledger ?? VocabularyLedger())
        ledger = sharedLedger
        let state = KeyboardSharedState(settings: settings, ledger: sharedLedger, modules: modules)
        try? KeyboardSharedStateFile.write(state)
    }

    private func uniqueModules(_ values: [LearningModule]) -> [LearningModule] {
        var seen = Set<ModuleID>()
        return values.filter { seen.insert($0.id).inserted }
    }

    private func insertLetter(_ character: Character) {
        switch inputMode {
        case .latin:
            let letter = isShifted ? String(character).uppercased() : String(character)
            textDocumentProxy.insertText(letter)
            isShifted = false
            scheduleAnalysis()
        case .pinyin:
            composition.append(character.lowercased().first ?? character)
            updateMarkedComposition()
            updateCompositionPanel()
            currentSuggestion = nil
            updateSuggestionPanel()
        }
        refreshShiftKey()
    }

    private func updateMarkedComposition() {
        let marked = composition
        let cursor = (marked as NSString).length
        textDocumentProxy.setMarkedText(marked, selectedRange: NSRange(location: cursor, length: 0))
    }

    private func commitPinyinCandidate(_ candidate: String) {
        textDocumentProxy.setMarkedText(candidate, selectedRange: NSRange(location: (candidate as NSString).length, length: 0))
        textDocumentProxy.unmarkText()
        composition = ""
        updateCompositionPanel()
        scheduleAnalysis()
    }

    private func finishCompositionAsPinyin() {
        guard !composition.isEmpty else { return }
        let candidate = pinyinEngine.candidates(for: composition).first
        if let candidate {
            commitPinyinCandidate(candidate)
        } else {
            textDocumentProxy.setMarkedText(composition, selectedRange: NSRange(location: (composition as NSString).length, length: 0))
            textDocumentProxy.unmarkText()
            composition = ""
            updateCompositionPanel()
            scheduleAnalysis()
        }
    }

    private func toggleInputMode() {
        if !composition.isEmpty { finishCompositionAsPinyin() }
        inputMode = inputMode == .latin ? .pinyin : .latin
        if let modeButton = view.viewWithTag(8001) as? UIButton {
            modeButton.setTitle(inputMode == .latin ? "EN" : "中", for: .normal)
        }
        updateCompositionPanel()
    }

    private func deleteBackward() {
        if !composition.isEmpty {
            composition.removeLast()
            if composition.isEmpty {
                textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
                textDocumentProxy.unmarkText()
            } else {
                updateMarkedComposition()
            }
            updateCompositionPanel()
            return
        }
        textDocumentProxy.deleteBackward()
        scheduleAnalysis()
        updateAutomaticShift()
    }

    @objc private func backspaceTouchDown() {
        deleteBackward()
        repeatDeleteTimer?.invalidate()
        repeatDeleteTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.deleteBackward() }
        }
    }

    @objc private func backspaceTouchUp() {
        repeatDeleteTimer?.invalidate()
        repeatDeleteTimer = nil
    }

    private func insertSpace() {
        if inputMode == .pinyin, !composition.isEmpty { finishCompositionAsPinyin() }
        textDocumentProxy.insertText(" ")
        scheduleAnalysis()
        updateAutomaticShift()
    }

    private func insertPunctuation() {
        if inputMode == .pinyin, !composition.isEmpty { finishCompositionAsPinyin() }
        textDocumentProxy.insertText(inputMode == .pinyin ? "，" : ",")
        scheduleAnalysis()
    }

    private func insertSentenceStop() {
        if inputMode == .pinyin, !composition.isEmpty { finishCompositionAsPinyin() }
        textDocumentProxy.insertText(inputMode == .pinyin ? "。" : ".")
        scheduleAnalysis()
    }

    private func insertReturn() {
        if inputMode == .pinyin, !composition.isEmpty { finishCompositionAsPinyin() }
        textDocumentProxy.insertText("\n")
        scheduleAnalysis()
        updateAutomaticShift()
    }

    /// Follows the text before the cursor. An unchanged context is skipped so a late
    /// callback cannot undo a Shift the user just tapped.
    private func updateAutomaticShift() {
        let context = textDocumentProxy.documentContextBeforeInput ?? ""
        guard context != lastShiftContext else { return }
        lastShiftContext = context
        switch textDocumentProxy.autocapitalizationType ?? .sentences {
        case .none: isShifted = false
        case .allCharacters: isShifted = true
        case .words: isShifted = context.last?.isWhitespace ?? true
        default: isShifted = SentenceCapitalization.startsSentence(after: context)
        }
        refreshShiftKey()
    }

    private func refreshShiftKey() {
        shiftButton?.backgroundColor = isShifted ? UIColor.systemGray3 : UIColor.secondarySystemBackground
        letterKeys.forEach { key in
            guard let letter = key.accessibilityLabel else { return }
            key.setTitle(isShifted ? letter.uppercased() : letter.lowercased(), for: .normal)
        }
    }

    private func updateKeyboardMetrics() {
        let compactLandscape = UIDevice.current.userInterfaceIdiom == .phone && traitCollection.verticalSizeClass == .compact
        keyboardHeightConstraint?.constant = UIDevice.current.userInterfaceIdiom == .pad ? 300 : (compactLandscape ? 258 : 292)
        suggestionPanelHeightConstraint?.constant = compactLandscape ? 52 : 58
        compositionPanelHeightConstraint?.constant = compactLandscape ? 26 : 31
        keyHeightConstraints.forEach { $0.constant = compactLandscape ? 35 : 39 }
    }
}
