import AppKit

/// Brief "Copied: …" confirmation shown on the display where text was captured.
@MainActor
final class CopyConfirmationHUD {
    private var panel: NSPanel?
    private var dismissal: DispatchWorkItem?

    /// - Parameter region: the captured Quartz global rectangle.
    func show(text: String, region: CGRect) {
        dismissal?.cancel()
        let visualText = text.replacingOccurrences(of: "\n", with: " ↩ ")
        let label = NSTextField(labelWithString: "Copied: \(visualText.prefix(80))\(visualText.count > 80 ? "…" : "")")
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.frame = NSRect(x: 18, y: 10, width: 324, height: 24)

        let background = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 360, height: 44))
        background.material = .hudWindow
        background.appearance = NSAppearance(named: .darkAqua)
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.addSubview(label)

        let panel = NSPanel(
            contentRect: background.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.ignoresMouseEvents = true
        panel.contentView = background
        if let screen = CoordinateSpace.screen(containing: CGPoint(x: region.midX, y: region.midY)) {
            panel.setFrameOrigin(NSPoint(x: screen.frame.midX - 180, y: screen.frame.minY + 80))
        }
        self.panel?.orderOut(nil)
        self.panel = panel
        panel.orderFrontRegardless()

        let dismissal = DispatchWorkItem { [weak self, weak panel] in
            MainActor.assumeIsolated {
                panel?.orderOut(nil)
                if self?.panel === panel { self?.panel = nil }
            }
        }
        self.dismissal = dismissal
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: dismissal)
    }
}
