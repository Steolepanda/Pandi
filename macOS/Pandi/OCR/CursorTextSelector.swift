import CoreGraphics

struct OCRSelection {
    let block: OCRTextBlock
    let score: Double
}

struct CursorTextSelector {
    func select(blocks: [OCRTextBlock], pointer: CGPoint) -> OCRSelection? {
        guard let best = blocks.max(by: { score($0, pointer: pointer) < score($1, pointer: pointer) }) else { return nil }
        return OCRSelection(block: best, score: score(best, pointer: pointer))
    }

    func score(_ block: OCRTextBlock, pointer: CGPoint) -> Double {
        let bounds = block.bounds
        if bounds.insetBy(dx: -10, dy: -10).contains(pointer) {
            return 120 + Double(block.confidence) * 12 + Double(block.coherence) * 20
        }

        let verticalGap: CGFloat
        if pointer.y < bounds.minY {
            verticalGap = bounds.minY - pointer.y
        } else if pointer.y > bounds.maxY {
            verticalGap = pointer.y - bounds.maxY
        } else {
            verticalGap = 0
        }
        let horizontalDistance = abs(pointer.x - bounds.midX)
        var result = 90.0
        result -= min(Double(verticalGap), 240) * 0.30
        result -= min(Double(horizontalDistance), 420) * 0.10
        if pointer.y >= bounds.maxY && verticalGap <= 42 { result += 28 }
        if bounds.minX...bounds.maxX ~= pointer.x { result += 18 }
        result += Double(block.confidence) * 10
        result += Double(block.coherence) * 18
        return result
    }
}
