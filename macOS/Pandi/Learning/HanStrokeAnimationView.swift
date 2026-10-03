import SwiftUI

/// Native, offline stroke animation. The moving median is clipped to each
/// calligraphic outline so the ink follows the actual shape of the stroke.
@MainActor
struct HanStrokeAnimationView: View {
    let character: String
    let playbackID: UUID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var state: LoadState = .loading
    @State private var startedAt = Date()
    @State private var isPlaying = false
    @State private var motionRequested = false
    var onShowStrokes: () -> Void = {}

    private var motionReduced: Bool { reduceMotion && !motionRequested }

    private enum LoadState {
        case loading
        case ready(StrokeDrawing)
        case unavailable
        case failed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Stroke order · \(character)").font(.callout.weight(.medium))
                Spacer()
                if case .ready = state {
                    Button {
                        startedAt = Date()
                        isPlaying = true
                        motionRequested = true
                    } label: {
                        Label(motionReduced ? "Play strokes" : "Replay", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help("Replay stroke order")
                }
            }
            switch state {
            case .loading:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Loading strokes…").foregroundStyle(.secondary)
                }.frame(height: 152)
            case let .ready(drawing):
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: motionReduced || !isPlaying)) { context in
                    let elapsed = context.date.timeIntervalSince(startedAt)
                    let progress = drawing.timeline.progress(at: motionReduced || !isPlaying ? drawing.timeline.totalDuration : elapsed)
                    HStack(alignment: .center, spacing: 12) {
                        StrokeCanvas(drawing: drawing, progress: progress)
                            .frame(width: 152, height: 152)
                            .accessibilityLabel("Stroke order for \(character), \(drawing.outlines.count) strokes")
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(strokeNumber(progress)) / \(drawing.outlines.count) strokes")
                                .font(.callout).monospacedDigit()
                            Text(motionReduced ? "Reduce Motion is on. Use Play strokes to animate." : "Click the character again to hear it and replay.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .task(id: startedAt) {
                    guard !motionReduced else { isPlaying = false; return }
                    do {
                        try await Task.sleep(for: .seconds(drawing.timeline.totalDuration + 0.1))
                        isPlaying = false
                    } catch { }
                }
                .onAppear { onShowStrokes() }
                StrokeDataCredit()
            case .unavailable:
                Text("Stroke animation isn’t available for this character.")
                    .font(.callout).foregroundStyle(.secondary)
            case .failed:
                Text("The stroke data couldn’t be loaded.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
        .task(id: playbackID) {
            state = .loading
            motionRequested = false
            do {
                let data = try await HanStrokeStore.shared.strokes(for: character)
                guard !Task.isCancelled else { return }
                if let data, let drawing = StrokeDrawing(data: data) {
                    state = .ready(drawing)
                    startedAt = Date()
                    isPlaying = true
                } else {
                    state = .unavailable
                }
            } catch {
                guard !Task.isCancelled else { return }
                state = .failed
            }
        }
    }

    private func strokeNumber(_ progress: [Double]) -> Int {
        min(progress.count, progress.filter { $0 >= 1 }.count + 1)
    }
}

struct StrokeDrawing {
    let outlines: [Path]
    let medians: [Path]
    let timeline: HanStrokeTimeline

    init?(data: HanStrokeData) {
        guard data.isValid else { return nil }
        let parsed = data.strokes.compactMap(HanStrokePath.parse)
        guard parsed.count == data.strokes.count else { return nil }
        outlines = parsed.map { Path($0) }
        medians = data.medians.map { points in
            var path = Path()
            for (index, point) in points.enumerated() {
                let p = CGPoint(x: point[0], y: 900 - point[1])
                if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            return path
        }
        timeline = HanStrokeTimeline(medians: data.medians)
    }
}

private struct StrokeCanvas: View {
    let drawing: StrokeDrawing
    let progress: [Double]

    var body: some View {
        Canvas { context, size in
            let inset: CGFloat = 8
            let scale = (min(size.width, size.height) - inset * 2) / 1024
            var grid = Path()
            grid.move(to: CGPoint(x: size.width / 2, y: inset))
            grid.addLine(to: CGPoint(x: size.width / 2, y: size.height - inset))
            grid.move(to: CGPoint(x: inset, y: size.height / 2))
            grid.addLine(to: CGPoint(x: size.width - inset, y: size.height / 2))
            context.stroke(grid, with: .color(.secondary.opacity(0.2)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            context.translateBy(x: inset, y: inset)
            context.scaleBy(x: scale, y: scale)
            for index in drawing.outlines.indices {
                let outline = drawing.outlines[index]
                context.fill(outline, with: .color(.secondary.opacity(0.15)))
                let amount = progress[index]
                if amount >= 1 {
                    context.fill(outline, with: .color(.primary))
                } else if amount > 0 {
                    var ink = context
                    ink.clip(to: outline)
                    ink.stroke(
                        drawing.medians[index].trimmedPath(from: 0, to: amount),
                        with: .color(.accentColor),
                        style: StrokeStyle(lineWidth: 160, lineCap: .round, lineJoin: .round)
                    )
                }
            }
        }
        .background(.background.opacity(0.65), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.secondary.opacity(0.2)))
    }
}

private struct StrokeDataCredit: View {
    @State private var showsLicense = false

    var body: some View {
        Button("Stroke data: Make Me a Hanzi · Arphic") { showsLicense.toggle() }
            .font(.caption2)
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .popover(isPresented: $showsLicense) {
                ScrollView {
                    Text(licenseText)
                        .font(.caption).textSelection(.enabled)
                        .padding(12)
                }.frame(width: 360, height: 260)
            }
    }

    private var licenseText: String {
        guard let url = Bundle.main.url(forResource: "ARPHICPL", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "Arphic Public License" }
        return "Make Me a Hanzi stroke graphics. Freely redistributable under the Arphic Public License; provided without warranty.\n\n" + text
    }
}
