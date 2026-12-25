import AppKit

/// An option that a key flips while the selection overlay is showing, such
/// as Capture Text's Keep Line Breaks (Command–L).
struct SelectionModeToggle {
    let title: String
    let combo: KeyCombo
    let isOn: @MainActor () -> Bool
    let toggle: @MainActor () -> Void
}

@MainActor
final class TargetSelectionController: NSObject {
    private var windows: [TargetSelectionWindow] = []
    private var selectionCompletion: ((CGRect) -> Void)?
    private var cancellation: (() -> Void)?
    private var modeToggles: [SelectionModeToggle] = []

    var isActive: Bool { !windows.isEmpty }

    func begin(
        modeToggles: [SelectionModeToggle] = [],
        onSelection: @escaping (CGRect) -> Void,
        onCancel: @escaping () -> Void
    ) {
        cancel(notify: false)
        selectionCompletion = onSelection
        cancellation = onCancel
        self.modeToggles = modeToggles

        for screen in NSScreen.screens {
            let window = TargetSelectionWindow(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            window.screenForSelection = screen
            window.level = .screenSaver
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.hidesOnDeactivate = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            let view = TargetSelectionView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.onSelection = { [weak self, weak window] localRect in
                guard let self, let window else { return }
                let globalRect = CoordinateSpace.appKitRectToGlobalScreen(localRect, screen: screen)
                self.finish(window: window, selection: globalRect)
            }
            view.onCancel = { [weak self] in self?.cancel() }
            view.onKeyDown = { [weak self] event in self?.handleModeKey(event) ?? false }
            view.modeLines = modeLines()
            window.contentView = view
            windows.append(window)
        }

        windows.forEach { $0.orderFrontRegardless() }
        windows.first?.makeKeyAndOrderFront(nil)
        windows.first?.makeFirstResponder(windows.first?.contentView)
        NSCursor.crosshair.set()
    }

    func cancel() {
        cancel(notify: true)
    }

    /// Flips the option bound to the pressed key and redraws its indicator.
    private func handleModeKey(_ event: NSEvent) -> Bool {
        guard let toggle = modeToggles.first(where: { $0.combo.matches(event) }) else { return false }
        toggle.toggle()
        let lines = modeLines()
        for window in windows {
            (window.contentView as? TargetSelectionView)?.modeLines = lines
        }
        return true
    }

    private func modeLines() -> [String] {
        modeToggles.map { "\($0.combo.symbols)  \($0.title): \($0.isOn() ? "On" : "Off")" }
    }

    private func cancel(notify: Bool) {
        guard !windows.isEmpty || selectionCompletion != nil else { return }
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        selectionCompletion = nil
        modeToggles = []
        let handler = cancellation
        cancellation = nil
        NSCursor.arrow.set()
        if notify { handler?() }
    }

    private func finish(window: TargetSelectionWindow, selection: CGRect) {
        guard selection.width >= 4, selection.height >= 4 else {
            cancel()
            return
        }
        let handler = selectionCompletion
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        selectionCompletion = nil
        cancellation = nil
        modeToggles = []
        NSCursor.arrow.set()
        handler?(selection)
    }
}

private final class TargetSelectionWindow: NSPanel {
    var screenForSelection: NSScreen?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class TargetSelectionView: NSView {
    var onSelection: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?
    /// Returns true when the key flipped a mode option.
    var onKeyDown: ((NSEvent) -> Bool)?
    var modeLines: [String] = [] {
        didSet { needsDisplay = true }
    }

    private var dragStart: CGPoint?
    private var selection: CGRect?

    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        NSColor.black.withAlphaComponent(0.38).setFill()
        if let selection, !selection.isEmpty {
            let bounds = self.bounds
            let top = CGRect(x: bounds.minX, y: selection.maxY, width: bounds.width, height: max(0, bounds.maxY - selection.maxY))
            let bottom = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: max(0, selection.minY - bounds.minY))
            let left = CGRect(x: bounds.minX, y: selection.minY, width: max(0, selection.minX - bounds.minX), height: selection.height)
            let right = CGRect(x: selection.maxX, y: selection.minY, width: max(0, bounds.maxX - selection.maxX), height: selection.height)
            for rect in [top, bottom, left, right] where !rect.isEmpty { rect.fill() }
            NSColor.white.withAlphaComponent(0.10).setFill()
            selection.fill()
            NSColor.white.setStroke()
            let path = NSBezierPath(rect: selection.insetBy(dx: 0.5, dy: 0.5))
            path.lineWidth = 1.5
            path.stroke()
        } else {
            bounds.fill()
        }
        drawModeLines()
        context.restoreGState()
    }

    /// The Capture Text options and their keys, near the top of the screen.
    private func drawModeLines() {
        guard !modeLines.isEmpty else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let strings = modeLines.map { NSAttributedString(string: $0, attributes: attributes) }
        let lineHeight: CGFloat = 18
        let width = (strings.map { $0.size().width }.max() ?? 0) + 28
        let height = CGFloat(strings.count) * lineHeight + 16
        let panel = CGRect(x: bounds.midX - width / 2, y: bounds.maxY - 90 - height, width: width, height: height)
        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(roundedRect: panel, xRadius: 10, yRadius: 10).fill()
        for (index, string) in strings.enumerated() {
            let y = panel.maxY - 8 - CGFloat(index + 1) * lineHeight + 2
            string.draw(at: CGPoint(x: panel.minX + 14, y: y))
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        dragStart = point
        selection = CGRect(origin: point, size: .zero)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStart else { return }
        let point = convert(event.locationInWindow, from: nil)
        selection = CGRect(
            x: min(dragStart.x, point.x),
            y: min(dragStart.y, point.y),
            width: abs(point.x - dragStart.x),
            height: abs(point.y - dragStart.y)
        )
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let selection else { onCancel?(); return }
        dragStart = nil
        onSelection?(selection)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onCancel?()
        } else if onKeyDown?(event) == true {
            return
        } else {
            super.keyDown(with: event)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        onKeyDown?(event) == true || super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}
