import AppKit
import CoreGraphics
import ScreenCaptureKit

protocol ScreenCapturing: Sendable {
    var isPermitted: Bool { get }
    @discardableResult func requestPermission() -> Bool
    /// Automatic cursor ROI: 600 × 220 points, primarily above the pointer.
    func capture(around point: CGPoint, windowOwnerPID: pid_t?) async -> CaptureFrame?
    /// Heuristic capture that may be constrained to the owning app's window.
    func capture(region: CGRect, anchor: CGPoint, windowOwnerPID: pid_t?) async -> CaptureFrame?
    /// Exact user-selected region, only clamped to its display.
    func captureExact(region: CGRect, anchor: CGPoint) async -> CaptureFrame?
}

final class ScreenCaptureService: ScreenCapturing {
    static let roiSize = CGSize(width: 600, height: 220)

    var isPermitted: Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    func requestPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    func capture(around point: CGPoint, windowOwnerPID: pid_t?) async -> CaptureFrame? {
        let requested = CGRect(
            x: point.x - Self.roiSize.width / 2,
            y: point.y - Self.roiSize.height,
            width: Self.roiSize.width,
            height: Self.roiSize.height
        )
        return await capture(region: requested, anchor: point, windowOwnerPID: windowOwnerPID)
    }

    func capture(region requested: CGRect, anchor: CGPoint, windowOwnerPID: pid_t?) async -> CaptureFrame? {
        let displayID = Self.displayID(containing: anchor)
        let displayBounds = CGDisplayBounds(displayID)
        let windowBounds = windowOwnerPID.flatMap { boundsOfWindow(ownedBy: $0, containing: anchor) }
        var boundedToWindow: CGRect?
        if let windowBounds {
            let intersection = requested.intersection(windowBounds)
            if !intersection.isNull && intersection.width >= 80 && intersection.height >= 60 {
                boundedToWindow = intersection
            }
        }
        let region = CoordinateSpace.clamp(boundedToWindow ?? requested, to: displayBounds)
        guard let image = await captureImage(region: region, displayID: displayID) else { return nil }
        return CaptureFrame(image: image, region: region, displayBounds: displayBounds, ownerWindowBounds: windowBounds)
    }

    /// Captures exactly the requested region. Text capture and Learn mode use
    /// this path so a user selection is never clipped to a window or expanded
    /// by the automatic cursor heuristics.
    func captureExact(region requested: CGRect, anchor: CGPoint) async -> CaptureFrame? {
        let displayID = Self.displayID(containing: anchor)
        let displayBounds = CGDisplayBounds(displayID)
        let region = CoordinateSpace.clamp(requested, to: displayBounds)
        guard !region.isNull, region.width > 0, region.height > 0 else { return nil }
        guard let image = await captureImage(region: region, displayID: displayID) else { return nil }
        return CaptureFrame(image: image, region: region, displayBounds: displayBounds, ownerWindowBounds: nil)
    }

    private static func displayID(containing point: CGPoint) -> CGDirectDisplayID {
        var displayID: CGDirectDisplayID = CGMainDisplayID()
        var displayCount: UInt32 = 0
        CGGetDisplaysWithPoint(point, 1, &displayID, &displayCount)
        return displayID
    }

    /// macOS 15.2+: direct global-rectangle capture.
    /// macOS 14.0–15.1: ScreenCaptureKit display filter with a source rect.
    /// macOS 13.x: CoreGraphics compatibility capture.
    private func captureImage(region: CGRect, displayID: CGDirectDisplayID) async -> CGImage? {
        if #available(macOS 15.2, *) {
            if let image = await captureWithScreenCaptureKitRect(region: region) { return image }
        }
        if #available(macOS 14.0, *) {
            return await captureWithScreenCaptureKitFilter(region: region, displayID: displayID)
        }
        return captureWithCompatibilityCoreGraphics(region: region)
    }

    private func captureWithCompatibilityCoreGraphics(region: CGRect) -> CGImage? {
        CGWindowListCreateImage(region, .optionOnScreenOnly, kCGNullWindowID, .bestResolution)
    }

    @available(macOS 15.2, *)
    private func captureWithScreenCaptureKitRect(region: CGRect) async -> CGImage? {
        await withCheckedContinuation { continuation in
            SCScreenshotManager.captureImage(in: region) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }

    @available(macOS 14.0, *)
    private func captureWithScreenCaptureKitFilter(region: CGRect, displayID: CGDirectDisplayID) async -> CGImage? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else { return nil }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let displayBounds = CGDisplayBounds(displayID)
            let scale = CGFloat(filter.pointPixelScale)
            let configuration = SCStreamConfiguration()
            // sourceRect is expressed in the display's own point space.
            configuration.sourceRect = region.offsetBy(dx: -displayBounds.minX, dy: -displayBounds.minY)
            configuration.width = max(1, Int((region.width * scale).rounded()))
            configuration.height = max(1, Int((region.height * scale).rounded()))
            configuration.showsCursor = false
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        } catch {
            PandiLog.capture.error("ScreenCaptureKit capture failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func boundsOfWindow(ownedBy pid: pid_t, containing point: CGPoint) -> CGRect? {
        guard let info = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else { return nil }
        let candidates = info.compactMap { entry -> CGRect? in
            guard let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == pid,
                  let layer = entry[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let bounds = entry[kCGWindowBounds as String] as? NSDictionary else { return nil }
            var rect = CGRect.zero
            guard CGRectMakeWithDictionaryRepresentation(bounds, &rect), rect.contains(point) else { return nil }
            return rect
        }
        return candidates.max { $0.width * $0.height < $1.width * $1.height }
    }
}
