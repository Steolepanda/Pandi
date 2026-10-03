import AppKit

@MainActor
final class TargetSelectionController: NSObject {
    private var windows: [TargetSelectionWindow] = []
    private var selectionCompletion: ((CGRect) -> Void)?
    private var cancellation: (() -> Void)?

    var isActive: Bool { !windows.isEmpty }

    func begin(onSelection: @escaping (CGRect) -> Void, onCancel: @escaping () -> Void) {
        cancel(notify: false)
        selectionCompletion = onSelection
        cancellation = onCancel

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

    private func cancel(notify: Bool) {
        guard !windows.isEmpty || selectionCompletion != nil else { return }
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        selectionCompletion = nil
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
        context.restoreGState()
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
        } else {
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}
