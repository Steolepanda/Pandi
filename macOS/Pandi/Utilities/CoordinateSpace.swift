import CoreGraphics
import AppKit

struct AspectFitTransform: Equatable {
    let imageSize: CGSize
    let containerSize: CGSize

    var scale: CGFloat {
        guard imageSize.width > 0, imageSize.height > 0,
              containerSize.width > 0, containerSize.height > 0 else { return 0 }
        return min(containerSize.width / imageSize.width, containerSize.height / imageSize.height)
    }

    /// The actual rectangle occupied by an aspect-fit image, including its
    /// letterbox offsets inside the containing view.
    var imageFrame: CGRect {
        let fittedSize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(
            x: (containerSize.width - fittedSize.width) / 2,
            y: (containerSize.height - fittedSize.height) / 2,
            width: fittedSize.width,
            height: fittedSize.height
        )
    }

    func rect(forNormalizedCaptureBox normalized: CGRect) -> CGRect {
        let frame = imageFrame
        return CGRect(
            x: frame.minX + normalized.minX * frame.width,
            y: frame.minY + normalized.minY * frame.height,
            width: normalized.width * frame.width,
            height: normalized.height * frame.height
        )
    }
}

enum CoordinateSpace {
    static func clamp(_ rect: CGRect, to bounds: CGRect) -> CGRect {
        var result = rect
        if result.width > bounds.width { result.size.width = bounds.width }
        if result.height > bounds.height { result.size.height = bounds.height }
        result.origin.x = min(max(result.origin.x, bounds.minX), bounds.maxX - result.width)
        result.origin.y = min(max(result.origin.y, bounds.minY), bounds.maxY - result.height)
        return result.integral
    }

    static func globalScreenPoint() -> CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }

    /// Vision uses normalized coordinates with an origin at the lower-left.
    /// Pandi stores screen/ROI rectangles in top-left global coordinates.
    static func visionToGlobalScreen(_ normalized: CGRect, captureRegion: CGRect) -> CGRect {
        let topLeftNormalized = CGRect(
            x: normalized.minX,
            y: 1 - normalized.maxY,
            width: normalized.width,
            height: normalized.height
        )
        return CGRect(
            x: captureRegion.minX + topLeftNormalized.minX * captureRegion.width,
            y: captureRegion.minY + topLeftNormalized.minY * captureRegion.height,
            width: topLeftNormalized.width * captureRegion.width,
            height: topLeftNormalized.height * captureRegion.height
        )
    }

    static func globalScreenToCapture(_ rect: CGRect, captureRegion: CGRect) -> CGRect {
        CGRect(
            x: (rect.minX - captureRegion.minX) / captureRegion.width,
            y: (rect.minY - captureRegion.minY) / captureRegion.height,
            width: rect.width / captureRegion.width,
            height: rect.height / captureRegion.height
        )
    }

    /// Converts an AppKit screen-local rectangle (origin at the bottom-left of
    /// the selected NSScreen) into the Quartz global screen space used by AX,
    /// CGWindowList and ScreenCaptureKit in Pandi.
    static func appKitRectToGlobalScreen(_ rect: CGRect, screen: NSScreen) -> CGRect {
        let displayBounds = cgDisplayBounds(for: screen) ?? screen.frame
        return CGRect(
            x: displayBounds.minX + rect.minX,
            y: displayBounds.minY + displayBounds.height - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    /// Converts a Quartz global rectangle (top-left origin) into AppKit global
    /// window coordinates (bottom-left origin) on `screen`, e.g. for placing a
    /// panel next to captured text.
    static func globalScreenRectToAppKit(_ rect: CGRect, screen: NSScreen) -> CGRect {
        let displayBounds = cgDisplayBounds(for: screen) ?? screen.frame
        return globalScreenRectToAppKit(rect, displayBounds: displayBounds, screenFrame: screen.frame)
    }

    static func globalScreenRectToAppKit(_ rect: CGRect, displayBounds: CGRect, screenFrame: CGRect) -> CGRect {
        CGRect(
            x: screenFrame.minX + (rect.minX - displayBounds.minX),
            y: screenFrame.maxY - (rect.minY - displayBounds.minY) - rect.height,
            width: rect.width,
            height: rect.height
        )
    }

    /// The screen showing a Quartz global point, falling back to the main screen.
    @MainActor
    static func screen(containing globalPoint: CGPoint) -> NSScreen? {
        NSScreen.screens.first { cgDisplayBounds(for: $0)?.contains(globalPoint) == true } ?? NSScreen.main
    }

    static func cgDisplayBounds(for screen: NSScreen) -> CGRect? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        return CGDisplayBounds(CGDirectDisplayID(number.uint32Value))
    }
}

/// Screen-aware placement rules for the floating learning card. Kept pure so
/// the edge and small-display behavior can be covered by logic tests.
enum LearningCardPlacement {
    static func maximumHeight(in visibleFrame: CGRect, preferredHeight: CGFloat = 640, margin: CGFloat = 8) -> CGFloat {
        max(1, min(preferredHeight, visibleFrame.height - margin * 2))
    }

    static func origin(
        anchor: CGRect,
        cardSize: CGSize,
        visibleFrame: CGRect,
        gap: CGFloat = 8
    ) -> CGPoint {
        var result = CGPoint(x: anchor.minX, y: anchor.minY - gap - cardSize.height)
        if result.y < visibleFrame.minY + gap {
            result.y = anchor.maxY + gap
        }
        let safeFrame = visibleFrame.insetBy(dx: gap, dy: gap)
        return CoordinateSpace.clamp(CGRect(origin: result, size: cardSize), to: safeFrame).origin
    }

    static func clampedOrigin(_ origin: CGPoint, cardSize: CGSize, within visibleFrame: CGRect) -> CGPoint {
        CoordinateSpace.clamp(CGRect(origin: origin, size: cardSize), to: visibleFrame).origin
    }

    /// Ignores event jitter and treats a card as user-placed only after its
    /// window has visibly changed position.
    static func didMove(from start: CGPoint, to end: CGPoint) -> Bool {
        hypot(end.x - start.x, end.y - start.y) > 1
    }
}
