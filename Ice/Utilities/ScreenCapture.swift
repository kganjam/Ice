//
//  ScreenCapture.swift
//  Ice
//

import CoreGraphics
import CoreVideo
import Foundation
@preconcurrency import ScreenCaptureKit

/// A namespace for screen capture operations.
enum ScreenCapture {

    // MARK: Permissions

    /// Returns a Boolean value that indicates whether the app has screen
    /// capture permissions.
    static func checkPermissions() -> Bool {
        for windowID in Bridging.getMenuBarWindowList(option: [.itemsOnly, .activeSpace]) {
            guard
                let window = WindowInfo(windowID: windowID),
                window.owningApplication != .current // Skip windows we own.
            else {
                continue
            }
            if window.title != nil {
                return true
            }
        }
        // CGPreflightScreenCaptureAccess() only returns an initial value,
        // but we can use it as a fallback.
        return CGPreflightScreenCaptureAccess()
    }

    /// Returns a Boolean value that indicates whether the app has screen
    /// capture permissions.
    ///
    /// This function caches its initial result and returns it on subsequent
    /// calls. Pass `true` to the `reset` parameter to replace the cached
    /// result with a newly computed value.
    static func cachedCheckPermissions(reset: Bool = false) -> Bool {
        enum Context {
            static let lock = NSLock()
            static var cachedResult: Bool?
        }
        Context.lock.lock()
        defer { Context.lock.unlock() }
        // Cache both outcomes. Background Layout refreshes run frequently on
        // macOS 27; recomputing a negative result lets every refresh reach TCC
        // and can repeatedly surface the system consent alert. The dedicated
        // permission observer explicitly resets this cache while it polls, so
        // a newly granted permission still takes effect without a relaunch.
        if !reset, let cachedResult = Context.cachedResult {
            return cachedResult
        }
        let result = checkPermissions()
        Context.cachedResult = result
        return result
    }

    /// Requests screen capture permissions.
    static func requestPermissions() {
        if #available(macOS 27.0, *) {
            // On macOS 27, querying SCShareableContent while the current
            // binary is not authorized can repeatedly display the system
            // consent alert. Only use the explicit, user-initiated request.
            CGRequestScreenCaptureAccess()
        } else if #available(macOS 15.0, *) {
            // CGRequestScreenCaptureAccess() is broken on macOS 15. We can
            // try accessing SCShareableContent to trigger a request if the
            // user doesn't have permissions.
            // TODO: Find out if we still need this as of macOS 26.
            SCShareableContent.getWithCompletionHandler { _, _ in }
        } else {
            CGRequestScreenCaptureAccess()
        }
    }

    // MARK: Capture Window(s)

    /// Captures a composite image of an array of windows.
    ///
    /// The windows are composited from front to back, according to the order
    /// of the `windowIDs` parameter.
    ///
    /// - Parameters:
    ///   - windowIDs: The identifiers of the windows to capture.
    ///   - screenBounds: The bounds to capture, specified in screen coordinates.
    ///     Pass `nil` to capture the minimum rectangle that encloses the windows.
    ///   - option: Options that specify which parts of the windows are captured.
    static func captureWindows(with windowIDs: [CGWindowID], screenBounds: CGRect? = nil, option: CGWindowImageOption = []) -> CGImage? {
        guard let array = Bridging.createCGWindowArray(with: windowIDs) else {
            return nil
        }
        let bounds = screenBounds ?? .null
        // ScreenCaptureKit doesn't support capturing images of offscreen menu bar
        // items, so we unfortunately have to use the deprecated CGWindowList API.
        return CGImage(windowListFromArrayScreenBounds: bounds, windowArray: array, imageOption: option)
    }

    /// Captures an image of a window.
    ///
    /// - Parameters:
    ///   - windowID: The identifier of the window to capture.
    ///   - screenBounds: The bounds to capture, specified in screen coordinates.
    ///     Pass `nil` to capture the minimum rectangle that encloses the window.
    ///   - option: Options that specify which parts of the window are captured.
    static func captureWindow(with windowID: CGWindowID, screenBounds: CGRect? = nil, option: CGWindowImageOption = []) -> CGImage? {
        captureWindows(with: [windowID], screenBounds: screenBounds, option: option)
    }

    // MARK: macOS 27 Menu Bar Capture

    @available(macOS 27.0, *)
    struct MenuBarCapture {
        let image: CGImage
        let windowFrame: CGRect
        let scale: CGFloat
    }

    private static let excludedWindowsLock = NSLock()
    private static var _excludedWindowIDs = Set<CGWindowID>()

    /// Ice's own windows that menu bar captures leave out: the still picture
    /// `MenuBarFreezeOverlay` lays over the bar while concealed items are
    /// briefly revealed. Captures must see the live bar underneath it.
    static var excludedWindowIDs: Set<CGWindowID> {
        get { excludedWindowsLock.withLock { _excludedWindowIDs } }
        set { excludedWindowsLock.withLock { _excludedWindowIDs = newValue } }
    }

    /// Take one composited screen-region screenshot, then crop by live AX frames.
    /// Window/stream capture does not preserve all hosted status-item pixels on
    /// macOS 27. This screenshot API captures what is actually on the display.
    /// While `excludedWindowIDs` is set, a display capture that leaves those
    /// windows out is used instead; it still has every status item's pixels
    /// (measured on 27.2 with an opaque window over the bar).
    @available(macOS 27.0, *)
    static func captureMenuBarDisplayStrip(
        displayID: CGDirectDisplayID,
        height: CGFloat = 40
    ) async -> MenuBarCapture? {
        guard cachedCheckPermissions() else { return nil }
        let displayFrame = CGDisplayBounds(displayID)
        guard displayFrame.width > 0, displayFrame.height > 0, height > 0 else { return nil }
        let stripFrame = CGRect(
            x: displayFrame.minX,
            y: displayFrame.minY,
            width: displayFrame.width,
            height: min(height, displayFrame.height)
        )
        // CGDisplayPixelsWide reports points for scaled (Retina) display modes,
        // which captures a blurry 1x image. Use the mode's backing pixels.
        let pixelWidth = CGDisplayCopyDisplayMode(displayID)?.pixelWidth ?? CGDisplayPixelsWide(displayID)
        let scale = max(1, CGFloat(pixelWidth) / displayFrame.width)
        let configuration = SCScreenshotConfiguration()
        configuration.showsCursor = false
        configuration.dynamicRange = .sdr
        configuration.displayIntent = .local
        configuration.width = max(1, Int((stripFrame.width * scale).rounded()))
        configuration.height = max(1, Int((stripFrame.height * scale).rounded()))

        do {
            let output: SCScreenshotOutput
            let excluded = excludedWindowIDs
            if excluded.isEmpty {
                output = try await SCScreenshotManager.captureScreenshot(
                    rect: stripFrame, configuration: configuration
                )
            } else {
                // A window ordered in a moment ago may not be listed yet, and
                // a capture that included the picture would crop the frozen
                // bar (app menu titles where hidden items are drawn).
                var content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                for _ in 0..<3 where content.windows.filter({ excluded.contains($0.windowID) }).count < excluded.count {
                    try await Task.sleep(for: .milliseconds(40))
                    content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                }
                guard let display = content.displays.first(where: { $0.displayID == displayID }) else { return nil }
                let windows = content.windows.filter { excluded.contains($0.windowID) }
                guard windows.count == excluded.count else { return nil }
                let filter = SCContentFilter(display: display, excludingWindows: windows)
                // Display-local points.
                configuration.sourceRect = CGRect(origin: .zero, size: stripFrame.size)
                output = try await SCScreenshotManager.captureScreenshot(
                    contentFilter: filter, configuration: configuration
                )
            }
            guard let image = output.sdrImage else { return nil }
            return MenuBarCapture(
                image: image,
                windowFrame: stripFrame,
                scale: CGFloat(image.width) / stripFrame.width
            )
        } catch {
            return nil
        }
    }
}
