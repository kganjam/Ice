# macOS 27 support

macOS 27 moved every status item into `MenuBarAgent`, which draws them into a
single bar. There are no per-item windows any more, and an oversized status
item (Ice's old 10,000-point divider) is discarded instead of pushing other
items off screen. This is why older Ice builds show "Loading menu bar items"
and hide nothing on macOS 27.

This branch builds on the upstream `macos-26` branch and the experimental
macOS 27 work from [jordanbaird/Ice#980](https://github.com/jordanbaird/Ice/pull/980),
with additional hardening. Every macOS 27 path is gated on
`#available(macOS 27.0, *)`.

## What works on macOS 27

- Hiding and showing the Hidden section with Ice's button or a hotkey.
- The Ice Bar: clicking Ice's button shows the hidden items in a bar below
  it, with an adjustable background opacity. Its tiles are brought up to date
  each time it opens (see Thumbnails).
- Double-clicking Ice's button (Ice Bar mode) puts every item on the menu bar
  itself; another double click, a single click or the hotkey conceals them
  again. The first click of a double click opens the Ice Bar for a moment.
- The Menu Bar Layout editor: item thumbnails and moving items between sections.
- Menu bar appearance settings.
- Native input for every other item. The clock still opens Notification Center.

## What doesn't

- The search panel, show on hover/click/scroll, auto-rehide, item spacing and
  app-menu hiding are disabled on macOS 27.
- Without the Ice Bar, hidden items move into Apple's native overflow (the «
  button), so they are still reachable from there.
- Clicking an item in the Ice Bar briefly reveals the hidden items in the menu
  bar, which reflows the bar once.
- Items that macOS keeps in its own overflow aren't drawn anywhere, so the Ice
  Bar shows their app's icon, and clicking one opens the system overflow.
- Clock, Control Center and other items hosted by `MenuBarAgent` (Sound, Now
  Playing, Wi‑Fi, …) can't be dragged from the Layout editor. You can still
  Command-drag them yourself. Their Layout tiles are dimmed; the tooltip and
  the alert on a click say why, per item.
- Opening the Layout editor shows every item until you leave it.

## How it works

**Enumeration.** Items are read through Accessibility from each running app's
extras menu bar. Items without a stable identifier are tracked by process-local
AX equality. MenuBarAgent's overflow button is excluded, and an item whose frame
overlaps that button or another item is treated as not drawn: items in the
system overflow report stale frames stacked on the button.

**Hiding.** Ice owns a blank status item immediately to the left of its visible
button. To hide, Ice widens it so `MenuBarAgent`'s own overflow takes everything
to its left, sized from Ice's position relative to the notch. To show, Ice
withdraws it, because even a one-point item reserves a visible slot. Changes are
coalesced to one every 300 ms so rapid clicks don't stack overflow animations.
No private API is used.

**Alignment.** Before hiding, Ice checks through its own accessibility frames
that the blank item sits directly left of its button. If it doesn't, Ice moves
only its own blank item with one native Command-drag. System hit testing returns
MenuBarAgent's unidentified host element there, so the drag is accepted only when
that element's frame matches Ice's own boundary frame.

**Ice Bar.** In Ice Bar mode the hidden items stay concealed, and only the bar
opens and closes. Clicking an item reveals the hidden items, clicks the item
where MenuBarAgent draws it, and conceals them again once its menu closes.

**Thumbnails.** Other apps' status item images aren't available through any
API. One Retina screenshot of the menu bar strip is cropped using fresh AX frames,
and the glyph is separated from the bar's background. Concealed items aren't
drawn, so Ice Bar images are captured just before concealing and whenever items
are revealed. Screen Recording is only needed for these images. The image cache
is set up before the first item scan, so the capture before the first conceal
at launch works (before 0.12.0-macos27.129 it was skipped, and every tile showed
its app's icon until Layout or an Ice Bar click revealed the items).

Since 0.12.0-macos27.132 every opening of the Ice Bar refreshes it (unless one
did within 2 s): Ice lays a still picture of the menu bar over it
(`MenuBarFreezeOverlay`, a window just above status-bar level), reveals the
hidden items underneath, captures every tile, and conceals again, in about a
second. The captures leave the picture out (`SCContentFilter(display:excludingWindows:)`
still sees the status items under an opaque window, measured on 27.2), so the
bar doesn't visibly change. If a process may own an item Ice hasn't read (a
hidden app's process, or any app launched since the last read while revealed),
the refresh also rescans every app's items. Without a picture of every menu
bar the refresh reveals only when a tile is missing or unread. The picture
takes the clicks meant for the bar: under it the revealed items push Ice's
button left (x 1891 → 1825 on the Dell, 2026-11-30), so a click let through
would hit another item. A mouse-up on the pictured Ice button counts as a
click on the button (a slower double click's second click, or closing the
Ice Bar again); any other click on the picture is lost, closes the Ice Bar
and ends the refresh. Before .132 a
tile kept the image from whenever it was first taken (OneDrive's sync state,
Teams' presence), and an app restarted while concealed was missing until
Settings ▸ Layout revealed the items: its old process's snapshot was kept
because its bundle was still running, so the new process was never looked
for. Snapshots of runtime-identity items now go with their process.

## Hardening in this branch

- Ice never drags its boundary without a user action. Launch and background
  refreshes leave items expanded if alignment would need a drag.
- Native drags and clicks wait until no modifiers or buttons are held and
  nothing was typed in the last half second. Keyboard input is suppressed while
  the synthetic Command key is down.
- The Layout editor can't drag items hosted by `MenuBarAgent`. Synthetic drags
  of those items crashed `MenuBarAgent` during testing of #980.
- After a spacer is widened, Ice confirms that its own button is still on the
  bar; otherwise it withdraws the spacers and shows everything.
- `MenuBarItemService` accepts ad-hoc-signed builds
  ([jordanbaird/Ice#950](https://github.com/jordanbaird/Ice/pull/950)).
- Probe tools that posted real input or used the private assessment-mode API
  were removed.

## Troubleshooting

Set `defaults write com.jordanbaird.Ice DebugDumpMacOS27Glyphs -bool true` to
write menu bar captures, per-item crops and their frames to
`~/Library/Caches/com.jordanbaird.Ice/GlyphDebug`.

Useful log lines (`/usr/bin/log show --predicate 'subsystem == "com.jordanbaird.Ice"'`):
`Ice Bar capture (hidden): N captured, M of K without an image` before each
conceal, `Ice Bar refresh: N tiles, M without an image, K processes with unread
items (…)` and `Ice Bar refresh done after … (every tile captured: …)` on each
opening, `Showing every item on the menu bar` / `Concealing the hidden items
again` for the double-click toggle, `Concealing; allowed apps: …`, `Apps in the visible section: …` when
that memory changes, and the `runs from … but LaunchServices resolves it to …`
warning described under the assessment mode.

`defaults write com.jordanbaird.Ice MacOS27DebugCommands -bool true` (read at
launch) lets a script press Ice's button without Accessibility: post the
distributed notification `com.jordanbaird.Ice.debugCommand` with the object
`click`, `doubleClick` or `state` (logs whether all items are shown, the Ice
Bar is open, a click-through is active and the items are concealed), or,
while a refresh has its picture up, `pictureClickButton` / `pictureClickAway`
(a click sent through the picture's own window; the window server's delivery
to it is the one step these don't cover). See `MacOS27DebugCommands.swift`.

## Building

You need Xcode 27. SwiftUI's `@State` is a macro in the macOS 27 SDK, and its
plugin only ships with Xcode, so Command Line Tools can't build Ice.

To build a locally signed copy without an Apple Developer team:

```sh
xcodebuild -project Ice.xcodeproj -scheme Ice -configuration Release \
  -derivedDataPath build \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  ENABLE_HARDENED_RUNTIME=NO \
  build
```

Hardened runtime has to be off for an ad-hoc build. Otherwise library validation
refuses to load the embedded Sparkle framework, which keeps Sparkle's own Team
ID, and Ice crashes at launch with "Library missing".

Copy `build/Build/Products/Release/Ice.app` to `/Applications`, then grant
Accessibility (required) and Screen Recording (optional) when asked. An ad-hoc
signature changes on every build, so macOS may ask for these permissions again
after you rebuild.

## Unit tests

The decision logic has standalone tests that build with `swiftc`:

```sh
xcrun swiftc -O Ice/MenuBar/MenuBarItems/MacOS27NativeBoundary.swift \
  Tests/NativeMenuBarBoundaryTests.swift -o /tmp/ice-boundary-tests && /tmp/ice-boundary-tests
xcrun swiftc -O Ice/MenuBar/LayoutBar/MenuBarGlyphImage.swift \
  Tests/MenuBarGlyphImageTests.swift -o /tmp/ice-glyph-image-tests && /tmp/ice-glyph-image-tests
xcrun swiftc -O -parse-as-library Ice/MenuBar/MenuBarItems/MacOS27DynamicItemState.swift \
  Tests/MacOS27DynamicItemStateTests.swift -o /tmp/ice-dynamic-item-tests && /tmp/ice-dynamic-item-tests
```

## Attribution

The macOS 27 compatibility work is by PWB97 in
[jordanbaird/Ice#980](https://github.com/jordanbaird/Ice/pull/980).
Accessibility enumeration was adapted from the GPLv3
[Thaw project](https://github.com/thaw-app/Thaw).

## Additions in this fork (kganjam/Ice, `kg/macos-27`)

Measured on 27.0 with probe status items (2304-pt Dell without a notch and
the 2056-pt MacBook panel):

- MenuBarAgent recomputes the overflow live, leftmost-first, from the total
  width; nothing is sticky. A widened item is accepted only if the bar fits
  after everything left of it has overflowed, and no single item may exceed
  half the bar including its own padding. Wider items are dropped silently.
- The concealing length is read from the frontmost app's `AXMenuBar`
  (`getApplicationMenuFrame()` returns nil on an external display) and
  re-fitted when the display or the frontmost app changes. What one item
  can't carry becomes blank leading width on Ice's own button.
- Items whose owner exposes no `AXExtrasMenuBar` are invisible to Ice. One
  that sorts between the spacer and Ice's button can never be hidden. The
  alignment now checks the pixel gap and re-creates the spacer at a bisected
  preferred position until MenuBarAgent inserts it directly beside the
  button (`reinsertSpacerAdjacent`), which needs no pointer input. The
  winning value is kept under the base autosave key.

### Disallowed-apps mode (opt-in)

`defaults write com.jordanbaird.Ice MacOS27DisallowHiddenApps -bool true`
(relaunch Ice; `-bool false` to go back). Requires Full Disk Access for Ice.

Instead of a spacer, hiding the section turns the owning apps' "Allow in
the Menu Bar" switch off in Control Center's record
(`group.com.apple.controlcenter` › `trackedApplications`) and restarts
MenuBarAgent (`killall`; `launchctl kickstart` is refused under SIP), a
one-to-two-second blink. MenuBarAgent honours the switch only when it
starts. A disallowed item is not laid out, so there is no « and no blank
space. Showing the section re-allows and restarts again; quitting Ice or
turning the flag off re-allows everything. The Ice Bar lists disallowed
apps by icon; clicking one activates the app.

Limits: only apps present in the record can be disallowed (MenuBarAgent's
own modules, Apple apps that never registered there, and items Ice cannot
enumerate stay visible; hide those in System Settings or the app itself).

### Assessment mode (opt-in, live)

`defaults write com.jordanbaird.Ice MacOS27AssessmentMode -bool true`
(relaunch Ice). Takes precedence over the disallowed-apps mode.

Uses `MBAssessmentModeAssertion` (private MenuBarClientCore framework, the
allow-list mode baaar, Hidden and Bartender's macOS 27 builds use). Hiding
activates an assertion that keeps Ice and the visible section's apps on the
bar; MenuBarAgent removes every other app's items from the layout at once.
No spacer, no «, no blank space, no restart, and apps that never registered
in the Allow record (ChatGPT Classic) are hidden too. An Ice Bar reveal
lifts the assertion, so click-through stays live. The assertion dies with
Ice. Only nine system items survive an assertion (battery, Bluetooth,
clock, displays, keyboard brightness, sound, Wi‑Fi, screen mirroring,
Control Center); Spotlight, user switching, Siri and the like are hidden
with the rest.

The allow-list holds bundle identifiers only (`VisibilityRestrictionAllowList
.allowing(systemItems:bundleIdentifiers:)` in MenuBarClientCore). MenuBarAgent
names a status item's app by bundle identifier only for the copy that
LaunchServices resolves the identifier to; any other copy is tracked by its
executable path (an `adhocBinary` in Control Center's `trackedApplications`
record), and an assertion removes it even though its identifier is allowed.
Seen with AudioAnchor run from Xcode's DerivedData while a byte-identical copy
sat in /Applications: `urlForApplication(withBundleIdentifier:)` returned the
/Applications copy. Ice logs `<id> runs from <path>, but LaunchServices
resolves it to <path>` once per copy and lists that app's visible items in the
Ice Bar, so they stay reachable. To keep the app on the bar, run the copy
LaunchServices resolves (and point its login item at that copy).

Layout moves are native Command-drags placed relative to Ice's boundary
spacer. This mode keeps the spacer withdrawn, so before 0.12.0-macos27.130
every Layout move failed (`Can't find Ice's items … boundary: false`, then
`Could not reconcile macOS 27 with the final desired Layout order`). While a
Layout move runs, the spacer is now shown one point wide, as in the spacer
mode. MenuBarAgent items other than the nine kept ones (Now Playing, user
switching, …) are removed by an assertion wherever they sit; the Ice Bar
lists those that are in the visible section.

Scripts and agents without Accessibility permission can request Layout moves
through defaults (`MacOS27LayoutRequests`, applied once a few seconds after
launch, then removed; see `MacOS27LayoutRequests.swift`):

```sh
defaults write com.jordanbaird.Ice MacOS27LayoutRequests -array \
  '{ item = "ru.keepcoder.Telegram"; section = hidden; }' \
  '{ item = "com.kganjam.gestalt"; leftOf = "com.parallels.desktop.console"; }'
```

The allow-list is Ice, `MacOS27AssessmentAlwaysAllowed`, the apps of the
visible section's items, and every app remembered as having a visible item
(`visibleApps` in `MacOS27MenuBarController.layout.v3`). That memory is per
app, so it outlives runtime item identities: an app restarted while items are
concealed has a new identity, and its item is drawn (and so enumerated and
classified) only if the app is still allowed. Before 0.12.0-macos27.129 such
an app dropped out of the allow-list and stayed hidden until Layout was opened.
An app leaves the memory when none of its items is in the visible section.
Apps whose items are all hidden are remembered too (`hiddenApps`): one that
starts after the conceal (at login, or after an update) has an item that was
never drawn and so isn't enumerated; the next Ice Bar refresh rescans for
that process. Items whose process has
no bundle identifier (ChatGPT Classic's helper) can't be allowed at all and
are listed in the Ice Bar when they are in the visible section.

Apps Ice cannot enumerate (no `AXExtrasMenuBar`: Parallels Desktop,
MacMixer) never reach the visible section, so an assertion removes them.
Keep them on the bar with
`defaults write com.jordanbaird.Ice MacOS27AssessmentAlwaysAllowed -array com.parallels.vm com.macmixer.app`
(read on every hide, no relaunch). The Parallels icon in Coherence belongs
to the VM process (`com.parallels.vm`), not `com.parallels.desktop.console`.

### Item identity

An item's persisted identity is its accessibility identifier, or a
per-session runtime identity when it has none. Runtime identities change
whenever Ice or the app starts; the Ice Bar's tile order
(`MacOS27IceBarOrder`) stores them as app plus ordinal
(`<bundle id>:Ice.RuntimeItem@<n>`), so the order survives restarts. OneDrive exposes its tooltip
as the identifier ("OneDrive — Personal\nLooking for changes…"), so only
the first line is used; earlier layouts with one entry per status text are
collapsed on the next scan.
