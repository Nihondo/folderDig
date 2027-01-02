# CLAUDE.md

Guidance for Claude Code and other developers working in this repository.

## Project overview

folderDig shows a folder's contents as a popup `NSMenu` whose submenus are loaded lazily, so it has no depth limit. It is a macOS app (direct distribution, not the Mac App Store) with two entry points:

- **Modifier-right-click** (main route). Right-clicking a Finder folder while holding the configured modifier keys skips Finder's menu and opens the popup.
- **Services ▸ Dig into Folder with folderDig.** Opens the same popup without modifier keys, and can take a keyboard shortcut.

The project started with a Finder Sync extension (`folderDig ▸ …` in Finder's context menu). It was removed on 2026-12-21 at the user's request; see "Removed: Finder Sync extension" below and [docs/plan.md](docs/plan.md) §0.

## Architecture

```
Finder right-click ──CGEvent tap──▶ folderDig.app as launchd agent   (not sandboxed, LSUIElement)
Services menu ─────NSServices─────▶   ├ ModifierClickMonitor + FinderItemLocator (AX hit test)
                                      ├ FinderServiceProvider
                                      ├ PopupMenuController (lazy NSMenu) + ItemContextMenu
                                      ├ DirectoryScanner + DirectoryListingCache
                                      ├ FolderLinkResolver, EntryOpener
                                      └ SettingsWindowController / SettingsView
```

### One executable, two modes (`Sources/FolderDigApp/FolderDigApp.swift`)

- **agent**: launchd starts `Contents/MacOS/folderDig` with `FOLDERDIG_LAUNCHED_BY_LAUNCHD=1` (set in the launchd plist). It installs the modifier-click event tap and stays resident. Reopen (double-clicking the app while the agent runs) shows the settings window.
- **interactive**: started by the user. It registers the agent (`AgentRegistration.registerIfNeeded()`, `SMAppService.agent`) and shows settings after a 400 ms delay. It quits when the settings window closes. If a Services request arrives during the delay, it shows the popup instead and quits afterwards: `terminateWhenIdle()` waits 1 s (async Open With / Move to Trash requests), then polls every 500 ms until no window is visible (Quick Look panel, sharing-service windows). After each wait it checks extraction, popup and windows again. There is one waiting task (`idleQuitTask`), and a new Services request cancels it.
- Both modes set `NSApp.servicesProvider`, because Launch Services may route the Services request to either process. Only the agent installs the event tap, so a click is never handled twice.

### Launchd agent

- `Sources/LaunchAgents/com.dmng.folderDig.agent.plist` is copied to `Contents/Library/LaunchAgents/` by the `Install Launch Agent plist` post-compile script in `project.yml`, as `SMAppService.agent(plistName:)` requires.
- Keys used: `BundleProgram`, `RunAtLoad`, `KeepAlive.SuccessfulExit = false`, `LimitLoadToSessionType = Aqua`, `ProcessType = Interactive`. There are no `MachServices`.
- After changing the plist, re-register the agent (settings ▸ General ▸ **Re-register Agent**). `launchctl kickstart` keeps the old job definition.
- Identifiers: `SharedConstants.agentLabel` / `agentPlistName` (`com.dmng.folderDig.agent(.plist)`).

### Modifier-click (`Sources/FolderDigApp/ModifierClick/`)

- `ModifierClickMonitor` installs an active `CGEvent` tap (`.cgSessionEventTap`, `.headInsertEventTap`) for right and left mouse down, dragged and up.
  - Left clicks count only as ⌃-clicks (macOS treats them as secondary clicks) and only when the keys include ⌃. A left mouse down without ⌃ leaves after one flag test, without reading the settings.
  - Right and left buttons have separate swallow states (`isSwallowingRightClick` / `isSwallowingLeftClick`).
  - On a match it swallows the whole click and calls `PopupMenuController.show(for:)` asynchronously. Every other event passes through unchanged.
  - It re-enables itself on `tapDisabledByTimeout` / `tapDisabledByUserInput`.
- The tap and the AX hit test need **Accessibility** permission. At start the agent prompts once if a trigger is on and the permission is `.denied`. Until permission is granted, it retries `installTap()` every 3 s. The permission is tied to the code signature, so builds must be team-signed.
- **Per-app permission (macOS 27.3, 2027-01-02, GitHub issue #1).** The permission is now called System & App Protection Override, and the user can allow control of chosen apps only. `AXIsProcessTrusted()` can be `true` then (AXUIElement.h), so the settings said **Allowed** although the triggers did not work. `AccessibilityPermission.status` therefore has three values: `.granted` (all apps, checked with `kAXTrustedCheckTargetAllApplications`), `.someAppsOnly` and `.denied`. Do not use `AXIsProcessTrusted()` alone to decide whether the tap can work. Finder alone is not enough. Measured on 27.3.1 with a test app that could control Finder only: `CGEvent.tapCreate` succeeds and the tap reports itself enabled, but it receives no event at all, not even over Finder; the AX hit test on Finder works, also through the system-wide element. So a successful `tapCreate` proves nothing, and the tap is created only with `.granted`. Whether Input Monitoring in addition would make the tap work was not tested. The agent does not prompt for `.someAppsOnly`, because the user has already chosen; the settings explain what is missing. **How the user allows all apps** (checked on 27.3.1 in a VM): no prompt appears; the request only puts folderDig under **+ ▸ Recently Requested**, and choosing it there shows **Choose Apps** / **Override System Protections**. Access to some apps cannot be widened in place: folderDig must be removed from the list with **−** and added again. "Control Your Entire Mac and All Apps" is only a label of apps that already have full access, not a switch; 0.9.4 and its README told users to turn it on, which was wrong. Check such instructions in the real System Settings, not only in its string tables. The URL anchor `Privacy_Accessibility` still means this pane (`Privacy_AccessibilityApps` is the separate new Accessibility pane).
- `FinderItemLocator.folder(at:)` hit-tests with `AXUIElementCopyElementAtPosition` (0.2 s messaging timeout) and accepts only elements owned by Finder. Finder item elements expose `AXURL`, verified on macOS 27.2 for list/column items and desktop icons. The search walks up from the hit element:
  1. An element with `AXURL` is the item.
  2. `AXRow` / `AXCell` hold the URL on a descendant.
  3. A small `AXGroup` with 1–3 children wraps one icon-view item.
  4. A list container means a background click. The folder is the common parent of the listed items (the first item plus at least one sibling), which rules out the sidebar.
  5. An empty list, or the scroll area that holds all columns of a column view (parent `AXBrowser`), returns `nil`, so the click passes through to Finder.
  6. An element with the subrole `AXDesktop` (a group inside a scroll area), or a scroll area without a window ancestor, is the desktop, which maps to `~/Desktop`. This is checked before steps 3 and 4: the desktop group also lists volumes, and when these came first, step 4 took their parent `/Volumes` (fixed 2026-12-29).
  7. An `AXRow` with no URL is a sidebar row (2026-12-22). Sidebar rows, cells and texts carry only the display name, no `AXURL` (verified on macOS 27.2). `FinderSidebarLocations` (`Sources/FolderDigApp/ModifierClick/FinderSidebarLocations.swift`) matches the name, and the row's occurrence among same-named rows, against candidates in sidebar order: `LSSharedFileList` Favorites (`com.apple.LSSharedFileList.FavoriteItems`), iCloud Drive (`~/Library/Mobile Documents/com~apple~CloudDocs`, localized name), `LSSharedFileList` Locations (`…FavoriteVolumes`: cloud storage, home, volumes) and `FileManager.mountedVolumeURLs` (external disks are missing from the Locations list). A folder in both Favorites and Locations has two rows, so it is two candidates; a row beyond the candidates (a tag with a folder's name) returns `nil`. Section headers (`AXIdentifier` `xSidebarHeader` on the text) are not counted. Names are compared through `comparableName` (whitespace to a plain space, direction marks dropped, NFC): the sidebar writes "iCloud Drive" with a no-break space (U+00A0), so a plain comparison missed it (reported by the user 2026-12-22). Non-file items (Recents, AirDrop, tags, devices, headers) do not match and pass through. `LSSharedFileList` is deprecated since 10.11 but works; it is called only through the `SharedFileListReading` protocol so the deprecated conformance does not warn, and with the list names as strings because Swift 6 rejects the C constants. The `.sfl3` files under `~/Library/Application Support/com.apple.sharedfilelist/` need Full Disk Access, so they are not read.
- A clicked item goes through `FolderLinkResolver.container(for:)` (`Sources/FolderDigApp/Opening/`): folders, ZIP archives and symbolic links to either are used as they are, and a Finder alias whose target is a folder or ZIP archive resolves to that target (`URL(resolvingAliasFileAt:options: [.withoutUI, .withoutMounting])`). The background-click path does not resolve aliases. Other files and packages resolve to `nil`, so Finder's menu appears as usual.
- **Long press** (optional, `longPressEnabled` default off, `longPressDuration` 0.3–1.5 s default 0.5; `AppSettings.longPressDuration()` is `nil` when off). A left mouse down without modifiers (`ModifierClickKeys.held(in:).isEmpty`) passes through to Finder and starts a `DispatchWorkItem` timer; `LongPressTracker` (Core, unit-tested) cancels it when the pointer moves more than 3 pt, which is less than Finder's drag threshold. A mouse up or a new mouse down also cancels it. When the timer fires, the button must still be down (`CGEventSource.buttonState`), the window under the pointer must belong to Finder (`FinderItemLocator.finderProcess(at:)` through `WindowOwner`: `NSWindow.windowNumber(at:belowWindowWithWindowNumber:)` plus `CGWindowListCopyWindowInfo`; it keeps the AX hit test out of other apps) and `FinderItemLocator` must find a folder. Then the monitor posts a synthetic `leftMouseUp` with the original click state to Finder's pid (`postToPid`, which bypasses the session taps) so Finder ends its own click/drag tracking, opens the popup, and swallows the real drags until the release (`isSwallowingLongPressDrags`). The real release must pass through: the window server routes mouse events to the window that got the press until it sees the release, so swallowing it left Finder receiving drags once the pointer left the menu (reported by the user on 2026-12-22; the fix was verified by the user the same day). The synthetic `postToPid` release does not reset that routing. Known risk: pausing before a drag opens the popup. Sidebar rows navigate on the real release (to the pressed row, wherever the release lands; a `postToPid` release does nothing there), but with the popup open the release did not navigate (measured 2026-12-22 with HID-posted events).
- **Long press on a background Finder window** (2026-12-29): the earlier check, Finder being frontmost, was replaced with the window's owner. Measured: while an item, a view's background or the desktop is pressed, Finder stays inactive until the release, so the old check always failed there.
- **Browsing with the button held** (2026-12-29): the swallowed drags are reported through `onHeldDrag` to `PopupMenuController.pointerDragged(to:)`, which posts a `mouseMoved` `CGEvent` at `.cghidEventTap`; menu tracking then highlights items and opens submenus. **Test this with a real mouse:** `NSApp.postEvent` and `postToPid` (moved or dragged) worked when the press and drags were HID-posted, but were ignored during a physical press (measured by the user, five variants; only the HID post worked). Movements within 8 pt of where the popup opened are held back, so a release there does not choose the first item. Measured with a test app: `NSMenu` notices the release by itself, although the event goes to Finder: about 0.3 s later it runs the item under the pointer, or closes the menu when there is none. So do not send the item's action on release; it would open twice. Folder items (no action) are opened by `handleRelease`. A release without movement leaves the menu open only within about 0.5 s of its opening; later `NSMenu` closes it (this was so before the change).
- `onFolder` must start the popup from `RunLoop.main.perform` (`showPopup(for:onClose:)`), not from a main-queue block: `popUp` returns only when the menu closes, and until then the main queue and main-actor tasks would not run (measured).
- `ModifierClickKeys` (in Core, unit-tested) is an `OptionSet` of ⌃⌥⇧⌘fn stored as an `Int`. `matches(_:)` requires exactly the chosen keys among ⌃⌥⇧⌘fn (`.maskSecondaryFn` for fn); an empty set never matches. Caps Lock and similar flags are ignored.
- Settings: `modifierClickEnabled` (Bool) and `modifierClickKeys` (Int). `AppSettings.modifierClickKeys()` returns `nil` when off or empty. `AppSettings.migrateLegacyModifierSetting(in:)`, called from `registerDefaults`, converts the single-key `modifierClickTrigger` string of earlier builds and removes it.

### Popup menu (`Sources/FolderDigApp/Popup/PopupMenuController.swift`)

- `NSMenu.popUp(positioning:at:in:)` at the mouse location; folder submenus are filled in `menuNeedsUpdate`.
- Each folder menu starts with `Open "<name>"` plus an Option-alternate `Show "<name>" in Finder` and a separator (`addHeader`, `addOpenFolderItem`), unless `showsOpenFolderItem` (default true, Popup Menu pane) is off. Without it the root folder can be opened only from its parent's list (".."), or through `N more items…`. `N more items…` opens the folder in Finder.
- **".." item** (2026-12-30, `showsParentFolderItem`, default off). Its submenu lists the parent folder; clicking it opens the parent like any folder item. The user chose a submenu over reopening the popup in place. Only the first menu and the menus reached through ".." have it (`menusOfferingParent`); elsewhere the parent is the menu to the left.
  - Its `representedObject` is a `ParentFolder`, not a `URL`, so it gets no command menu: the title does not name the folder, and Move to Trash would be dangerous there.
  - `FolderLinkResolver.parentFolder(of:)` works on the path alone and is `nil` for `/`, for the top of iCloud Drive, whose parent `~/Library/Mobile Documents` is internal to macOS, and for `/Volumes` (user decision, 2026-12-30): it lists the disks like Finder's Computer, and going on to `/` would silently change to the startup disk, which `/Volumes` lists by name anyway. A ZIP archive's parent is the folder that holds it.
  - If the parent is a package (a popup on `Some.app/Contents`), its menu is a `Container.package` and clicking ".." does nothing, because opening it would run the app.
- Clicking a folder item itself opens the folder (Option: reveal). AppKit sends no action for items with submenus, so `MenuClickWatcher` (an active session tap, `.tailAppendEventTap`, installed only while `popUp` runs, in either process) reports left/right mouse-up and passes it on. `menu(_:willHighlight:)` keeps `highlightedItem`; a `nil` highlight clears it only when it comes from the item's own menu, because an opening submenu reports `nil` for itself. On a release over a folder item (`submenu != nil`, `representedObject` = folder URL) the controller calls `cancelTracking()` and opens the folder after `popUp` returns. The modifier-click's own rightMouseUp is swallowed by the agent's head-inserted active tap, so it never reaches the watcher. Keyboard Return on a folder item still only opens the submenu.
- **Item command menu.** A right mouse down, or a left mouse down with ⌃, is offered to `handleSecondaryPress()`. If the highlighted item belongs to a folder menu (`containerByMenu`) and has a URL `representedObject` (files, folders, links and the `Open "<name>"` header; not `N more items…`, whose title does not say that commands would apply to the whole folder), the watcher swallows the whole click (down, drags, up) and the controller attaches `ItemContextMenu.makeMenu()` as that item's submenu (`commandsAttachments` keeps the original submenu, `nil` for files). The popup stays open.
  - AppKit refuses a second menu while one tracks: a nested `NSMenu.popUp` returns `false` at once (measured 2026-12-22). The first version closed the popup and popped the command menu afterwards; the user rejected it because the file list disappeared.
  - Measured with a test app: replacing the submenu of a highlighted item whose submenu is open closes it and opens the new one at once; a submenu attached to a highlighted item without one opens on the next `mouseMoved`, so the controller posts one at the current pointer location (`postMouseMovedInPlace`, via `RunLoop.main.perform(inModes: [.common])`). Removing an open submenu closes it.
  - The command menu's delegate is the controller, so `highlightedItem` follows the pointer into it and a click on a command is not taken for a click on the item. When the item's menu highlights another item, `scheduleCommandsRestore()` restores the original submenu on the next run-loop pass, if the item is no longer highlighted. An item of a parent menu does so too, unless it leads to the item. This goes by the controller's `highlightedItem`: a closed submenu keeps naming its old `NSMenu.highlightedItem` (measured 2026-12-29).
  - Commands: Open, Open With ▸ (`NSWorkspace.urlForApplication(toOpen:)` first as "%@ (default)", then `urlsForApplications(toOpen:)` sorted), Show in Finder, Show Package Contents ▸ (packages only), Open in Terminal (folders only; Terminal.app), Get Info, Quick Look, Copy (`NSURL` on the pasteboard), Copy Path, Paste Here (folders only), Share ▸ (`NSSharingServicePicker.standardShareMenuItem`; the picker is kept until the menu closes), Move to Trash (`NSWorkspace.recycle`, no confirmation, like Finder).
  - Get Info (`EntryOpener.showInfo`) runs an `NSAppleScript` that tells Finder `open information window of (POSIX file … as alias)`; there is no public API. It needs `NSAppleEventsUsageDescription` (Info.plist, localized in `*.lproj/InfoPlist.strings`) and the hardened-runtime entitlement `com.apple.security.automation.apple-events`. Without the Automation permission it only logs an error.
  - **Show Package Contents** (2026-12-30): the controller makes a lazy menu (`Container.package`) that `ItemContextMenu` puts in the command menu. It has no `Open "<name>"` item and a disabled `N more items…`, because opening a package runs the app. Items in it have commands too, so `commandsAttachments` is a stack; `restoreSubmenus(exceptLeadingTo:)` pops those the highlighted item is not in. `commandMenus` keeps every command menu until the popup closes: `containerByMenu` and `populatedMenus` go by `ObjectIdentifier`, and a new menu can get the identifier of a released one and then stay empty (seen in a harness).
  - **Paste Here** (2026-12-30): `FilePaster` (app) reads the clipboard and shows failures; `FileCopier` (Core, unit-tested) copies into an `.itemReplacementDirectory` on the destination's volume, then moves into place with `renamex_np(RENAME_EXCL)`. It never moves the source or replaces anything ("name copy", "name copy 2"), and refuses a folder pasted into itself (paths compared as bytes). The destination is resolved first: for a link, macOS makes the temporary folder on the volume of the link, and the move failed with EXDEV. If the system's temporary folder cannot be made on that volume (measured: a disk whose top level is not writable), a hidden `.folderDig-<UUID>` in the destination is used. `Protection` lifts locks, missing write permission and access control lists for the move and sets them again; ~/Documents and the like deny deletion, and could not be pasted without it. After a failure it also makes the temporary folder deletable. There is no progress and no Finder undo; asking Finder by Apple Events was rejected, because it would require the Automation permission. The menu checks only the clipboard's types; contents are read when the command is chosen, because macOS can ask the user first (`NSPasteboard.accessBehavior`). On the development Mac it was `.alwaysAllow` for a new app too, so the question itself was not seen. `terminateWhenIdle()` waits for `isPasting`, also when the settings window is closed after a Services request.
  - Quick Look: `QuickLookPresenter` (`Sources/FolderDigApp/Popup/QuickLookPresenter.swift`) is the `QLPreviewPanelDataSource`; `AppDelegate` overrides `acceptsPreviewPanelControl` / `begin…` / `endPreviewPanelControl` (nonisolated NSObject methods, so they use `MainActor.assumeIsolated`) and forwards to it.
  - Finder's real context menu was rejected: there is no public API to show it from another app.
- **Space preview** (2026-12-29, `PreviewPanelController`). `MenuClickWatcher` also taps key events and offers Space without modifiers to `onSpace`; an accepted press is swallowed with its repeats and release. The panel (`.nonactivatingPanel`, ignores the mouse, level `.popUpMenu`) shows a `QLThumbnailGenerator` image (480 pt at most) or the icon, and follows the highlighted file until Space is pressed again. `showsImagePreviews` (default off) also shows images after 0.3 s without a key press.
  - Only items without a submenu are previewed; folders, ZIP archives and items whose command menu is attached hide the panel. `QLPreviewView` was not used, because the menu keeps all input and a still image is enough.
  - Videos and sounds (`UTType.movie` / `.audio`; not playlists, which could load remote files) play automatically while following (`PreviewMediaPlayer`, `AVPlayer`; 0.3 s after the pointer moves to another one). `PreviewPanel` puts an `AVPlayerLayer` over the thumbnail and shows the position. `cancelLoading()` stops playback, so every change of item, Space, a command menu and closing do. Formats that `AVAsset` cannot play keep the thumbnail. External media references are forbidden (`AVAssetReferenceRestrictions.forbidAll`); with the default policy, files that point to a server or hold a playlist under another extension sent no request either (measured 2026-12-29).
  - `AVPlayer` needs the main queue: in a menu opened from a main-queue block its time stayed at 0 (measured 2026-12-29). `FolderDigApp.showPopup(for:onClose:)` therefore opens every popup, also the Services one, from `RunLoop.main.perform`.
  - Files inside archives are extracted without alerts (`extractForPreview`, 100 MB at most); only the latest copy is kept, and it is deleted when the popup closes. Cloud placeholders (`URL.isCloudPlaceholder`) show their icon, so nothing is downloaded.
  - Callbacks use `MainRunLoop.perform` (common modes). `PreviewPanelLayout` (Core, unit-tested) places the panel right of all open menus, else left. On macOS 27 a menu's window has a transparent margin of about 75 pt around the menu; it is derived from the root menu's `NSMenu.size`.
- Aliases and symbolic links to folders become submenus of the target via `FolderLinkResolver.linkedContainer(of:)`. It checks the entry's type identifier (`com.apple.alias-file` / `public.symlink`) first, so other entries cost no disk access. Loading is lazy, so a link cycle goes only as deep as the user browses.
  - The item of a Finder alias has an `Alias` (own URL and target) as its `representedObject`, and `ItemContextMenu.Subject.item` carries both URLs. Only opening (click, Open, Open With, Open in Terminal, Quick Look) uses the target. Until 2026-12-29 all commands did, so Move to Trash moved the original folder.
  - `FolderLinkResolver.isFolder(_:)` reads `isPackageKey` from the resolved path: for a symbolic link the value describes the link, so links to apps used to count as folders.

### ZIP archives (2026-12-24)

- Entries whose type conforms to `public.zip-archive` (`.zip`, also `.jar` and `.cbz`; not Office documents or `.epub`) become lazy submenus, and modifier-click, long press and the Services entry (`NSSendFileTypes`) accept them as roots. `PopupMenuController.Container` says what a menu lists: a folder, an archive, or a folder inside an archive.
- `ZipDirectoryParser` (Core) reads only the central directory (ZIP64, data before the archive). There is no public Apple API for ZIP listing, and own code was needed for names anyway: names without the UTF-8 flag are tried as UTF-8 (macOS omits the flag), then code page 932, then 437, for the whole archive at once. Input is untrusted: check every offset, drop paths with `..`, cap directory size (64 MB), depth and the memory for derived paths (128 MB). Path separators are compared as bytes/scalars, because "/" plus a combining mark is a different `Character`.
- Paths are looked up as `ArchivePath`, which compares bytes: Swift strings that differ only in Unicode normalization are equal, and an archive can hold both. Folder records are kept for their dates; folders derived from paths have none.
- `ZipArchive` (Core, Sendable) holds the tree and extracts one file (stored or deflate) with size and CRC-32 checks. It copies `com.apple.quarantine` from the open archive (any read error other than "no attribute" fails the extraction) and never sets the executable bit, so extraction does not bypass Gatekeeper. Symbolic links are listed disabled and never created.
- It is parsed again for every popup (100,000 entries: 0.12 s). A dataless cloud file (`SF_DATALESS`) is refused with `notDownloaded`, because reading it on hover would download the whole archive on the main thread.
- `ArchiveFileExtractor` extracts off the main thread to `<tmp>/com.dmng.folderDig.extracted/<UUID>/` and deletes folders older than 24 h on the next extraction. Files to be opened are read-only, so edits are not lost with the temporary copy; Copy makes a writable one. `terminateWhenIdle()` waits for `isExtracting`.
- `representedObject` is an `ArchiveFile` for files inside an archive and `nil` for folders inside one, which have no click action or command menu. Nested ZIP archives are plain files.

### Menu item images on macOS 27

macOS 27 hides `NSMenuItem.image` by default. NSMenuItem.h says: "AppKit determines the visibility of menu item images, and will typically hide images". Always set icons with `NSMenuItem.setAlwaysVisibleImage(_:)` (`Sources/FolderDigShared/NSMenuItem+VisibleImage.swift`), which also sets `preferredImageVisibility = .visible`. Do not assign `item.image` directly.

### Listing and settings

- `DirectoryScanner.listEntries(of:options:)` filters hidden items and sorts (folders first, `localizedStandardCompare`). `ScanOptions` holds `showsHiddenFiles`, `foldersFirst` and `sortOrder` (`ListingSortOrder`: name, date modified, date added; dates newest first, items without a date last, ties by name).
- Modification dates are read with `lstat` on every listing, not cached: changing a file does not change its folder's `st_mtimespec`, so cached dates would go stale. Added dates are cached. With `showsDates` (default on) the date sorted by is also shown as an `NSMenuItemBadge` (`ListingDateText`: the time for today, else the short date); nothing is shown when sorting by name. Files in ZIP archives use their MS-DOS date for both orders.
- `DirectoryEntry.isFolder` is `true` for real folders only; packages, symbolic links and aliases are `false`.
- A symbolic link to a folder is listed through its `realpath` (`DirectoryListingCache.followingLink`, before the cache is looked up, so a link that now points elsewhere never gives paths in its old target), because `contentsOfDirectory(at:)` fails on a link with ENOTDIR; its entries have paths in the target. Until 2026-12-30 such links showed `Cannot Read Folder`.
- `DirectoryListingCache` is an LRU cache (500 directories) keyed by path. Each entry is validated against the directory's `st_mtimespec`.
- Settings are `UserDefaults` keys in `AppSettings` (`Sources/FolderDigApp/Settings/AppSettings.swift`). `SettingsView` binds them with `@AppStorage`, and the agent reads them on every request.
- The settings window is a fixed 740×420 `HStack` of a sidebar `List` (220 pt, `.listStyle(.sidebar)`) and a grouped `Form` for the selected `SettingsPane`, so it fits a 1080p display. Panes are grouped by purpose (2026-12-22): **General** (agent status), **Opening** (`openingPane`: sections Modifier-Click, Long Press, a single Accessibility section shared by both click triggers, and Services as text), **Popup Menu** (items per folder, icons, the `Open "<name>"` switch, a Listing section with sort order / dates / hidden files / folders first, and a Preview section), **Updates** (`updatesPane`) and **About folderDig** (`aboutPane`: icon, version, description, `NSHumanReadableCopyright`, Sparkle credit). The Opening pane scrolls inside the window; the modifier keys are compact symbol checkboxes in one row (`keyCheckbox`, key name as tooltip). The selected pane is stored under `settingsPane`; an old stored value (`modifierClick`, `longPress`, `listing`) no longer decodes, so `@AppStorage` falls back to General. `SettingsPane.id` must be the pane itself, or `List(selection:)` never shows a selection. `NavigationSplitView` was tried and dropped: it did not keep its column width in this fixed-size window and truncated the pane names. The window has a standard title bar and is opened only by reopening the app.

### App icon

- `Sources/Resources/AppIcon.icon` (Icon Composer format; `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon` in `project.yml`; XcodeGen adds it as `wrapper.icon`). actool puts the macOS 26+ icon in `Assets.car` and a masked fallback in `AppIcon.icns` for older systems.
- The single layer `Assets/folderDig.png` is full-bleed 1024×1024: the rounded body of the artwork `images/folderDig.png` cropped, scaled to 1024 and laid on its own vertical gradient (top `#3157BC`, bottom `#131074`, also the `.icon` fill), so the system's squircle mask cuts it. Specks of alpha ≤ 3 around the body in the source were dropped. `glass` and translucency are off.
- A classic `AppIcon.appiconset` with the 824-pt body on a 1024 canvas was tried first: macOS 27 shows such an icon small on a gray plate, so it was dropped.
- `NSWorkspace.icon(forFile:)` on the built app may return a cached icon; to check a new icon, copy the app to a new path and read the icon there.

### Sparkle updates (`Sources/FolderDigApp/Update/AppUpdateController.swift`)

- Sparkle 2 is a Swift package in `project.yml` (`majorVersion: 2.9.1`, resolved 2.11.0); XcodeGen embeds `Sparkle.framework`. `AppUpdateController` (ported from PopSnip, same author) wraps `SPUStandardUpdaterController` as `.shared`, publishes `canCheckForUpdates`, `lastUpdateCheckDate` and the two automatic flags for the Updates pane, and is the updater and standard-user-driver delegate.
- `Info.plist`: `SUFeedURL` = `https://products.desireforwealth.com/appcast/folderdig/appcast.xml` (naming shared with the author's other apps; published from `../products`, see Release), `SUPublicEDKey`, `SUEnableAutomaticChecks` true, `SUScheduledCheckInterval` 86400, `SUAutomaticallyUpdate` false, `SUAllowsAutomaticUpdates` true.
- The EdDSA private key is in the login keychain, item "Private key for signing Sparkle updates", account `com.dmng.folderDig` (the author's convention: one key per app, account = bundle-id style). Print the public key with `<SourcePackages>/artifacts/sparkle/Sparkle/bin/generate_keys --account com.dmng.folderDig -p`; sign a release archive with `sign_update --account com.dmng.folderDig <archive>` and put `sparkle:edSignature` / `length` in the appcast. Never commit the private key.
- Both modes start the updater (`_ = AppUpdateController.shared` in `applicationDidFinishLaunching`); the resident agent runs the scheduled checks. `supportsGentleScheduledUpdateReminders` returns true: there is no Dock icon or status item, Sparkle's alert (shown without focus for scheduled checks) is the reminder, and this silences Sparkle's background-app warning.
- **Agent restart after an update.** Sparkle relaunches the app through Launch Services, which starts the interactive mode, and the agent exited with status 0, so launchd (`KeepAlive.SuccessfulExit = false`) does not restart it. `updaterWillRelaunchApplication` sets `restartsAgentAfterUpdate` in UserDefaults; an interactive launch that finds it clears it, calls `AgentRegistration.reregister()` (which starts the updated agent) and quits without showing settings. The agent clears a stale flag at start. Verified with the real update from 0.9.0 to 0.9.1 (2026-12-24): the updated agent started and installed the event tap without a new Accessibility prompt.

### Removed: Finder Sync extension (2026-12-21)

Removed: the `FolderDigFinderSync` target (`FinderSync`, `FinderMenuBuilder`, `MenuActionRegistry`, `AgentClient`), its entitlements and app group, the agent's XPC service (`AgentXPCService`, `FolderDigAgentXPC`, Mach service), `MenuNode`/`MenuPayload`, `DirectoryScanner.buildTree`, the Finder-menu settings (levels, items per folder, items in total) and `FolderDigTeamIdentifier`. Do not reintroduce them without a new decision; the reasons they existed (Finder copies menus, no lazy loading, sandboxed extension reaching the agent) are recorded in docs/plan.md.

### Source layout

| Path | Targets | Contents |
| --- | --- | --- |
| `Sources/FolderDigShared/` | app, tests | `SharedConstants`, `NSMenuItem+VisibleImage`, `Localizable.xcstrings` |
| `Sources/FolderDigCore/` | app, tests | `ScanOptions`, `DirectoryScanner`, `DirectoryListingCache`, `ModifierClickKeys`, `LongPressTracker`, `PreviewPanelLayout`, `ListingDateText`, `FileCopier`, `ZipDirectoryParser`, `ZipArchive`, `URL.isCloudPlaceholder` |
| `Sources/FolderDigApp/` | app | entry point, agent registration, popup (+ item context menu, preview panel, Quick Look), services, settings, Sparkle updates (`Update/`), opening/link resolution, modifier-click (event tap + AX locator) |
| `Sources/Resources/` | app | `Info.plist` (`NSServices`, `LSUIElement`, `NSAppleEventsUsageDescription`, Sparkle `SU*` keys), `*.lproj/ServicesMenu.strings`, `*.lproj/InfoPlist.strings`, `AppIcon.icon` |
| `FolderDigTests/` | tests | scanner, cache, modifier-key, long-press, preview-layout, date-text, file-copy, ZIP, link and sidebar-name tests (compile Core/Shared, `FolderLinkResolver` and `FinderSidebarLocations` directly; no host app) |

## Build and test

Requirements: Xcode 27.3+ (the macOS 27.3 SDK has the per-app Accessibility constants), XcodeGen, and an Apple Development certificate. Create `Configurations/DevelopmentTeam.local.xcconfig` (gitignored) containing `DEVELOPMENT_TEAM = <TEAM_ID>`. The build fails early without it, because an ad-hoc signature would lose the Accessibility permission on every build.

```sh
xcodegen generate
# Build outside Dropbox: Dropbox adds xattrs that break `codesign --verify --strict`.
xcodebuild -project folderDig.xcodeproj -scheme folderDig -configuration Debug \
  -derivedDataPath ~/Library/Developer/Xcode/DerivedData/folderDig-dev -allowProvisioningUpdates build
xcodebuild -project folderDig.xcodeproj -scheme folderDig -destination 'platform=macOS' \
  -derivedDataPath ~/Library/Developer/Xcode/DerivedData/folderDig-dev -allowProvisioningUpdates test
```

The unit tests do not launch the app, so running them never registers the agent. Run `xcodegen generate` after adding or removing source files.

## Release

The product page, manual and appcast live in the sibling repository `../products` (see its CLAUDE.md). Its entry is `tools/products/folderdig.toml` (slug `folderdig`, order 28, `[sparkle] enabled`, icon `products/icons/folderDig.png`, lead image `products/images/folderdig_lead.png`, a 1600×900 copy of this repository's `images/folderdig_lead.png` (1672×941 original)). The manual pages are generated from this repository's `README_ja.md` / `README.md`; an image the READMEs reference as `./images/<name>` must exist as `products/images/<name>` in products, so the READMEs use the lowercase `folderdig_lead.png` (the file system is case-insensitive, so both spellings cannot live side by side).

1. Bump `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `project.yml` (first release: 0.9.0), then `xcodegen generate`.
2. Archive in Xcode, sign with Developer ID Application, notarize, and zip the app as `folderDig.zip`.
3. The `products` pipeline downloads `https://github.com/Nihondo/folderDig/releases/latest/download/folderDig.zip` and reads release notes through the GitHub API without authentication, so the repository must stay **public** (made public on 2026-12-22 for v0.9.0).
4. Create a GitHub Release tagged `v<MARKETING_VERSION>` with `folderDig.zip` attached. Body convention: one heading, English bullets, then Japanese bullets.
5. In `../products`, run `./release.sh folderdig`. It signs with the keychain account `com.dmng.folderDig`, writes `appcast/folderdig/appcast.xml`, updates the TOML `[release]` and the release-notes cache, and rebuilds the pages. Review the diff, commit and push; Cloudflare deploys it.
6. After installing the update from the previous version, check that the agent was restarted (`launchctl print gui/$(id -u)/com.dmng.folderDig.agent`).

## Development workflow

**When a Developer ID copy is installed in `/Applications`, do not register the Debug build as the agent.** Both have the same bundle ID but different signatures (2026-12-29): launchd's job keeps a launch constraint for the signature type it was submitted with, so after a switch the agent is killed (`Launch Constraint Violation`, then `EX_CONFIG`), and the Accessibility permission of the installed copy does not apply to an Apple Development signature. The settings window can still say **Running**, because it shows the `SMAppService` registration, not the process. Instead, build with the same signature and replace the installed app (keep the old one under a name that does not end in `.app`):

```sh
xcodebuild -project folderDig.xcodeproj -scheme folderDig -configuration Release \
  -derivedDataPath ~/Library/Developer/Xcode/DerivedData/folderDig-devid \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Developer ID Application" \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build
```

Then open it and click settings ▸ General ▸ **Re-register Agent**, a second time if the agent does not start (the first attempt can still fail with the old constraint). Check for `Modifier-click event tap installed` in the log. The steps below apply when no Developer ID copy is installed.

1. Build, then run `scripts/dev-reset.sh <path>/folderDig.app`. It re-registers the app with lsregister, refreshes the Services menu (`pbs -update`) and restarts the agent.
2. Open the app once to register the agent. If another copy (such as the one in `/Applications`) is already registered, the script restarts that copy: open the build with `open -n` and click settings ▸ General ▸ **Re-register Agent**. Accessibility may then need to be allowed again. macOS may ask you to allow it under System Settings ▸ General ▸ Login Items & Extensions.
3. Logs: `/usr/bin/log stream --predicate 'subsystem == "com.dmng.folderDig"' --level debug`. Lifecycle events are logged at `notice`, so `log show` keeps them.
4. Debugging the agent: use Xcode ▸ Debug ▸ Attach to Process ▸ `folderDig`, picking the process whose path is `Contents/MacOS/folderDig` (started by launchd). Running the scheme from Xcode starts interactive mode, not the agent.
5. Inspect the agent with `launchctl print gui/$(id -u)/com.dmng.folderDig.agent`.

## Verification status (2026-12-21, macOS 27.2.1)

Verified after removing the Finder Sync extension:
- 19 unit tests pass; no compiler warnings.
- The built app has no `PlugIns`, the launchd plist has no `MachServices`, and `codesign --verify --strict --deep` passes outside Dropbox.
- The agent was re-registered, runs, and installs the event tap. The extension was unregistered with `pluginkit -r`.
- The settings window shows four panes in Japanese without truncated names.

Verified manually by the user after the removal (2026-12-21):
- Modifier-right-click opens the popup.
- Aliases of folders inside the popup open as submenus of the original folder.
- Modifier-right-click works inside iCloud Drive / `~/Library/CloudStorage` folders.
- Clicking a folder item in the popup opens it (Option-click reveals it), from both modifier-click and the Services menu (2026-12-22).
- Item command submenu (2026-12-22): right-clicking a file or folder item keeps the popup open and shows the commands beside the item; moving to another item restores it; the commands work without opening the item itself.
- Long press (2026-12-22): opens the popup on folders, backgrounds and the desktop; Finder is not left in a drag state; a long press on a selected item's name does not start renaming; plain clicks, double-clicks, drags and rubber-band selection are unaffected.

Verified manually by the user (before the removal, same code paths):
- `Services ▸ Dig into Folder with folderDig` shows the popup inside a Dropbox (File Provider) folder.
- After the `preferredImageVisibility` fix, popup menus show icons.
- ⌘-right-click, ⌥⇧-right-click and ⌃-click (left button) open the popup with the matching key sets. Plain clicks and drags are unaffected.
- Modifier-right-click on a Finder alias of a folder shows the original folder's contents.

Verified without a tracking menu (2026-12-24): 36 unit tests, and a scratch harness that ran the real `PopupMenuController` on ZIP archives (listing, root archive, link to an archive, damaged archive, opening a file).

Verified manually by the user with a notarized build in /Applications (2026-12-24): ZIP archives in the popup (browsing, opening, command menu) and on ZIP files in Finder.

Verified on 2026-12-29 with 47 unit tests, a warning-free build, and scratch harnesses that ran the real `PopupMenuController`, `PreviewPanelController` and `ModifierClickMonitor` with HID-posted events (opening was only logged; the installed agent was not replaced):
- Button held: three levels of submenus; a release on a file, on a folder, with Option (reveal) and outside the menu each acts exactly once or not at all; no drag reaches the pressed window.
- Long press on a folder item, a column's background and the desktop while another app is active.
- Preview: image, text, PDF and an image in a ZIP archive; following the pointer, hiding on folders and command menus, Space off, automatic mode, left side at the screen's right edge.

Verified manually by the user with a Developer ID build in /Applications (2026-12-29): browsing with the button held (release on a file, on a folder and outside the menu; no Finder drag; no pointer jitter), long press on a background Finder window, the Space preview, Open in Terminal, and the sort order and automatic preview settings.

Verified on 2026-12-29 with a scratch harness that ran the real `PreviewPanelController` while a menu was open, using silent files: MP4, portrait MOV, WAV and an MP4 in a ZIP archive play; moving to another item, Space and closing stop them; MKV and a damaged MP4 keep their picture or icon. A read-only scan of the desktop returned `~/Desktop` for all 75 background points.

Verified manually by the user with a Developer ID build in /Applications (2026-12-29): videos and sounds play with sound in the preview and stop on Space, on another item and on closing, also in a popup opened from Services; a long press on the desktop background shows `~/Desktop`, and on an external disk's icon that disk.

Verified on 2026-12-29 after the review fixes (docs/reviews, local only), with 52 unit tests, a scratch harness on the real `PopupMenuController` and a read-only scan of the sidebar: commands on an alias, no command menu on `N more items…`, restoring the item's submenu from a parent menu, one kept preview copy, and the right result for all 21 sidebar rows.

Verified on 2026-12-30 with 54 unit tests and a scratch harness that filled the menus of the real `PopupMenuController` without showing them: the ".." item with and without the `Open "<name>"` item, off by default, up to `/`, from a ZIP archive, an empty and an unreadable folder, stopping at iCloud Drive, not in ordinary subfolders; click and Option-click on it, no command menu.

Verified manually by the user with a Developer ID build in /Applications (2026-12-30): the ".." item works, asked about its submenu not opening by itself, the button held after a long press, and the screen edge. With a second build the same day: from an external disk ".." stops at `/Volumes`, and the symbolic link `Macintosh HD` there opens as a submenu (56 unit tests).

Verified on 2026-12-30 with 68 unit tests and a scratch harness that drove the real `PopupMenuController` without showing a menu: dates by order and setting (folders and ZIP archives), and command menus on folders, packages, items in a package and a package in a package, with the right submenus restored each time.

Verified on 2026-12-30 after the second review (docs/reviews, local only), with 72 unit tests and scratch harnesses: pasting through links to ExFAT and APFS disk images and onto a disk whose top level is not writable; the idle-quit logic of `AppDelegate` with stubs (a request that comes as the wait ends, settings closed while pasting); `MenuClickWatcher` after a lost release of the other button; ".." from `Some.app/Contents`.

Verified manually by the user with a Developer ID build of `d2d9455` in /Applications (2026-12-30): asked about the date badges, Paste Here (also in Dropbox, iCloud Drive and on an external disk), Show Package Contents, and the button held, the Space preview and ".." as before, the user reported no problems.

Verified on 2027-01-02 with 72 unit tests and a scratch harness that drew the real `SettingsView` with each `AccessibilityPermission.Status`: the three texts fit. On macOS 27.3.1 with permission for all apps, the all-apps check returns `true` and the installed agent's tap is enabled after a restart. The two 27.3 constants are weakly linked, so older systems can start the app.

Verified on 2027-01-02 on macOS 27.3.1 by the user with two test apps (own bundle IDs, so folderDig's permission was not touched): with Finder only, `AXIsProcessTrusted()` is `true` and the all-apps check `false`, at once and after a relaunch, which is `.someAppsOnly`; with the real `ModifierClickMonitor`, allowing all apps while it ran started the monitor within 2 s, and a modifier-click was detected without a restart.

Verified on 2027-01-02 with the released 0.9.4 in a macOS 27.3.1 VM: the settings show **Not allowed**, **Some apps only** (Finder only) and **Allowed** as the permission changes, without a relaunch; the agent has no tap with Finder only, and installs it after the change to all apps, in the same process.

Not yet verified:
- `MenuClickWatcher.forgetMissedRelease` with a real mouse: it asks for the hardware button state (`.hidSystemState`), which the harness replaced.
- Two real Services requests in a row in the interactive instance (`idleQuitTask`), and a sidebar tag with the name of a folder.
- The `/Volumes` fix while the desktop lists a volume first (this order could not be reproduced).
- Typing or arrow keys in the menu while the key tap is active.
- Icon-view and list-view windows for a long press in the background (measured in column view).
- `Not Downloaded` with a real cloud placeholder.
- Modifier-click with fn.
- Sidebar popups: the user found them working except iCloud Drive (2026-12-22), fixed by name normalization and not yet rechecked by hand. Measured with posted events: ⌃-right-click on Documents, Applications and OneDrive and long press on Applications and Dropbox open the popup without navigating the window; the name lookup, run on its own, returns the right folder for every Favorites/Locations row, including an external disk.
- Long press with a trackpad force click.
- External volumes.

Note: in zsh, `log` is a shell builtin. Use `/usr/bin/log show` / `/usr/bin/log stream`.

## Conventions

- Swift 6, strict concurrency `complete`, macOS 14.0 deployment target, XcodeGen (`project.yml` is the source of truth; do not edit the `.xcodeproj`).
- UI strings are English keys in `Sources/FolderDigShared/Localizable.xcstrings`, translated to Japanese. The Services menu title is localized in `Sources/Resources/*.lproj/ServicesMenu.strings`.
- Update `README.md` and `README_ja.md` together. Update `docs/plan.md` when the design or the verification status changes.
