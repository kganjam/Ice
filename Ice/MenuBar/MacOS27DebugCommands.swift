//
//  MacOS27DebugCommands.swift
//  Ice
//

import Cocoa
import OSLog

/// Lets a script drive Ice's button the way a click does, without the
/// Accessibility permission synthetic clicks need (an agent's shell in tmux
/// has none). Off unless
/// `defaults write com.jordanbaird.Ice MacOS27DebugCommands -bool true`
/// (read at launch). Post the distributed notification
/// `com.jordanbaird.Ice.debugCommand` with one of these as its object:
///
/// - `click`: a single click on Ice's button.
/// - `doubleClick`: two clicks 150 ms apart.
/// - `state`: logs what the button would act on.
/// - `pictureClickButton` / `pictureClickAway`: while an Ice Bar refresh has
///   its menu bar picture up, a click through the picture's window on the
///   pictured Ice button, or away from it. Post `click`, wait ~0.4 s (the
///   items are revealed under the picture by then), then post one of these
///   for a slow double click or a click elsewhere mid-refresh.
///
/// For example:
/// `xcrun swift -e 'import Foundation; DistributedNotificationCenter.default().postNotificationName(.init("com.jordanbaird.Ice.debugCommand"), object: "doubleClick", userInfo: nil, deliverImmediately: true)'`
@available(macOS 27.0, *)
@MainActor
enum MacOS27DebugCommands {
    static let flagKey = "MacOS27DebugCommands"
    private static let notificationName = Notification.Name("com.jordanbaird.Ice.debugCommand")
    private static let logger = Logger(category: "MacOS27DebugCommands")
    private static var observer: NSObjectProtocol?

    static func install(menuBarManager: MenuBarManager) {
        guard UserDefaults.standard.bool(forKey: flagKey), observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: notificationName,
            object: nil,
            queue: .main
        ) { [weak menuBarManager] notification in
            let command = notification.object as? String ?? ""
            MainActor.assumeIsolated {
                guard let menuBarManager else { return }
                run(command, menuBarManager: menuBarManager)
            }
        }
        logger.notice("Accepting debug commands (\(flagKey, privacy: .public) is on)")
    }

    private static func run(_ command: String, menuBarManager: MenuBarManager) {
        logger.notice("Debug command: \(command, privacy: .public)")
        guard let button = menuBarManager.controlItem(withName: .visible) else { return }
        switch command {
        case "click":
            button.performIceBarModeClick(at: ProcessInfo.processInfo.systemUptime)
        case "doubleClick":
            button.performIceBarModeClick(at: ProcessInfo.processInfo.systemUptime)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                button.performIceBarModeClick(at: ProcessInfo.processInfo.systemUptime)
            }
        case "pictureClickButton", "pictureClickAway":
            if !menuBarManager.debugClickIceBarRefreshFreeze(onIceButton: command == "pictureClickButton") {
                logger.notice("No menu bar picture is up")
            }
        case "state":
            logger.notice("State: showing all \(menuBarManager.isShowingAllItems, privacy: .public), Ice Bar open \(menuBarManager.iceBarPanel.isVisible, privacy: .public), click-through \(menuBarManager.isIceBarRevealActive, privacy: .public), concealing \(menuBarManager.macOS27Controller.isConcealingItems, privacy: .public)")
        default:
            logger.error("Unknown debug command \(command, privacy: .public)")
        }
    }
}
