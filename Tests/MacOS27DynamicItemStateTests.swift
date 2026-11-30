// Compile with Ice/MenuBar/MenuBarItems/MacOS27DynamicItemState.swift.
import ApplicationServices
import Foundation

@main
enum MacOS27DynamicItemStateTests {
    struct Element {
        var id: Int
        var label: String
    }

    static func main() {
        var assertions = 0
        func check(_ condition: Bool, _ description: String) {
            precondition(condition, description)
            assertions += 1
            print("PASS: \(description)")
        }
        let sameObject: (Element, Element) -> Bool = { $0.id == $1.id }
        let initial = Element(id: 10, label: "CPU 20%")
        let updated = Element(id: 10, label: "CPU 80%")
        // Minimal old-path reproduction: identifier ?? description ?? title
        // changed the identity even though only a status label had changed.
        check(initial.label != updated.label, "old description-based identities differ on a label update")
        var registry = MacOS27RuntimeItemRegistry<Element>(capacity: 3)
        let first = registry.identity(for: initial, owner: "A", now: 0, equals: sameObject)
        check(first == registry.identity(for: updated, owner: "A", now: 1, equals: sameObject),
              "a changing label keeps the same runtime identity")
        let second = registry.identity(for: Element(id: 11, label: "CPU 80%"), owner: "A", now: 2, equals: sameObject)
        check(first != second, "equal labels do not merge distinct menu items")
        check(second == registry.identity(for: Element(id: 11, label: "Other"), owner: "A", now: 3, equals: sameObject),
              "the second item retains its identity when enumerated first")
        check(first == registry.identity(for: updated, owner: "A", now: 4, equals: sameObject),
              "reversing enumeration order does not swap identities")
        let replacement = registry.identity(for: Element(id: 12, label: initial.label), owner: "A", now: 5, equals: sameObject)
        check(replacement != first, "unequal reconstructed objects are not guessed from their old label")
        check(registry.count == 3, "registry reaches but does not exceed its configured bound")
        let otherOwner = registry.identity(for: updated, owner: "B", now: 6, equals: sameObject)
        check(otherOwner != first, "the same object key in a different owner lifetime is distinct")
        check(registry.count == 3, "inserting a fourth object evicts the least recently observed reference")
        check(first == registry.identity(for: updated, owner: "A", now: 7, equals: sameObject),
              "a more recently observed object survives bounded eviction")
        registry.removeUnavailableOwners(["A"])
        check(registry.count == 2, "references from an exited owner are removed")
        let longHidden = registry.identity(for: updated, owner: "A", now: 36_000, equals: sameObject)
        check(longHidden == first, "long concealment does not expire a live owner's item identity")
        registry.removeUnavailableOwners([])
        check(registry.count == 0, "exited owners release all their retained references")
        let fresh = registry.identity(for: updated, owner: "A", now: 36_001, equals: sameObject)
        check(fresh != first, "an exited owner's reference is not rebound by label or position")
        var newSession = MacOS27RuntimeItemRegistry<Element>()
        check(fresh != newSession.identity(for: updated, owner: "A", now: 19, equals: sameObject),
              "runtime tokens cannot collide across Ice launches")
        check(MacOS27RuntimeItemIdentity.isStoredIdentifier("org.swiftbar:\(fresh)#0"),
              "persisted runtime assignments can be removed on restart")
        check(!MacOS27RuntimeItemIdentity.isStoredIdentifier("com.apple.controlcenter:com.apple.menuextra.wifi#0"),
              "deterministic system assignments are not treated as runtime tokens")

        let oldSession = [
            "com.example.tool:Ice.RuntimeItem.AAAA.3#0",
            "com.apple.controlcenter:com.apple.menuextra.wifi#0",
            "com.example.multi:Ice.RuntimeItem.AAAA.4#0",
            "com.example.multi:Ice.RuntimeItem.AAAA.5#0",
        ]
        let newSession2 = [
            "com.example.multi:Ice.RuntimeItem.BBBB.0#0",
            "com.example.tool:Ice.RuntimeItem.BBBB.1#0",
            "com.example.multi:Ice.RuntimeItem.BBBB.2#0",
            "com.apple.controlcenter:com.apple.menuextra.wifi#0",
        ]
        let oldKeys = MacOS27RuntimeItemIdentity.sessionIndependentKeys(oldSession)
        let newKeys = MacOS27RuntimeItemIdentity.sessionIndependentKeys(newSession2)
        check(oldKeys[oldSession[0]] == newKeys[newSession2[1]],
              "an app's runtime item keeps its Ice Bar key across Ice sessions")
        check(oldKeys[oldSession[2]] == newKeys[newSession2[0]] && oldKeys[oldSession[3]] == newKeys[newSession2[2]],
              "an app's runtime items are told apart by their order")
        check(oldKeys[oldSession[1]] == oldSession[1],
              "a stable identifier is its own key")
        check(!MacOS27RuntimeItemIdentity.isStoredIdentifier(oldKeys[oldSession[0]]!),
              "a session-independent key is not mistaken for a runtime identity")
        let rekeyed = oldSession.map { oldKeys[$0]! }
        check(MacOS27RuntimeItemIdentity.sessionIndependentKeys(rekeyed).allSatisfy { $0.key == $0.value },
              "session-independent keys map to themselves")

        var visibleApps = MacOS27VisibleApps.updated([], observed: ["a": true, "b": false])
        check(visibleApps == ["a"], "an app with a visible item is remembered")
        visibleApps = MacOS27VisibleApps.updated(visibleApps, observed: [:])
        check(visibleApps == ["a"], "an app that quit or isn't drawn stays remembered")
        visibleApps = MacOS27VisibleApps.updated(visibleApps, observed: ["b": true])
        check(visibleApps == ["a", "b"], "an app that came back visible is added")
        visibleApps = MacOS27VisibleApps.updated(visibleApps, observed: ["a": false])
        check(visibleApps == ["b"], "an app moved out of the visible section is forgotten")
        var hiddenApps = MacOS27VisibleApps.updatedHidden([], observed: ["a": false, "b": true])
        check(hiddenApps == ["a"], "an app with only hidden items is remembered as hidden")
        hiddenApps = MacOS27VisibleApps.updatedHidden(hiddenApps, observed: [:])
        check(hiddenApps == ["a"], "a hidden app that restarted stays remembered")
        hiddenApps = MacOS27VisibleApps.updatedHidden(hiddenApps, observed: ["a": true])
        check(hiddenApps.isEmpty, "a hidden app moved to the visible section is forgotten")

        check(MacOS27SystemItems.isKeptWhileConcealed("com.apple.menuextra.sound"),
              "an assertion keeps Sound")
        check(!MacOS27SystemItems.isKeptWhileConcealed("com.apple.menuextra.now-playing"),
              "an assertion removes Now Playing")
        check(MacOS27SystemItems.keptWhileConcealed.count == 10,
              "nine kept system items (displays under two spellings)")

        var grace = MacOS27MissingItemGrace()
        check(!grace.needsVerification("plugin", canObserve: true, now: 0),
              "a first expanded omission keeps the tile")
        check(!grace.needsVerification("plugin", canObserve: true, now: 1.9),
              "short AX reflow does not request deletion")
        check(grace.needsVerification("plugin", canObserve: true, now: 2),
              "a repeated omission after two seconds requires an owner reread")
        check(!grace.needsVerification("plugin", canObserve: false, now: 100),
              "concealment, reordering or an empty whole-bar read suspend the grace period")
        check(!grace.needsVerification("plugin", canObserve: true, now: 101),
              "time spent concealed does not count as expanded absence")
        grace.saw("plugin")
        check(!grace.needsVerification("plugin", canObserve: true, now: 110),
              "a republished live item resets its old missing observation")
        check(grace.needsVerification("plugin", canObserve: true, now: 112),
              "a running owner cannot grant an indefinitely retained ghost tile")

        let strip = CGRect(x: 0, y: 0, width: 1000, height: 40)
        let onscreen = CGRect(x: 100, y: 4, width: 30, height: 24)
        let overflow = CGRect(x: -400, y: 1000, width: 30, height: 24)
        func includes(_ frame: CGRect, existenceOnly: Bool) -> Bool {
            MacOS27ItemSnapshotGeometry.includes(
                frame: frame, menuBarFrames: [strip], maxItemHeight: 40,
                includingOffscreenItems: existenceOnly
            )
        }
        check(includes(onscreen, existenceOnly: false), "ordinary enumeration includes real menu-bar geometry")
        check(!includes(overflow, existenceOnly: false), "ordinary enumeration excludes overflow frames from drag targets")
        check(includes(overflow, existenceOnly: true), "an off-bar AX child still proves the item was not withdrawn")
        check(!includes(.zero, existenceOnly: false), "zero-size native transition frames are not actionable")
        check(includes(.zero, existenceOnly: true), "a zero-size published child prevents false withdrawal during reflow")

        // This verifies CF equality of separately created application handles,
        // not stability of remote status-item scenes or a SwiftBar UI test.
        var nativeRegistry = MacOS27RuntimeItemRegistry<AXUIElement>()
        let app1 = AXUIElementCreateApplication(getpid())
        let app2 = AXUIElementCreateApplication(getpid())
        let native = nativeRegistry.identity(for: app1, owner: "self", now: 0, equals: { CFEqual($0, $1) })
        check(native == nativeRegistry.identity(for: app2, owner: "self", now: 1, equals: { CFEqual($0, $1) }),
              "separately created equal AX handles map to the same token without pointer comparison")

        // Snapshots of concealed items whose process exited (Tailscale
        // relaunched at 14:08 on 2026-11-30 while items were concealed).
        check(MacOS27ProcessLiveness.isRunning(getpid()), "this process is running")
        check(!MacOS27ProcessLiveness.isRunning(0) && !MacOS27ProcessLiveness.isRunning(-1), "non-positive pids are never running")
        check(!MacOS27ProcessLiveness.keepsSnapshot(isRuntimeIdentity: true, processIsRunning: false, appIsRunning: true),
              "a runtime identity ends with its process even though the restarted app runs")
        check(MacOS27ProcessLiveness.keepsSnapshot(isRuntimeIdentity: false, processIsRunning: false, appIsRunning: true),
              "an accessibility identifier outlives its process while the app runs again")
        check(!MacOS27ProcessLiveness.keepsSnapshot(isRuntimeIdentity: false, processIsRunning: false, appIsRunning: false),
              "nothing is kept for an app that quit")
        check(MacOS27ProcessLiveness.keepsSnapshot(isRuntimeIdentity: true, processIsRunning: true, appIsRunning: true),
              "a live process keeps its runtime identity")

        let iceLaunch = Date(timeIntervalSince1970: 1_000)
        typealias Proc = MacOS27UnreadProcesses.Process
        let restartedTailscale = Proc(pid: 200, bundleIdentifier: "io.tailscale.ipn.macsys",
                                      launchDate: Date(timeIntervalSince1970: 5_000), canOwnStatusItems: true)
        let oldZoom = Proc(pid: 201, bundleIdentifier: "us.zoom.xos", launchDate: Date(timeIntervalSince1970: 500), canOwnStatusItems: true)
        let newSafari = Proc(pid: 202, bundleIdentifier: "com.apple.Safari", launchDate: Date(timeIntervalSince1970: 6_000), canOwnStatusItems: true)
        let newDaemon = Proc(pid: 203, bundleIdentifier: "com.example.daemon", launchDate: Date(timeIntervalSince1970: 6_000), canOwnStatusItems: false)
        let oldUnknown = Proc(pid: 204, bundleIdentifier: "com.example.old", launchDate: Date(timeIntervalSince1970: 400), canOwnStatusItems: true)
        let ice = Proc(pid: 1, bundleIdentifier: "com.jordanbaird.Ice", launchDate: iceLaunch, canOwnStatusItems: true)
        let running = [restartedTailscale, oldZoom, newSafari, newDaemon, oldUnknown, ice]
        // The stale Tailscale snapshot carries the old pid 100.
        let unread = MacOS27UnreadProcesses.select(
            running: running, cachedPIDs: [100, 201], hiddenApps: ["io.tailscale.ipn.macsys", "us.zoom.xos"],
            searched: [], lastRevealedRead: iceLaunch, ownPID: 1
        )
        check(unread.contains(restartedTailscale), "a restarted hidden app is unread although a snapshot of its old process is cached")
        check(!unread.contains(oldZoom), "a hidden app whose live process has a cached item is read")
        check(unread.contains(newSafari), "an app started after the last revealed read may own an unread item")
        check(!unread.contains(newDaemon), "a background-only process can't own a status item")
        check(!unread.contains(oldUnknown), "an app that ran during the last revealed read was read then")
        check(!unread.contains(ice), "Ice itself is never unread")
        let again = MacOS27UnreadProcesses.select(
            running: running, cachedPIDs: [100, 201], hiddenApps: ["io.tailscale.ipn.macsys", "us.zoom.xos"],
            searched: Set(unread.map(\.pid)), lastRevealedRead: iceLaunch, ownPID: 1
        )
        check(again.isEmpty, "each process is looked for once")
        let afterRead = MacOS27UnreadProcesses.select(
            running: running, cachedPIDs: [201], hiddenApps: [],
            searched: [], lastRevealedRead: Date(timeIntervalSince1970: 7_000), ownPID: 1
        )
        check(afterRead.isEmpty, "a read of the revealed bar after the launches settles them")

        var clicks = IceButtonClickTracker()
        check(clicks.register(at: 10.0, interval: 0.5, isShowingAll: false) == .single, "the first click acts at once as a single click")
        check(clicks.register(at: 10.3, interval: 0.5, isShowingAll: false) == .double, "a second click within the interval is a double click")
        check(clicks.doubleClickShowsAll, "a double click from the concealed bar shows every item")
        check(clicks.register(at: 10.5, interval: 0.5, isShowingAll: true) == .single, "a third click starts a new pair")
        check(clicks.register(at: 11.2, interval: 0.5, isShowingAll: false) == .single, "a click after the interval is single")
        check(clicks.register(at: 11.4, interval: 0.5, isShowingAll: false) == .double, "and the next quick one is double")
        _ = clicks.register(at: 20.0, interval: 0.5, isShowingAll: true)
        check(clicks.register(at: 20.2, interval: 0.5, isShowingAll: false) == .double && !clicks.doubleClickShowsAll,
              "a double click while every item is shown hides them (its first click already did)")
        check(clicks.register(at: 19.0, interval: 0.5, isShowingAll: false) == .single, "a clock going backwards never makes a double click")
        print("\(assertions) dynamic-item assertions passed")
    }
}
