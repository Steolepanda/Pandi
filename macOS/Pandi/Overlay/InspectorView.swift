import SwiftUI

struct InspectorView: View {
    @ObservedObject var coordinator: InspectionCoordinator
    @ObservedObject var settings: PandiSettings
    @ObservedObject var modules: ModuleManager

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Pandi Inspector").font(.title2.weight(.semibold))
                        Text("Build 5 · screen-aware language learning").foregroundStyle(.secondary)
                    }
                    Spacer()
                    HStack(spacing: 8) {
                        ForEach([PandiCommand.learnUnderCursor, .learnSelection, .learnScreenRegion, .captureText, .learnClipboard], id: \.self) { command in
                            Button(command.title) { coordinator.perform(command) }
                        }
                    }
                }

                Text(coordinator.status)
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))

                HStack(spacing: 8) {
                    PermissionBadge(label: "Accessibility", granted: coordinator.isAccessibilityTrusted)
                    PermissionBadge(label: "Screen Recording", granted: coordinator.isScreenCapturePermitted)
                    PermissionBadge(label: "Ableton", granted: coordinator.isAbletonRunning)
                }

                GroupBox("Global shortcuts") {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(ShortcutDefinition.definitions(from: settings.shortcuts), id: \.identifier) { definition in
                            ShortcutStatusRow(
                                label: definition.label,
                                title: definition.command.name,
                                state: coordinator.shortcutState(for: definition.command)
                            )
                        }
                        HStack(spacing: 8) {
                            Button("Change Shortcuts…") {
                                NSApp.sendAction(#selector(AppDelegate.showSettings), to: nil, from: nil)
                            }
                            .controlSize(.small)
                            Text("Option–Space is also the default in ChatGPT, Raycast, and Alfred.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.top, 3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 3)
                }

                HStack {
                    Button("Request Accessibility") { coordinator.askForAccessibility() }
                    Button("Request Screen Recording") { coordinator.askForScreenCapture() }
                    Button("Refresh") { coordinator.refreshPermissions() }
                    Spacer()
                    Button("Settings…") {
                        NSApp.sendAction(#selector(AppDelegate.showSettings), to: nil, from: nil)
                    }
                }
                .controlSize(.small)

                GroupBox("Learning module") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Active")
                                .foregroundStyle(.secondary)
                            Text(coordinator.activeModuleLabel)
                            Spacer()
                            Menu("Switch") {
                                ForEach(modules.enabledModules, id: \.id) { module in
                                    Button {
                                        coordinator.activateModule(module.id)
                                    } label: {
                                        if module.id == modules.activeModuleID {
                                            Label("\(module.icon) \(module.name)", systemImage: "checkmark")
                                        } else {
                                            Text("\(module.icon) \(module.name)")
                                        }
                                    }
                                }
                            }
                        }
                        Divider()
                        ForEach(modules.modules, id: \.id) { module in
                            HStack(spacing: 8) {
                                Text("\(module.icon) \(module.name)")
                                if module.isBuiltIn {
                                    Text("Built-in")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                if !module.glossary.isEmpty {
                                    Text("\(module.glossary.count) terms")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Toggle(
                                    "Enabled",
                                    isOn: Binding(
                                        get: { module.isEnabled },
                                        set: { coordinator.setModuleEnabled($0, id: module.id) }
                                    )
                                )
                                .labelsHidden()
                                .disabled(module.id == ModuleManager.generalID)
                                if !module.isBuiltIn {
                                    Button("Delete") { coordinator.deleteModule(module.id) }
                                        .controlSize(.small)
                                }
                            }
                        }
                        ForEach(modules.validationMessages, id: \.self) { message in
                            Label(message, systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(.vertical, 3)
                }

                Text("Add Module… is available from the Pandi menu-bar menu. Modules are data-only packages; they cannot execute code.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let inspection = coordinator.lastInspection {
                    ContextSummaryView(context: inspection.context)
                    if let snapshot = inspection.result.snapshot {
                        AccessibilityDetailsView(snapshot: snapshot)
                    }
                } else {
                    GroupBox("CursorContext") {
                        Text("No inspection yet.").foregroundStyle(.secondary).padding(.vertical, 5)
                    }
                }

                Toggle("Show OCR diagnostics", isOn: $settings.showDiagnostics)
                Toggle("Debug logging (unified log, text redacted by default)", isOn: $settings.debugLogging)
                Toggle("Show confirmation after Capture Text", isOn: $settings.showTextSniperConfirmation)

                if settings.showDiagnostics,
                   let inspection = coordinator.lastInspection,
                   let image = inspection.captureImage,
                   let region = inspection.captureRegion {
                    OCRDiagnosticView(
                        image: image,
                        observations: inspection.result.observations,
                        blocks: inspection.result.blocks,
                        candidates: inspection.result.valueCandidates,
                        region: region,
                        pointer: inspection.pointer,
                        source: inspection.context.primarySource.rawValue
                    )
                }
            }
            .padding(18)
        }
        .frame(minWidth: 700, minHeight: 650)
    }
}

private struct ContextSummaryView: View {
    let context: CursorContext

    var body: some View {
        GroupBox("CursorContext") {
            VStack(alignment: .leading, spacing: 8) {
                field("application", context.application)
                field("role", context.role ?? "—")
                field("subrole", context.subrole ?? "—")
                Divider()
                field("primaryText", context.primaryText ?? "—")
                field("displayValue", context.displayValue ?? "—")
                field("helpText", context.helpText ?? "—")
                field("rawValueDescription", context.rawValueDescription ?? "—")
                Divider()
                field("primarySource", context.primarySource.rawValue)
                field("valueSource", context.valueSource?.rawValue ?? "—")
                field("confidence", String(format: "%.2f", context.confidence))
                field("elementBounds", context.elementBounds?.debugDescription ?? "—")
                field("cursorPosition", context.cursorPosition.debugDescription)
            }
            .padding(.vertical, 4)
        }
    }

    private func field(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label).foregroundStyle(.secondary).frame(width: 155, alignment: .leading)
            Text(value).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(.callout, design: .monospaced))
    }
}

private struct AccessibilityDetailsView: View {
    let snapshot: AXElementSnapshot

    var body: some View {
        GroupBox("Raw Accessibility Diagnostics") {
            VStack(alignment: .leading, spacing: 7) {
                Text(snapshot.summary)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !snapshot.rawAttributes.isEmpty {
                    Divider()
                    Text("Raw attributes").font(.caption.weight(.semibold))
                    ForEach(snapshot.rawAttributes.keys.sorted(), id: \.self) { key in
                        Text("\(key): \(snapshot.rawAttributes[key] ?? "—")")
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
                if !snapshot.hierarchy.isEmpty {
                    Divider()
                    Text("Parent hierarchy").font(.caption.weight(.semibold))
                    ForEach(Array(snapshot.hierarchy.enumerated()), id: \.offset) { index, node in
                        Text("\(index): \(node.summary) · children=\(node.childCount)")
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }
}

private struct PermissionBadge: View {
    let label: String
    let granted: Bool

    var body: some View {
        Label(label, systemImage: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .foregroundStyle(granted ? .green : .orange)
            .font(.caption)
    }
}

private struct OCRDiagnosticView: View {
    let image: NSImage
    let observations: [OCRTextObservation]
    let blocks: [OCRTextBlock]
    let candidates: [DisplayValueCandidate]
    let region: CGRect
    let pointer: CGPoint
    let source: String

    var body: some View {
        GroupBox("OCR diagnostic · \(source)") {
            VStack(alignment: .leading, spacing: 7) {
                Text("Source: \(source) · region: \(region.debugDescription) · pointer: \(pointer.debugDescription)")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                GeometryReader { proxy in
                    let transform = AspectFitTransform(
                        imageSize: image.size,
                        containerSize: proxy.size
                    )
                    ZStack(alignment: .topLeading) {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(width: proxy.size.width, height: proxy.size.height)
                        ForEach(observations) { observation in
                            let box = transform.rect(forNormalizedCaptureBox: observation.normalizedCaptureBox)
                            Rectangle()
                                .stroke(.red, lineWidth: 1)
                                .frame(
                                    width: box.width,
                                    height: box.height
                                )
                                .position(
                                    x: box.midX,
                                    y: box.midY
                                )
                        }
                    }
                }
                .frame(height: 220)
                if !blocks.isEmpty {
                    Text("OCR blocks").font(.caption.weight(.semibold))
                    ForEach(blocks) { block in
                        Text("[\(String(format: "%.2f", block.confidence)) / coherence \(String(format: "%.2f", block.coherence))] \(block.text.replacingOccurrences(of: "\n", with: " / "))")
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
                if !candidates.isEmpty {
                    Text("Display-value candidates").font(.caption.weight(.semibold))
                    ForEach(candidates) { candidate in
                        Text("[\(String(format: "%.1f", candidate.score))] \(candidate.text) · \(candidate.reason)")
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }
}

private struct ShortcutStatusRow: View {
    let label: String
    let title: String
    let state: ShortcutRegistrationState

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: state == .registered ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(state == .registered ? .green : .orange)
            Text(label)
                .font(.system(.caption, design: .monospaced))
                .frame(width: 210, alignment: .leading)
            Text(title)
            Text(state.message)
                .foregroundStyle(.secondary)
            Spacer()
        }
    }
}
