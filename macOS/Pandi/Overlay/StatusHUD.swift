import AppKit

/// A short message for the HUD: a copy confirmation, or a problem that the
/// user would otherwise only see in the inspector's status line. Pandi's
/// commands usually run while the inspector is closed.
struct HUDNotice: Equatable {
    enum Kind: Equatable {
        case copied
        case problem
    }

    let kind: Kind
    let text: String
    /// Quartz global point that picks the display to show the HUD on.
    let location: CGPoint
}

/// Brief, non-interactive confirmation shown at the bottom of the display
/// where the command ran. It never takes focus or blocks clicks.
@MainActor
final class StatusHUD {
    private var panel: NSPanel?
    private var dismissal: DispatchWorkItem?
    private static let maximumWidth: CGFloat = 420

    func show(_ notice: HUDNotice) {
        dismissal?.cancel()
        let message: String
        switch notice.kind {
        case .copied:
            let visualText = notice.text.replacingOccurrences(of: "\n", with: " ↩ ")
            message = "Copied: \(visualText.prefix(80))\(visualText.count > 80 ? "…" : "")"
        case .problem:
            message = notice.text
        }

        let icon = NSImageView(image: NSImage(
            systemSymbolName: notice.kind == .copied ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
            accessibilityDescription: nil
        ) ?? NSImage())
        icon.contentTintColor = notice.kind == .copied ? .systemGreen : .systemYellow
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)

        let label = NSTextField(wrappingLabelWithString: message)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        label.preferredMaxLayoutWidth = Self.maximumWidth - 64
        switch notice.kind {
        case .copied:
            label.maximumNumberOfLines = 1
            label.lineBreakMode = .byTruncatingTail
        case .problem:
            // Truncating line-break modes turn wrapping off, so problems wrap
            // by word and only the last visible line is truncated.
            label.maximumNumberOfLines = 3
            label.lineBreakMode = .byWordWrapping
            label.cell?.truncatesLastVisibleLine = true
        }

        let stack = NSStackView(views: [icon, label])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 11, left: 16, bottom: 11, right: 18)
        let size = stack.fittingSize
        let frame = NSRect(x: 0, y: 0, width: min(Self.maximumWidth, max(160, size.width)), height: max(44, size.height))

        let background = NSVisualEffectView(frame: frame)
        background.material = .hudWindow
        background.appearance = NSAppearance(named: .darkAqua)
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        stack.frame = background.bounds
        stack.autoresizingMask = [.width, .height]
        background.addSubview(stack)

        let panel = NSPanel(
            contentRect: frame,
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
        if let screen = CoordinateSpace.screen(containing: notice.location) {
            panel.setFrameOrigin(NSPoint(x: screen.frame.midX - frame.width / 2, y: screen.frame.minY + 80))
        }
        self.panel?.orderOut(nil)
        self.panel = panel
        panel.orderFrontRegardless()
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
            .announcement: message,
            .priority: NSAccessibilityPriorityLevel.high.rawValue
        ])

        let dismissal = DispatchWorkItem { [weak self, weak panel] in
            MainActor.assumeIsolated {
                panel?.orderOut(nil)
                if self?.panel === panel { self?.panel = nil }
            }
        }
        self.dismissal = dismissal
        // Problems take longer to read than a copy confirmation.
        DispatchQueue.main.asyncAfter(deadline: .now() + (notice.kind == .copied ? 1.8 : 3.5), execute: dismissal)
    }
}
