import AppKit
import CoreGraphics
import ScreenCaptureKit

protocol ScreenCapturing: Sendable {
    var isPermitted: Bool { get }
    @discardableResult func requestPermission() -> Bool
    /// Automatic cursor ROI: 600 × 220 points, primarily above the pointer.
    func capture(around point: CGPoint, windowOwnerPID: pid_t?) async -> CaptureFrame?
    /// Heuristic capture that may be constrained to the owning app's window.
    /// Pandi's own windows (the learning card, the inspector) are left out.
    func capture(region: CGRect, anchor: CGPoint, windowOwnerPID: pid_t?) async -> CaptureFrame?
    /// Context capture requires a known, containing application window.
    func captureContext(region: CGRect, anchor: CGPoint, windowOwnerPID: pid_t?) async -> CaptureFrame?
    /// Exact user-selected region, only clamped to its display. It captures
    /// what the user sees, including Pandi's windows.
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
        // A learning card left open near the pointer must not be read back as
        // the text under the pointer.
        guard let image = await captureImage(region: region, displayID: displayID, excludingOwnWindows: true) else { return nil }
        return CaptureFrame(image: image, region: region, displayBounds: displayBounds, ownerWindowBounds: windowBounds)
    }

    func captureContext(region requested: CGRect, anchor: CGPoint, windowOwnerPID: pid_t?) async -> CaptureFrame? {
        guard let windowOwnerPID else { return nil }
        let displayID = Self.displayID(containing: anchor)
        let displayBounds = CGDisplayBounds(displayID)
        guard let windowBounds = boundsOfWindow(ownedBy: windowOwnerPID, containing: anchor) else { return nil }
        let safeBounds = windowBounds.intersection(displayBounds)
        guard !safeBounds.isNull, !safeBounds.isEmpty else { return nil }
        let region = CoordinateSpace.clamp(requested, to: safeBounds)
        guard !region.isNull, region.width >= 80, region.height >= 60 else { return nil }
        guard let image = await captureImage(region: region, displayID: displayID, excludingOwnWindows: true) else { return nil }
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
        guard let image = await captureImage(region: region, displayID: displayID, excludingOwnWindows: false) else { return nil }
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
    /// The direct capture cannot leave windows out, so a region that overlaps
    /// one of Pandi's windows uses the display filter instead.
    private func captureImage(region: CGRect, displayID: CGDirectDisplayID, excludingOwnWindows: Bool) async -> CGImage? {
        let excludesWindows = excludingOwnWindows && ownWindowsIntersect(region)
        if #available(macOS 15.2, *), !excludesWindows {
            if let image = await captureWithScreenCaptureKitRect(region: region) { return image }
        }
        if #available(macOS 14.0, *) {
            return await captureWithScreenCaptureKitFilter(region: region, displayID: displayID, excludingOwnWindows: excludesWindows)
        }
        return captureWithCompatibilityCoreGraphics(region: region, excludingOwnWindows: excludesWindows)
    }

    private func captureWithCompatibilityCoreGraphics(region: CGRect, excludingOwnWindows: Bool) -> CGImage? {
        guard excludingOwnWindows else {
            return CGWindowListCreateImage(region, .optionOnScreenOnly, kCGNullWindowID, .bestResolution)
        }
        let windowIDs = onScreenWindows()
            .filter { $0[kCGWindowOwnerPID as String] as? pid_t != Self.ownProcessID }
            .compactMap { $0[kCGWindowNumber as String] as? CGWindowID }
        let pointers = windowIDs.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        let array = pointers.withUnsafeBufferPointer { buffer in
            CFArrayCreate(nil, UnsafeMutablePointer(mutating: buffer.baseAddress), buffer.count, nil)
        }
        guard let array else { return nil }
        return CGImage(windowListFromArrayScreenBounds: region, windowArray: array, imageOption: .bestResolution)
    }

    private static let ownProcessID = ProcessInfo.processInfo.processIdentifier

    private func onScreenWindows() -> [[String: Any]] {
        CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    }

    /// Window bounds and owners are readable without Screen Recording access.
    private func ownWindowsIntersect(_ region: CGRect) -> Bool {
        onScreenWindows().contains { entry in
            guard entry[kCGWindowOwnerPID as String] as? pid_t == Self.ownProcessID,
                  let bounds = entry[kCGWindowBounds as String] as? NSDictionary else { return false }
            var rect = CGRect.zero
            return CGRectMakeWithDictionaryRepresentation(bounds, &rect) && rect.intersects(region)
        }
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
    private func captureWithScreenCaptureKitFilter(region: CGRect, displayID: CGDirectDisplayID, excludingOwnWindows: Bool) async -> CGImage? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else { return nil }
            let excluded = excludingOwnWindows
                ? content.windows.filter { $0.owningApplication?.processID == Self.ownProcessID }
                : []
            let filter = SCContentFilter(display: display, excludingWindows: excluded)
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
        let candidates = onScreenWindows().compactMap { entry -> CGRect? in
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
