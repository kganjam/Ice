//
//  MenuBarFreezeOverlay.swift
//  Ice
//

import Cocoa
import OSLog

/// A still picture of the menu bar, laid over it while Ice briefly reveals
/// concealed items to read and capture them for the Ice Bar on macOS 27.
/// The reveal happens underneath, so the bar doesn't visibly change. Ice's
/// own menu bar captures leave these windows out
/// (`ScreenCapture.excludedWindowIDs`) and see the live bar.
@available(macOS 27.0, *)
@MainActor
final class MenuBarFreezeOverlay {
    private static let logger = Logger(category: "MenuBarFreezeOverlay")

    /// The overlay never stays up longer than this, whatever happens to the
    /// reveal under it: a stuck picture would freeze the clock and hide
    /// every change in the bar.
    private static let maximumDuration = Duration.seconds(4)

    private var windows = [NSWindow]()
    private var watchdog: Task<Void, Never>?

    /// Whether every screen that shows a menu bar is covered. Otherwise a
    /// reveal would be seen on the uncovered one.
    let coversEveryMenuBar: Bool

    private init(windows: [NSWindow], coversEveryMenuBar: Bool) {
        self.windows = windows
        self.coversEveryMenuBar = coversEveryMenuBar
    }

    /// Pictures each screen's menu bar and covers it with the picture.
    /// Returns nil when no screen could be covered (no screen recording
    /// permission, or no menu bar on screen).
    static func show() async -> MenuBarFreezeOverlay? {
        var pictures = [(frame: NSRect, image: CGImage)]()
        var menuBarCount = 0
        for screen in NSScreen.screens {
            // An auto-hidden menu bar (full-screen space) takes no height.
            let height = screen.frame.maxY - screen.visibleFrame.maxY
            guard height > 0, height <= 60 else { continue }
            menuBarCount += 1
            guard let capture = await ScreenCapture.captureMenuBarDisplayStrip(
                displayID: screen.displayID,
                height: height
            ) else {
                continue
            }
            pictures.append((
                NSRect(x: screen.frame.minX, y: screen.frame.maxY - height, width: screen.frame.width, height: height),
                capture.image
            ))
        }
        guard !pictures.isEmpty else {
            logger.notice("No menu bar could be pictured (\(menuBarCount, privacy: .public) on screen)")
            return nil
        }

        let windows = pictures.map { picture in
            let window = NSWindow(contentRect: picture.frame, styleMask: .borderless, backing: .buffered, defer: false)
            // Above MenuBarAgent's bar (status bar level), never key or main,
            // and transparent to the mouse.
            window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
            window.isOpaque = true
            window.hasShadow = false
            window.backgroundColor = .black
            window.ignoresMouseEvents = true
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            let view = NSView(frame: NSRect(origin: .zero, size: picture.frame.size))
            view.wantsLayer = true
            view.layer?.contents = picture.image
            view.layer?.contentsGravity = .resize
            window.contentView = view
            window.setFrame(picture.frame, display: true)
            return window
        }
        ScreenCapture.excludedWindowIDs.formUnion(windows.map { CGWindowID($0.windowNumber) })
        for window in windows {
            window.orderFrontRegardless()
        }
        let overlay = MenuBarFreezeOverlay(windows: windows, coversEveryMenuBar: pictures.count == menuBarCount)
        overlay.watchdog = Task { [weak overlay] in
            try? await Task.sleep(for: maximumDuration)
            guard !Task.isCancelled, let overlay, !overlay.windows.isEmpty else { return }
            logger.error("Menu bar picture was still up after \(maximumDuration, privacy: .public); removing it")
            overlay.remove()
        }
        // Let the window server put the picture on screen before anything
        // changes underneath it.
        try? await Task.sleep(for: .milliseconds(50))
        return overlay
    }

    /// Takes the picture down. Safe to call more than once.
    func remove() {
        watchdog?.cancel()
        watchdog = nil
        guard !windows.isEmpty else { return }
        for window in windows {
            window.orderOut(nil)
        }
        ScreenCapture.excludedWindowIDs.subtract(windows.map { CGWindowID($0.windowNumber) })
        windows.removeAll()
    }
}
