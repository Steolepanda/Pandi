import AppKit
import ApplicationServices
import PandiCore

struct SelectedTextSnapshot: Sendable {
    let text: String
    let context: LearningTextContext?
    let anchor: CGRect?
}

enum SelectionFirstRoute {
    case native(SelectedTextSnapshot)
    case screenRegion

    static func resolve(accessibilityTrusted: Bool, selection: SelectedTextSnapshot?) -> Self {
        guard accessibilityTrusted,
              let selection,
              !selection.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .screenRegion }
        return .native(selection)
    }
}

protocol SelectedTextProviding: Sendable {
    var isTrusted: Bool { get }
    func selection(in application: ApplicationContext) async -> SelectedTextSnapshot?
}

/// Reads the focused app's existing selection without changing its focus,
/// keyboard, or pasteboard. AX calls run off the main actor and use short
/// per-element messaging timeouts.
final class AXSelectedTextProvider: SelectedTextProviding, @unchecked Sendable {
    var isTrusted: Bool { AXIsProcessTrusted() }

    func selection(in application: ApplicationContext) async -> SelectedTextSnapshot? {
        guard let pid = application.processIdentifier,
              pid != ProcessInfo.processInfo.processIdentifier else { return nil }
        return await Task.detached(priority: .userInitiated) {
            self.readSelection(pid: pid)
        }.value
    }

    private func readSelection(pid: pid_t) -> SelectedTextSnapshot? {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.35)
        guard let element = focusedElement(in: application) else { return nil }
        AXUIElementSetMessagingTimeout(element, 0.35)
        var owner: pid_t = 0
        guard AXUIElementGetPid(element, &owner) == .success, owner == pid else { return nil }
        guard copiedString(kAXSubroleAttribute, from: element) != kAXSecureTextFieldSubrole as String else { return nil }

        guard let range = copiedRange(kAXSelectedTextRangeAttribute, from: element),
              range.location >= 0, range.length > 0 else { return nil }
        guard let selected = copiedString(kAXSelectedTextAttribute, from: element),
              !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (selected as NSString).length == range.length else { return nil }

        let anchor = copiedRect(for: range, from: element) ?? elementBounds(element)
        let context = readContext(range: range, selectedText: selected, from: element)
        guard let finalFocus = focusedElement(in: application),
              CFEqual(element, finalFocus),
              let finalRange = copiedRange(kAXSelectedTextRangeAttribute, from: element),
              finalRange.location == range.location, finalRange.length == range.length,
              copiedString(kAXSelectedTextAttribute, from: element) == selected else { return nil }
        return SelectedTextSnapshot(text: selected, context: context, anchor: anchor)
    }

    private func focusedElement(in application: AXUIElement) -> AXUIElement? {
        var focusedValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            application,
            kAXFocusedUIElementAttribute as CFString,
            &focusedValue
        ) == .success,
        let focusedValue,
        CFGetTypeID(focusedValue) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(focusedValue, to: AXUIElement.self)
    }

    private func readContext(range: CFRange, selectedText: String, from element: AXUIElement) -> LearningTextContext? {
        guard range.length <= LearningContextExtractor.maximumFocusLength,
              let characterCount = copiedInteger(kAXNumberOfCharactersAttribute, from: element),
              characterCount > 0, range.location >= 0, range.length > 0,
              range.location <= characterCount, range.length <= characterCount - range.location else { return nil }

        let half = (LearningContextExtractor.maximumContextLength - range.length) / 2
        let start = max(0, range.location - half)
        let end = min(characterCount, start + LearningContextExtractor.maximumContextLength)
        let requested = CFRange(location: start, length: end - start)
        guard let surrounding = copiedString(for: requested, from: element),
              let selectedCheck = copiedString(for: range, from: element), selectedCheck == selectedText,
              let rangeCheck = copiedRange(kAXSelectedTextRangeAttribute, from: element),
              rangeCheck.location == range.location, rangeCheck.length == range.length else { return nil }

        let localRange = NSRange(location: range.location - start, length: range.length)
        return LearningContextExtractor.extract(
            from: surrounding,
            focusRange: localRange,
            provenance: .accessibility
        )
    }

    private func copiedString(_ attribute: String, from element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private func copiedInteger(_ attribute: String, from element: AXUIElement) -> Int? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let number = value as? NSNumber else { return nil }
        return number.intValue
    }

    private func copiedRange(_ attribute: String, from element: AXUIElement) -> CFRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let axValue = unsafeDowncast(value, to: AXValue.self)
        guard AXValueGetType(axValue) == .cfRange else { return nil }
        var range = CFRange()
        return AXValueGetValue(axValue, .cfRange, &range) ? range : nil
    }

    private func copiedString(for range: CFRange, from element: AXUIElement) -> String? {
        var mutableRange = range
        guard let parameter = AXValueCreate(.cfRange, &mutableRange) else { return nil }
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXStringForRangeParameterizedAttribute as CFString,
            parameter,
            &result
        ) == .success else { return nil }
        return result as? String
    }

    private func copiedRect(for range: CFRange, from element: AXUIElement) -> CGRect? {
        var mutableRange = range
        guard let parameter = AXValueCreate(.cfRange, &mutableRange) else { return nil }
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            parameter,
            &result
        ) == .success,
        let result,
        CFGetTypeID(result) == AXValueGetTypeID() else { return nil }
        let axValue = unsafeDowncast(result, to: AXValue.self)
        guard AXValueGetType(axValue) == .cgRect else { return nil }
        var rect = CGRect.zero
        return AXValueGetValue(axValue, .cgRect, &rect) ? rect : nil
    }

    private func elementBounds(_ element: AXUIElement) -> CGRect? {
        guard let position = copiedPoint(kAXPositionAttribute, from: element),
              let size = copiedSize(kAXSizeAttribute, from: element) else { return nil }
        return CGRect(origin: position, size: size)
    }

    private func copiedPoint(_ attribute: String, from element: AXUIElement) -> CGPoint? {
        guard let value = copiedAXValue(attribute, from: element), AXValueGetType(value) == .cgPoint else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value, .cgPoint, &point) ? point : nil
    }

    private func copiedSize(_ attribute: String, from element: AXUIElement) -> CGSize? {
        guard let value = copiedAXValue(attribute, from: element), AXValueGetType(value) == .cgSize else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value, .cgSize, &size) ? size : nil
    }

    private func copiedAXValue(_ attribute: String, from element: AXUIElement) -> AXValue? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXValue.self)
    }
}
