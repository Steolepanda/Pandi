import AppKit
import CoreGraphics
import Foundation
import PandiCore

enum CaptureSource: String, Codable, CaseIterable {
    case cursor
    case selectedRegion
    case accessibility
}

enum CaptureIntent: String, Codable, CaseIterable {
    case clipboard
    case cursorContext
    case learning
}

struct CaptureRequest {
    let source: CaptureSource
    let intent: CaptureIntent
    let moduleID: ModuleID?
    let applicationContext: ApplicationContext?

    init(
        source: CaptureSource,
        intent: CaptureIntent,
        moduleID: ModuleID? = nil,
        applicationContext: ApplicationContext? = nil
    ) {
        self.source = source
        self.intent = intent
        self.moduleID = moduleID
        self.applicationContext = applicationContext
    }
}

struct ApplicationContext: Codable, Equatable, Sendable {
    let bundleIdentifier: String?
    let applicationName: String?
    var processIdentifier: pid_t? = nil

    static var current: ApplicationContext {
        let application = NSWorkspace.shared.frontmostApplication
        return ApplicationContext(
            bundleIdentifier: application?.bundleIdentifier,
            applicationName: application?.localizedName,
            processIdentifier: application?.processIdentifier
        )
    }
}

struct CaptureDiagnostics: Equatable {
    let region: CGRect
    let observationCount: Int
    let blockCount: Int
    let recognitionLanguages: [String]
}

struct TextCaptureResult {
    let text: String
    let confidence: Float?
    let bounds: CGRect?
    let source: CaptureSource
    let timestamp: Date
    let applicationContext: ApplicationContext?
    let moduleID: ModuleID?
    let diagnostics: CaptureDiagnostics?
    let observations: [OCRTextObservation]
    let blocks: [OCRTextBlock]
    let frame: CaptureFrame?

    var hasUsableText: Bool {
        !text.isEmpty
    }
}

enum CaptureError: LocalizedError, Equatable {
    case screenRecordingPermissionUnavailable
    case captureFailed
    case clipboardEmpty
    case clipboardWriteFailed
    case unsupportedIntent(CaptureIntent)

    var errorDescription: String? {
        switch self {
        case .screenRecordingPermissionUnavailable:
            return "Screen Recording permission is unavailable."
        case .captureFailed:
            return "The selected screen region could not be captured."
        case .clipboardEmpty:
            return "No usable text was detected."
        case .clipboardWriteFailed:
            return "The recognized text could not be copied to the clipboard."
        case let .unsupportedIntent(intent):
            return "The capture intent \(intent.rawValue) is not available yet."
        }
    }
}

struct OCRTextPostProcessor {
    func text(from blocks: [OCRTextBlock]) -> String {
        normalize(blocks.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n"))
    }

    func normalize(_ rawText: String) -> String {
        let lines = rawText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return lines.joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

protocol ClipboardProviding {
    func copy(_ text: String) throws
    /// The clipboard's plain text, read only when the user asks to learn it.
    func text() -> String?
}

final class ClipboardService: ClipboardProviding {
    private let pasteboard: NSPasteboard

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    func copy(_ text: String) throws {
        let value = OCRTextPostProcessor().normalize(text)
        guard !value.isEmpty else { throw CaptureError.clipboardEmpty }

        pasteboard.clearContents()
        guard pasteboard.setString(value, forType: .string) else {
            throw CaptureError.clipboardWriteFailed
        }
    }

    func text() -> String? {
        pasteboard.string(forType: .string)
    }
}
