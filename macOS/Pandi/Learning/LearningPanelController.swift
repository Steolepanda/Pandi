import AppKit
import SwiftUI

/// Shows the learning card in a floating, non-activating panel next to the
/// text being learned. The frontmost app stays active; Escape, the close
/// button, or a click anywhere outside the card dismisses it.
@MainActor
final class LearningPanelController {
    private var panel: LearningPanel?
    private var model: LearningCardModel?
    private var anchor: CGRect = .zero
    private var outsideClickMonitor: Any?
    private var resizeObserver: NSObjectProtocol?
    /// Once the user moves the card, later updates keep their placement instead
    /// of snapping back to the anchor. Reset when the card is dismissed.
    private var hasUserMoved = false
    private let clipboard: ClipboardProviding

    init(clipboard: ClipboardProviding = ClipboardService()) {
        self.clipboard = clipboard
    }

    var isVisible: Bool { panel?.isVisible == true }

    /// Shows (or updates) the card for text at `anchor`, a Quartz global rect.
    func show(_ phase: LearningCardModel.Phase, moduleLabel: String, near anchor: CGRect) {
        self.anchor = anchor
        if let model, let panel, panel.isVisible {
            model.phase = phase
            model.moduleLabel = moduleLabel
            reposition()
            return
        }

        let model = LearningCardModel(phase: phase, moduleLabel: moduleLabel)
        model.onClose = { [weak self] in self?.dismiss() }
        model.onCopy = { [weak self] text in try? self?.clipboard.copy(text) }
        model.onDragEnded = { [weak self] didMove in
            if didMove { self?.hasUserMoved = true }
            self?.reposition()
        }
        self.model = model

        let hosting = NSHostingController(rootView: LearningCardView(model: model))
        hosting.sizingOptions = [.preferredContentSize]
        let panel = LearningPanel(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 160),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isMovable = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentViewController = hosting
        panel.onCancel = { [weak self] in self?.dismiss() }
        self.panel = panel

        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition() }
        }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            // Global monitors only see clicks delivered to other apps, so any
            // event here is outside the card.
            MainActor.assumeIsolated { self?.dismiss() }
        }

        reposition()
        panel.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        model?.pronunciation.stop()
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
        outsideClickMonitor = nil
        resizeObserver = nil
        hasUserMoved = false
        panel?.orderOut(nil)
        panel = nil
        model = nil
    }

    /// Keeps the card's top edge just below the anchor, or above it when
    /// there is no room below, clamped to the visible screen area. A card the
    /// user placed themselves keeps that placement.
    private func reposition() {
        guard let panel else { return }
        let center = CGPoint(x: anchor.midX, y: anchor.midY)
        guard let anchorScreen = CoordinateSpace.screen(containing: center) else { return }
        let screen = hasUserMoved ? (panel.screen ?? anchorScreen) : anchorScreen
        let maximumHeight = LearningCardPlacement.maximumHeight(in: screen.visibleFrame)
        if model?.maximumCardHeight != maximumHeight {
            model?.maximumCardHeight = maximumHeight
        }

        if hasUserMoved {
            let origin = LearningCardPlacement.clampedOrigin(
                panel.frame.origin,
                cardSize: panel.frame.size,
                within: screen.visibleFrame
            )
            if origin != panel.frame.origin { panel.setFrameOrigin(origin) }
            return
        }
        let anchorRect = CoordinateSpace.globalScreenRectToAppKit(anchor, screen: screen)
        let origin = LearningCardPlacement.origin(
            anchor: anchorRect,
            cardSize: panel.frame.size,
            visibleFrame: screen.visibleFrame
        )
        panel.setFrameOrigin(origin)
    }
}

private final class LearningPanel: NSPanel {
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}
