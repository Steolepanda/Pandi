import AppKit
import Combine
import PandiCore

/// The most recent perception result plus everything the inspector needs to
/// explain it. Replaced as a whole so the diagnostics never mix two captures.
struct InspectionRecord {
    let result: PerceptionResult
    let textCapture: TextCaptureResult?
    let pointer: CGPoint
    let captureRegion: CGRect?
    let captureImage: NSImage?

    var context: CursorContext { result.context }

    init(result: PerceptionResult, textCapture: TextCaptureResult? = nil, pointer: CGPoint, fallbackRegion: CGRect? = nil) {
        self.result = result
        self.textCapture = textCapture
        self.pointer = pointer
        captureRegion = result.captureFrame?.region ?? fallbackRegion
        captureImage = result.captureFrame.map {
            NSImage(cgImage: $0.image, size: NSSize(width: $0.image.width, height: $0.image.height))
        }
    }
}

/// Runs Pandi's four commands and publishes their results. Settings and
/// modules are owned by `PandiSettings` and `ModuleManager`, which views
/// observe directly; this type only orchestrates.
@MainActor
final class InspectionCoordinator: ObservableObject {
    @Published var status = "Ready. Option–Space learns under the cursor; Shift–Command–1 learns highlighted text or a screen region; Shift–Command–2 copies selected text."
    @Published private(set) var lastInspection: InspectionRecord?
    @Published private(set) var isAccessibilityTrusted = false
    @Published private(set) var isScreenCapturePermitted = false
    @Published private(set) var isAbletonRunning = false
    @Published private(set) var shortcutStates: [PandiCommand: ShortcutRegistrationState] = [:]

    /// Copy confirmations (when enabled) and problems for the HUD. Shortcuts
    /// usually run with the inspector closed, so its status line alone would
    /// leave a failed command looking like it did nothing.
    let notices = PassthroughSubject<HUDNotice, Never>()

    let settings: PandiSettings
    let modules: ModuleManager

    private let accessibility: AccessibilityProviding
    private let selectedTextProvider: SelectedTextProviding
    private let capture: ScreenCapturing
    private let captureCoordinator: CaptureCoordinator
    private let resolver: CursorContextResolver
    private let targetResolver: TargetOCRResolver
    private let learningEngine: LearningEngine
    private let learningPanel: LearningPanelController
    private let clipboard: ClipboardProviding
    private let barcodeReader = BarcodeReader()
    private let speaker = CapturedTextSpeaker()
    private var additiveHistory = AdditiveClipboardHistory()
    private var inspectionGeneration = 0
    /// The region most recently dragged for Capture Text, Learn Selection,
    /// or Read QR/Bar Code, reused by Capture Last Selection.
    private(set) var lastSelectionRegion: CGRect?

    init(
        settings: PandiSettings = PandiSettings(),
        modules: ModuleManager = ModuleManager(),
        accessibility: AccessibilityProviding = AccessibilityManager(),
        selectedTextProvider: SelectedTextProviding = AXSelectedTextProvider(),
        capture: ScreenCapturing = ScreenCaptureService(),
        ocr: TextRecognizing? = nil,
        clipboard: ClipboardProviding = ClipboardService(),
        learningEngine: LearningEngine = LocalLearningEngine()
    ) {
        self.settings = settings
        self.modules = modules
        self.accessibility = accessibility
        self.selectedTextProvider = selectedTextProvider
        self.capture = capture
        self.learningEngine = learningEngine
        self.clipboard = clipboard
        let ocr = ocr ?? OCRService(configuration: settings.ocrConfiguration)
        let pipeline = OCRCapturePipeline(capture: capture, ocr: ocr)
        captureCoordinator = CaptureCoordinator(pipeline: pipeline, clipboard: clipboard)
        resolver = CursorContextResolver(accessibility: accessibility, capture: capture, ocr: ocr)
        targetResolver = TargetOCRResolver(recognitionLanguages: ocr.recognitionLanguages)
        learningPanel = LearningPanelController(clipboard: clipboard, contextualWordTranslator: FoundationModelsWordTranslator())
        status = readyStatus
        refreshPermissions()
    }

    // MARK: Permissions and shortcuts

    func refreshPermissions() {
        isAccessibilityTrusted = accessibility.isTrusted
        isScreenCapturePermitted = capture.isPermitted
        isAbletonRunning = NSWorkspace.shared.runningApplications.contains { application in
            let name = application.localizedName?.lowercased() ?? ""
            let bundleID = application.bundleIdentifier?.lowercased() ?? ""
            return name.contains("ableton") || bundleID.contains("ableton")
        }
    }

    func askForAccessibility() {
        accessibility.requestPermission()
        refreshPermissions()
        status = isAccessibilityTrusted ? "Accessibility is available." : "Enable Pandi in System Settings → Privacy & Security → Accessibility."
    }

    func askForScreenCapture() {
        capture.requestPermission()
        refreshPermissions()
        status = isScreenCapturePermitted ? "Screen Recording is available." : "Enable Pandi in System Settings → Privacy & Security → Screen Recording."
    }

    /// Names the keys for the three main commands as they are set now.
    var readyStatus: String {
        func keys(_ command: PandiCommand) -> String {
            settings.shortcuts[command]?.label ?? "The \(command.name) menu item"
        }
        return "Ready. \(keys(.learnUnderCursor)) learns under the cursor; \(keys(.learnSelection)) learns highlighted text or a screen region; \(keys(.captureText)) copies selected text."
    }

    func setShortcutStates(_ states: [PandiCommand: ShortcutRegistrationState]) {
        shortcutStates = states
    }

    func shortcutState(for command: PandiCommand) -> ShortcutRegistrationState {
        shortcutStates[command] ?? .notRegistered
    }

    // MARK: Modules

    var activeModuleLabel: String {
        "\(modules.activeModule.icon) \(modules.activeModule.name)"
    }

    @discardableResult
    func activateModule(_ id: ModuleID) -> Bool {
        let previousModuleID = modules.activeModuleID
        let activated = modules.activate(id)
        if activated {
            if previousModuleID != modules.activeModuleID { invalidateLearningForModuleChange() }
            status = "Active learning module: \(activeModuleLabel)."
        }
        return activated
    }

    func setModuleEnabled(_ enabled: Bool, id: ModuleID) {
        let previousModuleID = modules.activeModuleID
        modules.setEnabled(enabled, for: id)
        if previousModuleID != modules.activeModuleID { invalidateLearningForModuleChange() }
    }

    func importModule(from url: URL) {
        do {
            let module = try modules.importModule(from: url)
            status = "Module imported: \(module.icon) \(module.name)."
        } catch {
            status = error.localizedDescription
        }
    }

    func deleteModule(_ id: ModuleID) {
        let previousModuleID = modules.activeModuleID
        do {
            try modules.delete(id)
            if previousModuleID != modules.activeModuleID { invalidateLearningForModuleChange() }
            status = "Module deleted."
        } catch {
            status = error.localizedDescription
        }
    }

    // MARK: Commands

    func perform(_ command: PandiCommand) {
        switch command {
        case .learnUnderCursor: learnUnderCursor()
        case .learnSelection: learnSelection()
        case .captureText: captureText(.standard)
        case .learnClipboard: learnClipboard()
        case .captureLastSelection: captureLastSelection()
        case .captureWithoutLineBreaks: captureText(CaptureTextOptions(keepLineBreaks: false))
        case .captureWithLineBreaks: captureText(CaptureTextOptions(keepLineBreaks: true))
        case .captureWithSpeech: captureText(CaptureTextOptions(speak: true))
        case .readBarcode: readBarcode()
        case .stopSpeaking: stopSpeaking()
        case .toggleAdditiveClipboard: toggleAdditiveClipboard()
        case .clearAdditiveClipboard: clearAdditiveClipboard()
        case .learnScreenRegion: learnScreenRegion()
        }
    }

    /// Option–Space: AX-first perception at the pointer, then a learning card.
    func learnUnderCursor() {
        let knowledge = modules.knowledge(for: modules.activeModuleID)
        inspectionGeneration += 1
        let generation = inspectionGeneration
        let pointer = CoordinateSpace.globalScreenPoint()
        learningPanel.dismiss()
        refreshPermissions()
        status = "Inspecting at \(Int(pointer.x)), \(Int(pointer.y))…"

        guard isAccessibilityTrusted else {
            report("Learn Under Cursor needs Accessibility access. Enable Pandi in System Settings → Privacy & Security → Accessibility.", near: pointer)
            return
        }

        Task {
            let result = await resolver.resolve(at: pointer)
            guard generation == inspectionGeneration else { return }
            record(InspectionRecord(result: result, pointer: pointer))
            status = "Result from \(result.context.primarySource.rawValue) at (\(Int(pointer.x)), \(Int(pointer.y)))."

            let anchor = result.context.elementBounds ?? CGRect(x: pointer.x - 8, y: pointer.y - 8, width: 16, height: 16)
            guard let text = result.context.primaryText else {
                let selectionKeys = settings.shortcuts[.learnSelection]?.label ?? "Learn Selection"
                learningPanel.show(.message("No text found under the pointer. Try \(selectionKeys) and drag around the text."), moduleLabel: activeModuleLabel, near: anchor)
                return
            }
            await learn(
                text,
                source: .cursor,
                anchor: anchor,
                generation: generation,
                knowledge: knowledge
            )
        }
    }

    /// Shift–Command–1: read the highlighted editor text first, then fall back
    /// to a rectangle selection when the focused app exposes no native text.
    func learnSelection() {
        let application = ApplicationContext.current
        let knowledge = modules.knowledge(for: modules.activeModuleID)
        let pointer = CoordinateSpace.globalScreenPoint()
        learningPanel.dismiss()
        inspectionGeneration += 1
        let generation = inspectionGeneration

        guard selectedTextProvider.isTrusted else {
            beginLearningRegion(application: application, knowledge: knowledge)
            return
        }

        status = "Checking the highlighted text…"
        Task {
            let selection = await selectedTextProvider.selection(in: application)
            guard generation == inspectionGeneration else { return }
            let route = SelectionFirstRoute.resolve(accessibilityTrusted: true, selection: selection)
            guard case let .native(selection) = route else {
                beginLearningRegion(application: application, knowledge: knowledge)
                return
            }

            let context = selection.context
            let useContext = context.map {
                ContextualWordPlanner.isEligible(context: $0, targetLanguage: knowledge.targetLanguage)
            } ?? false
            let needsContext = LearningContextExtractor.isEligibleEnglishFocus(selection.text) && !useContext
            let notice = needsContext ? contextualUnavailableNotice(targetLanguage: knowledge.targetLanguage) : nil
            let anchor = selection.anchor ?? CGRect(x: pointer.x - 8, y: pointer.y - 8, width: 16, height: 16)
            await learn(
                selection.text,
                source: .nativeSelection,
                anchor: anchor,
                generation: generation,
                knowledge: knowledge,
                context: useContext ? context : nil,
                intent: useContext ? .contextualWord : .ordinary,
                contextualNotice: notice
            )
        }
    }

    /// Opens the established screen-region learning flow without first
    /// checking for a native text selection.
    func learnScreenRegion() {
        beginLearningRegion(application: .current, knowledge: modules.knowledge(for: modules.activeModuleID))
    }

    private func beginLearningRegion(application: ApplicationContext, knowledge: ModuleKnowledge) {
        beginSelection(named: "Learn Screen Region") { [weak self] region, generation in
            guard let self else { return }
            guard let capture = await captureSelection(
                region: region,
                intent: .learning,
                generation: generation,
                applicationContext: application,
                moduleID: knowledge.moduleID
            ) else {
                if generation == inspectionGeneration {
                    learningPanel.show(.message(status), moduleLabel: activeModuleLabel, near: region)
                }
                return
            }
            guard capture.hasUsableText else {
                learningPanel.show(.message("No text found in the selected region."), moduleLabel: activeModuleLabel, near: region)
                return
            }

            let possibleContext = await contextualOCRContext(for: capture, selectedRegion: region, application: application)
            guard generation == inspectionGeneration else { return }
            let useContext = possibleContext.map {
                ContextualWordPlanner.isEligible(context: $0, targetLanguage: knowledge.targetLanguage)
            } ?? false
            let context = useContext ? possibleContext : nil
            let text = context?.focusText ?? capture.text
            let containsFocusCandidate = LearningContextExtractor.isEligibleEnglishFocus(capture.text) ||
                LearningContextExtractor.uniqueEnglishFocus(in: capture.text) != nil
            let notice = containsFocusCandidate && !useContext
                ? contextualUnavailableNotice(targetLanguage: knowledge.targetLanguage)
                : nil
            await learn(
                text,
                source: .targetSelection,
                anchor: capture.frame?.region ?? region,
                generation: generation,
                knowledge: knowledge,
                context: context,
                intent: context == nil ? .ordinary : .contextualWord,
                contextualNotice: notice
            )
        }
    }

    /// Shift–Command–2: select a region, copy its text, and record it in the
    /// inspector as a `targetOCR` result. The plain command shows the Capture
    /// Text mode keys; its variants fix one option instead.
    func captureText(_ options: CaptureTextOptions) {
        let toggles = options == .standard ? captureModeToggles() : []
        beginSelection(named: "Capture Text", modeToggles: toggles) { [weak self] region, generation in
            await self?.captureText(in: region, options: options, generation: generation)
        }
    }

    /// Captures the previous selection again without dragging.
    func captureLastSelection() {
        learningPanel.dismiss()
        inspectionGeneration += 1
        refreshPermissions()
        let pointer = CoordinateSpace.globalScreenPoint()
        guard let region = lastSelectionRegion else {
            report("Capture Last Selection needs a previous selection. Use Capture Text first.", near: pointer)
            return
        }
        guard isScreenCapturePermitted else {
            report("Capture Last Selection needs Screen Recording access. Enable Pandi in System Settings → Privacy & Security → Screen Recording.", near: pointer)
            return
        }
        let generation = inspectionGeneration
        Task { await captureText(in: region, options: .standard, generation: generation) }
    }

    private func captureText(in region: CGRect, options: CaptureTextOptions, generation: Int) async {
        let center = CGPoint(x: region.midX, y: region.midY)
        guard let capture = await captureSelection(region: region, intent: .clipboard, generation: generation) else {
            if generation == inspectionGeneration { report(status, near: center) }
            return
        }
        guard capture.hasUsableText else {
            report("Capture Text found no text in the selected region.", near: center)
            return
        }
        let keepLineBreaks = options.keepLineBreaks ?? settings.keepLineBreaks
        let text = keepLineBreaks ? capture.text : CapturedTextFormatter.joiningLines(capture.text)
        deliver(text, speak: options.speak ?? settings.speakCapturedText, near: center)
    }

    /// Read QR/Bar Code: select a region and copy the codes' payloads.
    func readBarcode() {
        beginSelection(named: "Read QR/Bar Code") { [weak self] region, generation in
            guard let self else { return }
            let center = CGPoint(x: region.midX, y: region.midY)
            status = "Reading codes in the selection…"
            do {
                let frame = try await captureCoordinator.captureFrame(region: region)
                guard generation == inspectionGeneration else { return }
                let payloads = barcodeReader.payloads(in: frame)
                guard !payloads.isEmpty else {
                    report("No QR code or barcode found in the selected region.", near: center)
                    return
                }
                deliver(payloads.joined(separator: "\n"), speak: false, near: center)
            } catch {
                guard generation == inspectionGeneration else { return }
                report("Read QR/Bar Code failed: \(error.localizedDescription)", near: center)
            }
        }
    }

    func stopSpeaking() {
        speaker.stop()
        status = "Stopped speaking."
    }

    func toggleAdditiveClipboard() {
        settings.additiveClipboard.toggle()
        let message = settings.additiveClipboard
            ? "Additive Clipboard is on: captures are added to the clipboard."
            : "Additive Clipboard is off."
        status = message
        notices.send(HUDNotice(kind: .info, text: message, location: CoordinateSpace.globalScreenPoint()))
    }

    func clearAdditiveClipboard() {
        additiveHistory.clear()
        let message = "Additive Clipboard history cleared. The next capture starts a new collection."
        status = message
        notices.send(HUDNotice(kind: .info, text: message, location: CoordinateSpace.globalScreenPoint()))
    }

    /// Called after Command–V in another app when Clear Automatically is on.
    func clearAdditiveClipboardAfterPaste() {
        guard settings.additiveClipboard, settings.clearAdditiveClipboardOnPaste else { return }
        additiveHistory.clear()
    }

    /// Copies captured text (adding it to the collection when Additive
    /// Clipboard is on), then speaks it, opens it as a link, and confirms it
    /// as the settings ask.
    private func deliver(_ text: String, speak: Bool, near center: CGPoint) {
        let isAdditive = settings.additiveClipboard
        // A plain capture ends any collection, so turning Additive Clipboard
        // on later starts fresh.
        if !isAdditive { additiveHistory.clear() }
        let clipboardText = isAdditive ? additiveHistory.append(text) : text
        do {
            try captureCoordinator.copy(clipboardText)
        } catch {
            report("Capture Text failed: \(error.localizedDescription)", near: center)
            return
        }
        status = isAdditive
            ? "Added \(text.count) characters to the clipboard (\(additiveHistory.entries.count) captures collected)."
            : "Copied \(text.count) characters to the clipboard."
        if settings.playSounds { CaptureSound.playSuccess() }
        if speak { speaker.speak(text, wordsPerMinute: settings.speechRate) }
        if settings.openLinksAutomatically, let url = LinkDetector.webURL(in: text) {
            NSWorkspace.shared.open(url)
        }
        if settings.showTextSniperConfirmation {
            let kind: HUDNotice.Kind = isAdditive ? .added(additiveHistory.entries.count) : .copied
            notices.send(HUDNotice(kind: kind, text: text, location: center))
        }
    }

    /// The keys that flip Capture Text options while its overlay shows.
    /// They change the settings, as the menu-bar checkmarks do.
    private func captureModeToggles() -> [SelectionModeToggle] {
        CaptureModeOption.allCases.compactMap { option in
            guard let combo = settings.captureModeKeys[option] else { return nil }
            let path: ReferenceWritableKeyPath<PandiSettings, Bool>
            switch option {
            case .keepLineBreaks: path = \.keepLineBreaks
            case .additiveClipboard: path = \.additiveClipboard
            case .textToSpeech: path = \.speakCapturedText
            }
            return SelectionModeToggle(
                title: option.title,
                combo: combo,
                isOn: { [settings] in settings[keyPath: path] },
                toggle: { [settings] in settings[keyPath: path].toggle() }
            )
        }
    }

    /// Learn Clipboard: a learning card for text the user copied, with no
    /// screen capture or Accessibility lookup. The card opens at the pointer.
    func learnClipboard() {
        learningPanel.dismiss()
        inspectionGeneration += 1
        let generation = inspectionGeneration
        let pointer = CoordinateSpace.globalScreenPoint()
        let anchor = CGRect(x: pointer.x - 8, y: pointer.y - 8, width: 16, height: 16)
        guard let text = clipboard.text()?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            status = "The clipboard has no text to learn."
            learningPanel.show(.message("The clipboard has no text to learn. Copy some text, then choose Learn Clipboard again."), moduleLabel: activeModuleLabel, near: anchor)
            return
        }
        status = "Learning clipboard text."
        Task { await learn(text, source: .clipboard, anchor: anchor, generation: generation) }
    }

    // MARK: Shared flow

    private func beginSelection(
        named name: String,
        modeToggles: [SelectionModeToggle] = [],
        onSelection: @escaping @MainActor (CGRect, Int) async -> Void
    ) {
        learningPanel.dismiss()
        inspectionGeneration += 1
        let generation = inspectionGeneration
        refreshPermissions()
        guard isScreenCapturePermitted else {
            report("\(name) needs Screen Recording access. Enable Pandi in System Settings → Privacy & Security → Screen Recording.", near: CoordinateSpace.globalScreenPoint())
            return
        }
        status = "\(name): drag around text. Press Escape to cancel."
        captureCoordinator.beginSelection(
            modeToggles: modeToggles,
            onSelection: { [weak self] region in
                self?.lastSelectionRegion = region
                Task { @MainActor in await onSelection(region, generation) }
            },
            onCancel: { [weak self] in
                self?.status = "\(name) cancelled. Ready."
            }
        )
    }

    /// Captures and recognizes `region`, records it in the inspector, and
    /// returns the capture, or nil when it failed or was superseded.
    private func captureSelection(
        region: CGRect,
        intent: CaptureIntent,
        generation: Int,
        applicationContext: ApplicationContext? = nil,
        moduleID: ModuleID? = nil
    ) async -> TextCaptureResult? {
        status = "Recognizing selected text…"
        let request = CaptureRequest(
            source: .selectedRegion,
            intent: intent,
            moduleID: moduleID ?? modules.activeModuleID,
            applicationContext: applicationContext ?? .current
        )
        do {
            let capture = try await captureCoordinator.capture(request: request, region: region)
            guard generation == inspectionGeneration else { return nil }
            let result = targetResolver.resolve(capture: capture, selection: region)
            record(InspectionRecord(result: result, textCapture: capture, pointer: result.context.cursorPosition, fallbackRegion: region))
            status = "Result from targetOCR for \(region.debugDescription)."
            return capture
        } catch {
            guard generation == inspectionGeneration else { return nil }
            let result = targetResolver.failure(selection: region, applicationName: request.applicationContext?.applicationName)
            record(InspectionRecord(result: result, pointer: result.context.cursorPosition, fallbackRegion: region))
            status = "The selected region could not be read: \(error.localizedDescription)"
            return nil
        }
    }

    /// Learns from a bounded neighboring ROI only for Learn Selection. Copy
    /// and Capture Last Selection continue using the exact user-drawn region.
    private func contextualOCRContext(
        for selectedCapture: TextCaptureResult,
        selectedRegion: CGRect,
        application: ApplicationContext
    ) async -> LearningTextContext? {
        if let context = LearningContextExtractor.contextFromOCR(
            selectedText: selectedCapture.text,
            selectionBounds: selectedRegion,
            blocks: selectedCapture.blocks,
            provenance: .selectedRegion
        ), HanText.containsHan(context.text) {
            return context
        }

        guard let pid = application.processIdentifier,
              selectedRegion.width <= 900, selectedRegion.height <= 500 else { return nil }
        let width = max(600, selectedRegion.width + 80)
        let height = max(220, selectedRegion.height + 80)
        let roi = CGRect(
            x: selectedRegion.midX - width / 2,
            y: selectedRegion.midY - height / 2,
            width: width,
            height: height
        )
        let request = CaptureRequest(
            source: .selectedRegion,
            intent: .learning,
            moduleID: selectedCapture.moduleID,
            applicationContext: application
        )
        do {
            let nearby = try await captureCoordinator.captureContext(
                request: request,
                region: roi,
                anchor: CGPoint(x: selectedRegion.midX, y: selectedRegion.midY),
                windowOwnerPID: pid
            )
            guard let context = LearningContextExtractor.contextFromOCR(
                selectedText: selectedCapture.text,
                selectionBounds: selectedRegion,
                blocks: nearby.blocks
            ), HanText.containsHan(context.text) else { return nil }
            return context
        } catch {
            return nil
        }
    }

    private func learn(
        _ text: String,
        source: LearningSource,
        anchor: CGRect,
        generation: Int,
        knowledge: ModuleKnowledge? = nil,
        context: LearningTextContext? = nil,
        intent: LearningIntent = .ordinary,
        contextualNotice: String? = nil
    ) async {
        let request = LearningRequest(
            text: text,
            knowledge: knowledge ?? modules.knowledge(for: modules.activeModuleID),
            source: source,
            context: context,
            intent: intent,
            contextualNotice: contextualNotice
        )
        do {
            let response = try await learningEngine.process(request)
            guard generation == inspectionGeneration else { return }
            learningPanel.show(.result(response), moduleLabel: activeModuleLabel, near: anchor)
            PandiLog.learning.debug("Learning card: \(response.glossaryMatches.count) glossary matches, language \(response.detectedLanguage ?? "—", privacy: .public)")
        } catch {
            guard generation == inspectionGeneration else { return }
            learningPanel.show(.message("Pandi could not analyse this text: \(error.localizedDescription)"), moduleLabel: activeModuleLabel, near: anchor)
        }
    }

    private func contextualUnavailableNotice(targetLanguage: String) -> String {
        guard LanguageCode.base(targetLanguage) == "zh" else {
            return "Contextual word learning currently requires a Chinese target module."
        }
        return "Context unavailable. Showing a word-only translation."
    }

    private func invalidateLearningForModuleChange() {
        inspectionGeneration += 1
        learningPanel.dismiss()
    }

    /// Puts a problem in the status line and on the HUD.
    private func report(_ message: String, near location: CGPoint) {
        status = message
        notices.send(HUDNotice(kind: .problem, text: message, location: location))
    }

    private func record(_ inspection: InspectionRecord) {
        lastInspection = inspection
        if settings.debugLogging { log(inspection.result) }
    }

    private func log(_ result: PerceptionResult) {
        let context = result.context
        let logger = PandiLog.perception
        logger.debug("context application=\(context.application, privacy: .public) role=\(context.role ?? "—", privacy: .public) source=\(context.primarySource.rawValue, privacy: .public) confidence=\(context.confidence)")
        logger.debug("primaryText=\(context.primaryText ?? "—", privacy: .private) displayValue=\(context.displayValue ?? "—", privacy: .private)")
        logger.debug("helpText=\(context.helpText ?? "—", privacy: .private) rawValue=\(context.rawValueDescription ?? "—", privacy: .private)")
        for block in result.blocks {
            logger.debug("OCR block \(block.confidence): \(block.text.replacingOccurrences(of: "\n", with: " / "), privacy: .private) @ \(block.bounds.debugDescription, privacy: .public)")
        }
    }
}
