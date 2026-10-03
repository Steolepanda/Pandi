import Foundation
import CoreGraphics

struct HanStrokeData: Decodable, Sendable {
    let character: String
    let strokes: [String]
    let medians: [[[Double]]]

    var isValid: Bool {
        character.count == 1 && !strokes.isEmpty && strokes.count == medians.count
            && medians.allSatisfy { $0.count >= 2 && $0.allSatisfy { $0.count == 2 && $0.allSatisfy(\.isFinite) } }
    }
}

/// Indexed reads keep the 9,574-character data set off the main actor and
/// decode only the requested character. Nothing is downloaded at runtime.
actor HanStrokeStore {
    static let shared = HanStrokeStore()
    private let dataURL: URL?
    private let indexURL: URL?
    private var data: Data?
    private var index: [String: [Int]]?

    init(bundle: Bundle = .main) {
        dataURL = bundle.url(forResource: "HanStrokeData", withExtension: "jsonl")
        indexURL = bundle.url(forResource: "HanStrokeIndex", withExtension: "json")
    }

    init(dataURL: URL?, indexURL: URL?) {
        self.dataURL = dataURL
        self.indexURL = indexURL
    }

    func strokes(for character: String) throws -> HanStrokeData? {
        guard let dataURL, let indexURL else { throw LoadError.missingResource }
        if index == nil {
            index = try JSONDecoder().decode([String: [Int]].self, from: Data(contentsOf: indexURL))
        }
        guard let location = index?[character] else { return nil }
        if data == nil { data = try Data(contentsOf: dataURL, options: .mappedIfSafe) }
        guard let data, location.count == 2, location[0] >= 0, location[1] > 0,
              location[0] <= data.count, location[1] <= data.count - location[0] else {
            throw LoadError.invalidData
        }
        let record = data.subdata(in: location[0]..<(location[0] + location[1]))
        let result = try JSONDecoder().decode(HanStrokeData.self, from: record)
        guard result.character == character, result.isValid else { throw LoadError.invalidData }
        return result
    }

    enum LoadError: Error {
        case missingResource
        case invalidData
    }
}

/// The bundled SVG vocabulary consists of absolute M/L/Q/C/Z commands.
/// Malformed or unsupported paths fail explicitly instead of drawing a
/// partial, misleading stroke. The original coordinates use y = 900 at top.
enum HanStrokePath {
    static func parse(_ svg: String) -> CGPath? {
        let scanner = Scanner(string: svg)
        scanner.locale = Locale(identifier: "en_US_POSIX")
        scanner.charactersToBeSkipped = .whitespacesAndNewlines.union(CharacterSet(charactersIn: ","))
        let path = CGMutablePath()
        var hasStart = false

        func point() -> CGPoint? {
            guard let x = scanner.scanDouble(), let y = scanner.scanDouble(), x.isFinite, y.isFinite else { return nil }
            return CGPoint(x: x, y: 900 - y)
        }

        while !scanner.isAtEnd {
            guard let command = scanner.scanCharacters(from: .letters) else { return nil }
            switch command {
            case "M":
                guard let p = point() else { return nil }
                path.move(to: p)
                hasStart = true
            case "L":
                guard hasStart, let p = point() else { return nil }
                path.addLine(to: p)
            case "Q":
                guard hasStart, let control = point(), let end = point() else { return nil }
                path.addQuadCurve(to: end, control: control)
            case "C":
                guard hasStart, let c1 = point(), let c2 = point(), let end = point() else { return nil }
                path.addCurve(to: end, control1: c1, control2: c2)
            case "Z":
                guard hasStart else { return nil }
                path.closeSubpath()
            default:
                return nil
            }
        }
        return hasStart ? path : nil
    }
}

/// A writing schedule with a short pause between strokes. Longer strokes
/// take more time, and replaying creates a fresh start date in the view.
struct HanStrokeTimeline {
    let durations: [TimeInterval]
    let pause: TimeInterval = 0.18

    init(medians: [[[Double]]]) {
        durations = medians.map { points in
            let length = zip(points, points.dropFirst()).reduce(0.0) { total, pair in
                total + hypot(pair.1[0] - pair.0[0], pair.1[1] - pair.0[1])
            }
            return max(0.35, min(1.4, length / 650))
        }
    }

    var totalDuration: TimeInterval { durations.reduce(0, +) + Double(max(0, durations.count - 1)) * pause }

    func progress(at elapsed: TimeInterval) -> [Double] {
        // Avoid accumulated floating-point error leaving the last stroke
        // fractionally unfinished when showing the completed character.
        if elapsed >= totalDuration { return Array(repeating: 1, count: durations.count) }
        var start: TimeInterval = 0
        return durations.map { duration in
            defer { start += duration + pause }
            return min(1, max(0, (elapsed - start) / duration))
        }
    }
}
