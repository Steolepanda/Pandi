import AppKit
import CoreGraphics

enum ContextSource: String {
    case accessibility
    case visionOCR
    case accessibilityPlusOCR
    case targetOCR
}

enum ContextConfidence: String {
    case high
    case medium
    case low
    case unknown
}

struct AXHierarchyNode: Identifiable {
    let id = UUID()
    let role: String?
    let subrole: String?
    let title: String?
    let elementDescription: String?
    let value: String?
    let roleDescription: String?
    let childCount: Int

    var summary: String {
        let label = [role, subrole, title, elementDescription, value]
            .compactMap { $0?.isEmpty == false ? $0 : nil }
            .joined(separator: " | ")
        return label.isEmpty ? "(no exposed attributes)" : label
    }
}

struct AXElementSnapshot {
    let applicationName: String?
    let pid: pid_t?
    let role: String?
    let subrole: String?
    let title: String?
    let elementDescription: String?
    let help: String?
    let value: String?
    let identifier: String?
    let roleDescription: String?
    let position: CGPoint?
    let size: CGSize?
    let enabled: Bool?
    let focused: Bool?
    let selected: Bool?
    let rawAttributes: [String: String]
    let hierarchy: [AXHierarchyNode]

    var bounds: CGRect? {
        guard let position, let size else { return nil }
        return CGRect(origin: position, size: size)
    }

    var summary: String {
        let lines = [
            "application: \(applicationName ?? "—")",
            "pid: \(pid.map(String.init) ?? "—")",
            "role: \(role ?? "—")",
            "subrole: \(subrole ?? "—")",
            "title: \(title ?? "—")",
            "description: \(elementDescription ?? "—")",
            "help: \(help ?? "—")",
            "value: \(value ?? "—")",
            "identifier: \(identifier ?? "—")",
            "role description: \(roleDescription ?? "—")",
            "position: \(position.map(String.init(describing:)) ?? "—")",
            "size: \(size.map(String.init(describing:)) ?? "—")",
            "enabled: \(enabled.map(String.init) ?? "—")",
            "focused: \(focused.map(String.init) ?? "—")",
            "selected: \(selected.map(String.init) ?? "—")"
        ]
        return lines.joined(separator: "\n")
    }
}

struct OCRTextObservation: Identifiable {
    let id = UUID()
    let text: String
    let confidence: Float
    /// Bounding box in global Quartz screen coordinates, in points.
    let boundingBox: CGRect
    /// Same box normalized to the captured ROI, with a top-left origin for diagnostics.
    let normalizedCaptureBox: CGRect
}

struct OCRTextBlock: Identifiable {
    let id = UUID()
    let observations: [OCRTextObservation]
    let text: String
    let bounds: CGRect
    let confidence: Float
    let coherence: Float
}

enum AXElementKind: String {
    case menuItem
    case textField
    case staticText
    case button
    case parameter
    case group
    case unknown
}

struct AXSemanticFields {
    let kind: AXElementKind
    let primaryText: String?
    let helpText: String?
    let rawValueDescription: String?
    let primarySource: ContextSource
}

struct CursorContext {
    let application: String
    let role: String?
    let subrole: String?
    let primaryText: String?
    let displayValue: String?
    let helpText: String?
    let rawValueDescription: String?
    let rawAttributes: [String: String]
    let elementBounds: CGRect?
    let cursorPosition: CGPoint
    let primarySource: ContextSource
    let valueSource: ContextSource?
    let confidence: Float

    var conciseSummary: String {
        var lines: [String] = []
        if let primaryText, !primaryText.isEmpty { lines.append(primaryText) }
        if let displayValue, !displayValue.isEmpty { lines.append(displayValue) }
        if let helpText, !helpText.isEmpty { lines.append(helpText) }
        return lines.isEmpty ? "No semantic text recognized." : lines.joined(separator: "\n")
    }
}

struct CaptureFrame {
    let image: CGImage
    let region: CGRect
    let displayBounds: CGRect
    /// Bounds of the window that constrained an automatic ROI, if any.
    let ownerWindowBounds: CGRect?
}
