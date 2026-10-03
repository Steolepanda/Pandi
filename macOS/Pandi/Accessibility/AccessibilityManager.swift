import AppKit
import ApplicationServices

protocol AccessibilityProviding: Sendable {
    var isTrusted: Bool { get }
    @discardableResult func requestPermission() -> Bool
    func snapshot(at point: CGPoint) -> AXElementSnapshot?
}

/// Stateless apart from the immutable system-wide element, which the AX API
/// allows to be queried from any thread.
final class AccessibilityManager: AccessibilityProviding, @unchecked Sendable {
    private let systemElement = AXUIElementCreateSystemWide()

    var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    @discardableResult
    func requestPermission() -> Bool {
        // "AXTrustedCheckOptionPrompt" is the value of kAXTrustedCheckOptionPrompt,
        // spelled out because the imported global is not concurrency-safe.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    func snapshot(at point: CGPoint) -> AXElementSnapshot? {
        guard isTrusted else { return nil }

        var element: AXUIElement?
        let error = AXUIElementCopyElementAtPosition(systemElement, Float(point.x), Float(point.y), &element)
        guard error == .success, let element else { return nil }

        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        let app = NSRunningApplication(processIdentifier: pid)
        return makeSnapshot(element: element, applicationName: app?.localizedName, pid: pid)
    }

    private func makeSnapshot(element: AXUIElement, applicationName: String?, pid: pid_t) -> AXElementSnapshot {
        var hierarchy: [AXHierarchyNode] = []
        var cursor: AXUIElement? = element
        for _ in 0..<5 {
            guard let current = cursor else { break }
            hierarchy.append(node(for: current))
            cursor = copiedElementAttribute(kAXParentAttribute, from: current)
        }

        return AXElementSnapshot(
            applicationName: applicationName,
            pid: pid,
            role: copiedStringAttribute(kAXRoleAttribute, from: element),
            subrole: copiedStringAttribute(kAXSubroleAttribute, from: element),
            title: copiedStringAttribute(kAXTitleAttribute, from: element),
            elementDescription: copiedStringAttribute(kAXDescriptionAttribute, from: element),
            help: copiedStringAttribute(kAXHelpAttribute, from: element),
            value: copiedStringAttribute(kAXValueAttribute, from: element),
            identifier: copiedStringAttribute("AXIdentifier", from: element),
            roleDescription: copiedStringAttribute(kAXRoleDescriptionAttribute, from: element),
            position: copiedPointAttribute(kAXPositionAttribute, from: element),
            size: copiedSizeAttribute(kAXSizeAttribute, from: element),
            enabled: copiedBoolAttribute(kAXEnabledAttribute, from: element),
            focused: copiedBoolAttribute(kAXFocusedAttribute, from: element),
            selected: copiedBoolAttribute(kAXSelectedAttribute, from: element),
            rawAttributes: rawAttributes(for: element),
            hierarchy: hierarchy
        )
    }

    private func rawAttributes(for element: AXUIElement) -> [String: String] {
        let attributes = [
            kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute,
            kAXDescriptionAttribute, kAXHelpAttribute, kAXValueAttribute,
            "AXIdentifier", kAXRoleDescriptionAttribute, kAXPositionAttribute,
            kAXSizeAttribute, kAXEnabledAttribute, kAXFocusedAttribute,
            kAXSelectedAttribute
        ]
        var result: [String: String] = [:]
        for attribute in attributes {
            if let description = copiedAttributeDescription(attribute, from: element) {
                result[attribute] = description
            }
        }
        return result
    }

    private func node(for element: AXUIElement) -> AXHierarchyNode {
        let childCount: Int
        if let children = copiedArrayAttribute(kAXChildrenAttribute, from: element) {
            childCount = children.count
        } else {
            childCount = 0
        }
        return AXHierarchyNode(
            role: copiedStringAttribute(kAXRoleAttribute, from: element),
            subrole: copiedStringAttribute(kAXSubroleAttribute, from: element),
            title: copiedStringAttribute(kAXTitleAttribute, from: element),
            elementDescription: copiedStringAttribute(kAXDescriptionAttribute, from: element),
            value: copiedStringAttribute(kAXValueAttribute, from: element),
            roleDescription: copiedStringAttribute(kAXRoleDescriptionAttribute, from: element),
            childCount: childCount
        )
    }

    private func copiedValue(_ attribute: String, from element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        return error == .success ? value : nil
    }

    private func copiedStringAttribute(_ attribute: String, from element: AXUIElement) -> String? {
        guard let value = copiedValue(attribute, from: element) else { return nil }
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private func copiedAttributeDescription(_ attribute: String, from element: AXUIElement) -> String? {
        guard let value = copiedValue(attribute, from: element) else { return nil }
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        if CFGetTypeID(value) == AXValueGetTypeID() {
            let axValue = unsafeDowncast(value, to: AXValue.self)
            var point = CGPoint.zero
            if AXValueGetType(axValue) == .cgPoint, AXValueGetValue(axValue, .cgPoint, &point) {
                return String(describing: point)
            }
            var size = CGSize.zero
            if AXValueGetType(axValue) == .cgSize, AXValueGetValue(axValue, .cgSize, &size) {
                return String(describing: size)
            }
        }
        return String(describing: value)
    }

    private func copiedBoolAttribute(_ attribute: String, from element: AXUIElement) -> Bool? {
        guard let value = copiedValue(attribute, from: element) else { return nil }
        return (value as? NSNumber)?.boolValue
    }

    private func copiedPointAttribute(_ attribute: String, from element: AXUIElement) -> CGPoint? {
        guard let rawValue = copiedValue(attribute, from: element) else { return nil }
        guard CFGetTypeID(rawValue) == AXValueGetTypeID() else { return nil }
        let value = unsafeDowncast(rawValue, to: AXValue.self)
        var point = CGPoint.zero
        guard AXValueGetType(value) == .cgPoint, AXValueGetValue(value, .cgPoint, &point) else { return nil }
        return point
    }

    private func copiedSizeAttribute(_ attribute: String, from element: AXUIElement) -> CGSize? {
        guard let rawValue = copiedValue(attribute, from: element) else { return nil }
        guard CFGetTypeID(rawValue) == AXValueGetTypeID() else { return nil }
        let value = unsafeDowncast(rawValue, to: AXValue.self)
        var size = CGSize.zero
        guard AXValueGetType(value) == .cgSize, AXValueGetValue(value, .cgSize, &size) else { return nil }
        return size
    }

    private func copiedElementAttribute(_ attribute: String, from element: AXUIElement) -> AXUIElement? {
        guard let value = copiedValue(attribute, from: element), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    private func copiedArrayAttribute(_ attribute: String, from element: AXUIElement) -> [Any]? {
        copiedValue(attribute, from: element) as? [Any]
    }
}
