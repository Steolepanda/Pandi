import Foundation

struct AXSemanticNormalizer {
    func normalize(_ snapshot: AXElementSnapshot) -> AXSemanticFields {
        let kind = classify(snapshot)
        let primaryText: String?
        switch kind {
        case .menuItem:
            primaryText = firstMeaningful(snapshot.title, snapshot.value)
        case .textField:
            primaryText = firstMeaningful(snapshot.value, snapshot.title, snapshot.elementDescription)
        case .staticText:
            primaryText = firstMeaningful(snapshot.title, snapshot.value, snapshot.elementDescription)
        case .button:
            primaryText = firstMeaningful(snapshot.title, snapshot.value, snapshot.elementDescription)
        case .parameter:
            // Ableton frequently puts the user-facing parameter name in description/help
            // while value contains an internal normalized number.
            primaryText = firstMeaningful(snapshot.title, snapshot.elementDescription, snapshot.help)
        case .group:
            primaryText = nonGeneric(firstMeaningful(snapshot.title, snapshot.elementDescription))
        case .unknown:
            primaryText = firstMeaningful(snapshot.title, snapshot.value, snapshot.elementDescription)
        }

        let help = distinctMeaningful(snapshot.help, excluding: [primaryText])
        // A menu item's AXValue is commonly the selected-state flag "0". For
        // controls, however, "0" is meaningful and must remain available as a
        // raw diagnostic value (for example, an LFO phase at zero).
        let rawValue: String?
        if kind == .menuItem, snapshot.value?.trimmingCharacters(in: .whitespacesAndNewlines) == "0" {
            rawValue = nil
        } else {
            rawValue = snapshot.value.flatMap { meaningful($0) }
        }
        return AXSemanticFields(
            kind: kind,
            primaryText: primaryText,
            helpText: help,
            rawValueDescription: rawValue,
            primarySource: .accessibility
        )
    }

    func classify(_ snapshot: AXElementSnapshot) -> AXElementKind {
        let role = (snapshot.role ?? "").lowercased()
        let subrole = (snapshot.subrole ?? "").lowercased()
        if role.contains("menuitem") { return .menuItem }
        if role.contains("textfield") || role.contains("textarea") { return .textField }
        if role.contains("statictext") { return .staticText }
        if role.contains("slider") || role.contains("dial") || role.contains("incrementor") || subrole.contains("parameter") {
            return .parameter
        }
        if role.contains("button") || role.contains("checkbox") || role.contains("radiobutton") || role.contains("combobox") {
            return .button
        }
        if role.contains("group") || role.contains("toolbar") || role.contains("window") { return .group }
        return .unknown
    }

    private func firstMeaningful(_ values: String?...) -> String? {
        values.compactMap { meaningful($0) }.first
    }

    private func distinctMeaningful(_ value: String?, excluding: [String?]) -> String? {
        guard let value = meaningful(value), !excluding.compactMap({ $0 }).contains(value) else { return nil }
        return value
    }

    private func meaningful(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func nonGeneric(_ value: String?) -> String? {
        guard let value else { return nil }
        let generic = ["axgroup", "group", "container", "window"]
        return generic.contains(value.lowercased()) ? nil : value
    }
}
