import AppKit
import Combine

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
    @Published var status = "Ready. Option–Space learns under the cursor; Shift–Command–1 learns a selection; Shift–Command–2 copies selected text."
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
    private let capture: ScreenCapturing
    private let captureCoordinator: CaptureCoordinator
    private let resolver: CursorContextResolver
    private let targetResolver: TargetOCRResolver
    private let learningEngine: LearningEngine
    private let learningPanel: LearningPanelController
    private let clipboard: ClipboardProviding
    private var inspectionGeneration = 0

    init(
        settings: PandiSettings = PandiSettings(),
        modules: ModuleManager = ModuleManager(),
        accessibility: AccessibilityProviding = AccessibilityManager(),
        capture: ScreenCapturing = ScreenCaptureService(),
        ocr: TextRecognizing = OCRService(),
        clipboard: ClipboardProviding = ClipboardService(),
        learningEngine: LearningEngine = LocalLearningEngine()
    ) {
        self.settings = settings
        self.modules = modules
        self.accessibility = accessibility
        self.capture = capture
        self.learningEngine = learningEngine
        self.clipboard = clipboard
        let pipeline = OCRCapturePipeline(capture: capture, ocr: ocr)
        captureCoordinator = CaptureCoordinator(pipeline: pipeline, clipboard: clipboard)
        resolver = CursorContextResolver(accessibility: accessibility, capture: capture, ocr: ocr)
        targetResolver = TargetOCRResolver(recognitionLanguages: ocr.recognitionLanguages)
        learningPanel = LearningPanelController(clipboard: clipboard)
        status = "Ready. \(settings.learnUnderCursorShortcut.label) learns under the cursor; Shift–Command–1 learns a selection; Shift–Command–2 copies selected text."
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
        let activated = modules.activate(id)
        if activated { status = "Active learning module: \(activeModuleLabel)." }
        return activated
    }

    func setModuleEnabled(_ enabled: Bool, id: ModuleID) {
        modules.setEnabled(enabled, for: id)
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
        do {
            try modules.delete(id)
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
        case .captureText: captureText()
        case .learnClipboard: learnClipboard()
        }
    }

    /// Option–Space: AX-first perception at the pointer, then a learning card.
    func learnUnderCursor() {
        inspectionGeneration += 1
        let generation = inspectionGeneration
        let pointer = CoordinateSpace.globalScreenPoint()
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
                learningPanel.show(.message("No text found under the pointer. Try Shift–Command–1 and drag around the text."), moduleLabel: activeModuleLabel, near: anchor)
                return
            }
            await learn(text, source: .cursor, anchor: anchor, generation: generation)
        }
    }

    /// Shift–Command–1: select a region, recognize it, and show a learning card.
    func learnSelection() {
        beginSelection(named: "Learn") { [weak self] region, generation in
            guard let self else { return }
            // The card is only shown after capture so it can never appear in
            // the captured pixels.
            guard let capture = await captureSelection(region: region, intent: .learning, generation: generation) else {
                if generation == inspectionGeneration {
                    learningPanel.show(.message(status), moduleLabel: activeModuleLabel, near: region)
                }
                return
            }
            guard capture.hasUsableText else {
                learningPanel.show(.message("No text found in the selected region."), moduleLabel: activeModuleLabel, near: region)
                return
            }
            await learn(capture.text, source: .targetSelection, anchor: capture.frame?.region ?? region, generation: generation)
        }
    }

    /// Shift–Command–2: select a region, copy its text, and record it in the
    /// inspector as a `targetOCR` result.
    func captureText() {
        beginSelection(named: "Capture Text") { [weak self] region, generation in
            guard let self else { return }
            let center = CGPoint(x: region.midX, y: region.midY)
            guard let capture = await captureSelection(region: region, intent: .clipboard, generation: generation) else {
                if generation == inspectionGeneration { report(status, near: center) }
                return
            }
            guard capture.hasUsableText else {
                report("Capture Text found no text in the selected region.", near: center)
                return
            }
            do {
                try captureCoordinator.copy(capture)
                status = "Copied \(capture.text.count) characters to the clipboard."
                if settings.showTextSniperConfirmation {
                    notices.send(HUDNotice(kind: .copied, text: capture.text, location: center))
                }
            } catch {
                report("Capture Text failed: \(error.localizedDescription)", near: center)
            }
        }
    }

    /// Learn Clipboard: a learning card for text the user copied, with no
    /// screen capture or Accessibility lookup. The card opens at the pointer.
    func learnClipboard() {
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
        onSelection: @escaping @MainActor (CGRect, Int) async -> Void
    ) {
        refreshPermissions()
        guard isScreenCapturePermitted else {
            report("\(name) needs Screen Recording access. Enable Pandi in System Settings → Privacy & Security → Screen Recording.", near: CoordinateSpace.globalScreenPoint())
            return
        }
        learningPanel.dismiss()
        inspectionGeneration += 1
        let generation = inspectionGeneration
        status = "\(name): drag around text. Press Escape to cancel."
        captureCoordinator.beginSelection(
            onSelection: { region in
                Task { @MainActor in await onSelection(region, generation) }
            },
            onCancel: { [weak self] in
                self?.status = "\(name) cancelled. Ready."
            }
        )
    }

    /// Captures and recognizes `region`, records it in the inspector, and
    /// returns the capture, or nil when it failed or was superseded.
    private func captureSelection(region: CGRect, intent: CaptureIntent, generation: Int) async -> TextCaptureResult? {
        status = "Recognizing selected text…"
        let request = CaptureRequest(
            source: .selectedRegion,
            intent: intent,
            moduleID: modules.activeModuleID,
            applicationContext: .current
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

    private func learn(_ text: String, source: LearningSource, anchor: CGRect, generation: Int) async {
        let request = LearningRequest(
            text: text,
            knowledge: modules.knowledge(for: modules.activeModuleID),
            applicationContext: .current,
            source: source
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
