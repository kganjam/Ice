//
//  MacOS27DynamicItemState.swift
//  Ice
//

import CoreGraphics
import Foundation

/// Runtime identities are deliberately not restored across Ice launches. An
/// unidentified AX item must be classified from the native bar again instead
/// of inheriting the assignment of an unrelated item with the same label.
/// Only per-app facts (`MacOS27VisibleApps`) and the Ice Bar's tile order
/// (`sessionIndependentKeys`) outlive them.
enum MacOS27RuntimeItemIdentity {
    static let prefix = "Ice.RuntimeItem."

    static func isStoredIdentifier(_ identifier: String) -> Bool {
        identifier.contains(":\(prefix)")
    }

    /// Keys that survive Ice launches, for orders Ice keeps across them. A
    /// runtime identity becomes its owner plus its ordinal among that owner's
    /// runtime items in `identifiers`; any other identifier is its own key.
    static func sessionIndependentKeys(_ identifiers: [String]) -> [String: String] {
        var ordinals = [Substring: Int]()
        var keys = [String: String]()
        for identifier in identifiers {
            guard let range = identifier.range(of: ":\(prefix)") else {
                keys[identifier] = identifier
                continue
            }
            let owner = identifier[..<range.lowerBound]
            let ordinal = ordinals[owner, default: 0]
            ordinals[owner] = ordinal + 1
            keys[identifier] = "\(owner):Ice.RuntimeItem@\(ordinal)"
        }
        return keys
    }
}

/// The apps that own an item in the visible section, remembered by bundle
/// identifier. While an assessment-mode assertion conceals the hidden
/// section, MenuBarAgent draws only allowed apps' items, and Ice can only
/// enumerate and classify an item that is drawn. An app restarted while
/// concealed comes back with a new runtime identity, so without this memory
/// it dropped out of the allow-list and never came back.
enum MacOS27VisibleApps {
    /// Folds one enumeration into the remembered set. `observed` maps each
    /// app seen in this pass to whether any of its items is in the visible
    /// section. Apps not seen (quit, or not drawn) keep their last state.
    static func updated(_ remembered: Set<String>, observed: [String: Bool]) -> Set<String> {
        var result = remembered
        for (app, isVisible) in observed {
            if isVisible {
                result.insert(app)
            } else {
                result.remove(app)
            }
        }
        return result
    }

    /// The same for apps whose items are all outside the visible section.
    /// Their items aren't drawn while concealed, so one that (re)started
    /// after the conceal is not enumerated until the items are revealed.
    static func updatedHidden(_ remembered: Set<String>, observed: [String: Bool]) -> Set<String> {
        updated(remembered, observed: observed.mapValues { !$0 })
    }
}

/// A small, bounded map of AX-object equality to identities. Labels and frames
/// are intentionally not inputs: both can change while the same item lives.
struct MacOS27RuntimeItemRegistry<Element> {
    private struct Entry {
        let element: Element
        let owner: String
        let identity: String
        var lastSeen: TimeInterval
    }

    private var entries = [Entry]()
    private let session = UUID().uuidString
    private var nextIdentity: UInt64 = 0
    private let capacity: Int

    var count: Int { entries.count }

    init(capacity: Int = 512) {
        precondition(capacity > 0)
        self.capacity = capacity
    }

    mutating func identity(
        for element: Element,
        owner: String,
        now: TimeInterval,
        equals: (Element, Element) -> Bool
    ) -> String {
        if let index = entries.firstIndex(where: { $0.owner == owner && equals($0.element, element) }) {
            entries[index].lastSeen = now
            return entries[index].identity
        }
        if entries.count >= capacity,
           let oldest = entries.indices.min(by: { entries[$0].lastSeen < entries[$1].lastSeen }) {
            entries.remove(at: oldest)
        }
        let identity = "\(MacOS27RuntimeItemIdentity.prefix)\(session).\(nextIdentity)"
        nextIdentity &+= 1
        entries.append(Entry(element: element, owner: owner, identity: identity, lastSeen: now))
        return identity
    }

    mutating func removeUnavailableOwners(_ owners: Set<String>) {
        entries.removeAll { !owners.contains($0.owner) }
    }
}

enum MacOS27ItemSnapshotGeometry {
    /// An off-bar child is not actionable, but its published AX identity still
    /// proves existence. Missing-item confirmation must not filter it out.
    static func includes(
        frame: CGRect,
        menuBarFrames: [CGRect],
        maxItemHeight: CGFloat,
        includingOffscreenItems: Bool
    ) -> Bool {
        includingOffscreenItems || (
            frame.width > 0 && frame.height > 0 && frame.height <= maxItemHeight &&
            menuBarFrames.contains { $0.contains(CGPoint(x: frame.midX, y: frame.midY)) }
        )
    }
}

/// Missing expanded snapshots receive a short grace period. Expiry merely
/// requests a successful owner reread; it is not proof of item withdrawal.
struct MacOS27MissingItemGrace {
    private var firstMissingAt = [String: TimeInterval]()

    mutating func saw(_ identifier: String) {
        firstMissingAt.removeValue(forKey: identifier)
    }

    mutating func needsVerification(_ identifier: String, canObserve: Bool, now: TimeInterval) -> Bool {
        guard canObserve else {
            saw(identifier)
            return false
        }
        guard let first = firstMissingAt[identifier] else {
            firstMissingAt[identifier] = now
            return false
        }
        return now - first >= 2
    }
}

/// Layout's refresh scope belongs to the editor session, not to its current
/// tiles. A living host with zero items must remain eligible to republish one.
struct MacOS27LayoutOwnerRegistry<Namespace: Hashable> {
    struct Owner: Hashable {
        let pid: Int32
        let namespace: Namespace
        let launchTime: TimeInterval?
    }

    private var isActive = false
    private var owners = Set<Owner>()
    private var namespaces = Set<Namespace>()
    private var previousRunningOwners = Set<Owner>()

    mutating func begin(knownOwners: Set<Owner>, runningOwners: Set<Owner>) {
        guard !isActive else { return }
        isActive = true
        previousRunningOwners = runningOwners
        observe(knownOwners.intersection(runningOwners))
    }

    mutating func end() {
        isActive = false
        owners.removeAll()
        namespaces.removeAll()
        previousRunningOwners.removeAll()
    }

    mutating func observe(_ publishedOwners: Set<Owner>) {
        guard isActive else { return }
        owners.formUnion(publishedOwners)
        namespaces.formUnion(publishedOwners.map(\.namespace))
    }

    mutating func runningApplicationsChanged(_ runningOwners: Set<Owner>) {
        guard isActive else { return }
        let launched = runningOwners.subtracting(previousRunningOwners)
        previousRunningOwners = runningOwners
        owners.formIntersection(runningOwners)
        observe(launched)
    }

    func targets(runningOwners: Set<Owner>) -> (sourcePIDs: Set<Int32>, namespaces: Set<Namespace>) {
        guard isActive else { return ([], []) }
        // Verify the process lifetime, not just the recycled numeric PID.
        // Namespaces also let the provider resolve an observed owner's restart.
        return (Set(owners.intersection(runningOwners).map(\.pid)), namespaces)
    }
}

/// MenuBarAgent's own items (namespace `com.apple.controlcenter`) under an
/// assessment-mode assertion. MenuBarClientCore's `MBSystemItemIdentifier`
/// has exactly nine cases on 27.0 (battery, bluetooth, keyboardBrightness,
/// clock, displays, screenMirroring, volume, wifi, controlCenter); the
/// assertion keeps those and removes every other MenuBarAgent item, such as
/// Now Playing, user switching or Focus, whatever Ice's layout says.
enum MacOS27SystemItems {
    /// The kept items' accessibility identifiers.
    static let keptWhileConcealed: Set<String> = [
        "com.apple.menuextra.battery",
        "com.apple.menuextra.bluetooth",
        "com.apple.menuextra.keyboard-brightness",
        "com.apple.menuextra.clock",
        "com.apple.menuextra.display",
        "com.apple.menuextra.displays",
        "com.apple.menuextra.screen-mirroring",
        "com.apple.menuextra.sound",
        "com.apple.menuextra.wifi",
        "com.apple.menuextra.controlcenter",
    ]

    /// The kept items as the Layout editor names them.
    static let keptWhileConcealedNames =
        "battery, Bluetooth, clock, displays, keyboard brightness, sound, Wi‑Fi, screen mirroring and Control Center"

    /// Whether the MenuBarAgent item with this accessibility identifier stays
    /// on the bar while an assertion is live.
    static func isKeptWhileConcealed(_ identifier: String) -> Bool {
        keptWhileConcealed.contains(identifier) || identifier.hasPrefix("BentoBox")
    }
}

/// Whether a process still exists. A retained snapshot of a concealed item
/// outlives its process when the app quits or restarts while concealed.
enum MacOS27ProcessLiveness {
    static func isRunning(_ pid: pid_t) -> Bool {
        pid > 0 && (kill(pid, 0) == 0 || errno == EPERM)
    }

    /// Whether a retained snapshot can still stand for its item. A runtime
    /// identity names one AX element of one process, so it ends with that
    /// process: the restarted app's item gets a new identity once it is read.
    /// An accessibility identifier is republished by the restarted process,
    /// so its snapshot stays while an app with that bundle identifier runs.
    static func keepsSnapshot(
        isRuntimeIdentity: Bool,
        processIsRunning: Bool,
        appIsRunning: Bool
    ) -> Bool {
        appIsRunning && (processIsRunning || !isRuntimeIdentity)
    }
}

/// Processes that may own a status item Ice hasn't read. Concealed items
/// aren't drawn on macOS 27, and an item that was never drawn is not
/// enumerated, so an app that (re)started while items were concealed has no
/// tile until the items are revealed and re-read.
enum MacOS27UnreadProcesses {
    struct Process: Equatable {
        let pid: pid_t
        let bundleIdentifier: String?
        let launchDate: Date?
        /// A regular or accessory app; background-only processes can't own
        /// a status item.
        let canOwnStatusItems: Bool
    }

    /// A process qualifies if no cached item belongs to it, no reveal has
    /// looked for it yet, and either its app is remembered as owning only
    /// hidden items or it started after the last read of the revealed bar.
    /// A cached snapshot of a process that has since exited doesn't count:
    /// matching is by process, not by bundle identifier.
    static func select(
        running: [Process],
        cachedPIDs: Set<pid_t>,
        hiddenApps: Set<String>,
        searched: Set<pid_t>,
        lastRevealedRead: Date,
        ownPID: pid_t
    ) -> [Process] {
        running.filter { process in
            guard process.pid != ownPID,
                  !cachedPIDs.contains(process.pid),
                  !searched.contains(process.pid) else { return false }
            if let id = process.bundleIdentifier, hiddenApps.contains(id) {
                return true
            }
            guard process.canOwnStatusItems, let launched = process.launchDate else { return false }
            return launched > lastRevealedRead
        }
    }
}

/// Tells single clicks on Ice's button from double clicks. The first click
/// acts at once, so a single click gains no delay; a second click within the
/// system's double-click interval is reported as a double click.
struct IceButtonClickTracker {
    enum Kind: Equatable {
        case single
        case double
    }

    private var lastClickTime: TimeInterval?
    /// Whether every item was on the bar before the first click of the
    /// latest pair (that click has already acted on it).
    private(set) var wasShowingAllBeforeFirstClick = false

    mutating func register(at time: TimeInterval, interval: TimeInterval, isShowingAll: Bool) -> Kind {
        if let last = lastClickTime, time >= last, time - last <= interval {
            lastClickTime = nil // A third click starts a new pair.
            return .double
        }
        lastClickTime = time
        wasShowingAllBeforeFirstClick = isShowingAll
        return .single
    }

    /// What a double click does: show every item, unless they were already
    /// shown before the pair began (its first click has hidden them again).
    var doubleClickShowsAll: Bool { !wasShowingAllBeforeFirstClick }
}
