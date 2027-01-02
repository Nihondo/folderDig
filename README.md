# folderDig

![folderDig](./images/folderdig_lead.png)

[日本語版 README](README_ja.md)

folderDig lets you browse a folder's contents as a popup menu right in Finder. Press and hold the left mouse button—or hold a modifier key and right-click—on a folder to walk through its subfolders as submenus and open or act on files without opening new Finder windows.

- **Open in place** — Trigger the popup with a left-button long press, a modifier-right-click, or the Services menu.
- **Browse as deep as you like** — Subfolders load only when you point at them. Folder aliases and symbolic links expand to their target folders.
- **Look inside ZIP archives** — ZIP archives open as submenus too, so you can browse them and open a single file without extracting the whole archive.
- **Works across Finder** — Open menus from folders, window backgrounds, the desktop, and folders or volumes in the Finder sidebar.
- **Act on items directly** — Open files, reveal items in Finder with Option, or right-click any item in the popup for Open With, Quick Look, Get Info, Copy Path, Share, and Move to Trash.

![Browsing folders and a ZIP archive in the popup menu, then right-clicking an item for more commands](./images/folderDig_menu.gif)

## Requirements

- macOS 14 or later

## Install & Setup

1. Move `folderDig.app` to the **Applications** folder and open it. The settings window opens.
2. When macOS shows **"Background Items Added"**, allow folderDig. You can also turn it on later in **System Settings ▸ General ▸ Login Items & Extensions**. folderDig runs a small background agent that listens for your trigger and shows the popup menu.
3. Allow **Accessibility** when macOS asks. You can also click **Allow Accessibility…** in the **Opening** pane of the settings window and turn on folderDig in **System Settings ▸ Privacy & Security ▸ Accessibility**.
   - **On macOS 27.3 or later**, this permission is called **System & App Protection Override**. Click **Allow Accessibility…** in the **Opening** pane, click **+** below the list, choose folderDig, and then choose **Override System Protections**. Allowing only Finder with **Choose Apps** is not enough, because folderDig has to receive clicks before Finder does.
   - This permission lets an app control your entire Mac. If you prefer not to allow it, you can still open the popup from the [Services menu](#3-services-menu-no-accessibility-permission-required).
4. Check that everything is ready: the **General** pane shows a green dot (**Running**) for the background agent, and the **Opening** pane shows a green dot (**Allowed**) for Accessibility.
5. **To use long press (recommended main trigger):** open the **Opening** pane and turn on **Open with a long press** (it is off by default; modifier-right-click is on by default).

> folderDig has no Dock icon or menu bar icon. To open the settings window again at any time, open `folderDig.app` from the Applications folder. Closing the settings window leaves the background agent running.

## Opening the Popup Menu

### Where it works

Long press and modifier-right-click work on:

- **Folders** in Finder (icon, list, and column views, as well as folders on the desktop)
- **Aliases and symbolic links to folders** (shows the original folder's contents)
- **ZIP archives** (shows the contents of the archive)
- **Finder window backgrounds and the desktop** (shows the contents of that folder or Desktop)
- **Folders and volumes in the Finder sidebar** (Favorites, iCloud Drive, Dropbox and other cloud folders, and mounted disks)

They do **not** affect other files, apps, non-folder sidebar items (Recents, AirDrop, tags, devices, network), or other apps' windows—normal clicking and Finder's usual context menu continue to work as expected.

### 1. Long press (left button)

1. In the **Opening** pane of the settings window, turn on **Open with a long press** (default: off).
2. In Finder, press and hold the left mouse button on a folder, ZIP archive, window background, desktop, or sidebar folder.
3. Keep the pointer still for the **Hold time** (0.3–1.5 s, default: 0.5 s) and the popup menu opens.
4. Release the button right away to browse the menu as usual. Or keep it held, move to the item you want, and release to open it; releasing outside the menu closes it.

Tips:
- Releasing sooner or moving the pointer clicks or drags as usual. If you pause briefly before dragging and the popup opens unintentionally, increase **Hold time** in the **Opening** pane.
- Holding a modifier key while pressing (for example, ⌘ to select multiple items) does not trigger a long press.
- It also works on Finder windows and the desktop while you are using another app.
- Requires **Accessibility** permission.

### 2. Modifier-right-click

Enabled by default with **Command (⌘)**.

1. Hold **⌘** (or your chosen keys) and right-click a supported folder or area in Finder.
2. Instead of Finder's usual menu, folderDig's popup menu opens with the folder's contents.

Customizing the keys:
- Open the **Opening** pane and configure **Modifier-Click** (or turn **Use modifier-click** off).
- Combine any of **⌃ Control**, **⌥ Option**, **⇧ Shift**, **⌘ Command**, and **fn** (for example, `⌥⇧`). The popup opens only when the **exact** chosen keys are held—pressing extra modifier keys shows Finder's usual menu.
- When your combination includes **⌃**, a **⌃-click** (Control + left button) also opens the popup, since macOS treats ⌃-click as a secondary click.
- Requires **Accessibility** permission.

### 3. Services menu (no Accessibility permission required)

You can also open the popup from Finder's standard context menu without using long press or modifier keys:

1. Right-click a folder or ZIP archive in Finder and choose **Services ▸ Dig into Folder with folderDig** (depending on your macOS version, it may appear under **Quick Actions** or directly in the context menu).
2. To assign a keyboard shortcut, go to **System Settings ▸ Keyboard ▸ Keyboard Shortcuts… ▸ Services ▸ Files and Folders**.

## Using the Popup Menu

### Browsing and opening items

| Action | Result |
| --- | --- |
| Point at a folder | Opens its contents as a submenu. Folders load lazily, so you can browse any depth. Folder aliases and symbolic links also open as submenus. |
| Point at a ZIP archive | Opens its contents as a submenu. See [ZIP archives](#zip-archives). |
| Click a file | Opens the file with its default app. |
| Click a folder | Opens that folder in Finder (requires **Accessibility** permission). |
| Point at **..** at the top of the popup | Opens the parent folder as a submenu, where you can point at **..** again to go further up. From an external disk, it goes up to the list of disks. Click it to open the parent folder in Finder. Turn this item on in the **Popup Menu** pane (default: off). |
| Choose **Open "name"** at the top of a folder menu | Opens that folder in Finder. You can hide this item in the **Popup Menu** pane. |
| Hold **Option (⌥)** | Switches **Open** to **Show "name" in Finder**. Option-clicking a folder item also reveals it in Finder. |
| Click **N more items…** | Shown when a folder exceeds the item limit (default: 500). Opens the folder in Finder. |
| Press **Space** on a file | Shows a preview of the file beside the menu. See [Previewing files](#previewing-files). |

- Empty folders show **No Items**; folders without read permission show **Cannot Read Folder**.
- In iCloud Drive and cloud storage folders (Dropbox, OneDrive, Google Drive, etc.), the first listing of a folder may take a few seconds.

### Previewing files

Point at a file in the popup and press **Space** to show a preview beside the menu. The menu stays open, and the preview changes as you point at other files. Press **Space** again to hide it.

- To preview images just by pointing at them, turn on **Preview images automatically** in the **Popup Menu** pane.
- Videos and sounds play at once, at the current system volume. Playback stops when you press **Space** again, point at another item or close the menu. A file in a format that macOS cannot play shows only its picture or icon.
- Other files are shown as a still picture. To scroll, turn pages, or pause and skip in a video, right-click the file and choose **Quick Look**.
- Folders and ZIP archives have no preview, because their contents open as a submenu. Files that are not downloaded from cloud storage, and files over 100 MB inside a ZIP archive, show only their icon.
- Requires **Accessibility** permission.

### ZIP archives

- Click a file inside an archive to open it. folderDig extracts only that file to a temporary folder; the archive itself does not change.
- The opened file is a **read-only** copy that is deleted later. To keep or edit it, right-click it, choose **Copy**, and paste it in Finder.
- Right-clicking a file inside an archive offers **Open**, **Open With**, **Quick Look**, and **Copy**. Folders inside an archive can only be browsed.
- Click the archive itself to open it with its default app, which usually extracts it (requires **Accessibility** permission).
- Archives in cloud storage that are not on your Mac show **Not Downloaded**. Download them in Finder first.
- Files in password-protected archives are listed but cannot be opened. A ZIP archive inside another archive opens like any other file.

### Right-clicking an item inside the popup (item actions)

Right-click (or **⌃-click**) any file or folder inside the popup menu to open an action submenu next to it while keeping the popup open. Pointing at another item restores the normal menu.

- **Open** — Opens the item with its default app.
- **Open With ▸** — Opens the item with another app (the default app appears first).
- **Show in Finder** — Reveals and selects the item in Finder.
- **Show Package Contents ▸** — Opens the contents of an app or other package as a submenu (packages only).
- **Open in Terminal** — Opens a Terminal window at the folder (folders only).
- **Get Info** — Opens Finder's Get Info window. The first time you use this, macOS asks whether folderDig may control Finder; allow it so Finder can open the window.
- **Quick Look** — Previews the item in Quick Look.
- **Copy** — Copies the item so you can paste it in Finder.
- **Copy Path** — Copies the full file path as text.
- **Paste Here** — Copies the files on the clipboard into that folder (folders only). Files are always copied, never moved, and nothing is replaced: if the name is taken, the copy is named "name copy". No progress is shown, and Finder's **Undo** does not undo it.
- **Share ▸** — Opens macOS sharing options.
- **Move to Trash** — Moves the item to the Trash immediately, just like Finder's Move to Trash.

On a Finder alias to a folder or ZIP archive, **Open**, **Open With**, **Open in Terminal**, **Quick Look** and **Paste Here** use the original. All other actions, including **Move to Trash**, apply to the alias itself.

> Item actions inside the popup menu require **Accessibility** permission.

## Settings

Open `folderDig.app` from the Applications folder to show the settings window, then choose a pane from the sidebar.

| Pane | Setting | Description |
| --- | --- | --- |
| **General** | Background agent | Shows whether the agent is running, with **Open Login Items Settings…** and **Re-register Agent** buttons. |
| **Opening** | Use modifier-click | Turns modifier-right-click on or off (default: on). |
| | Modifier key | Keys to hold during a right-click: any combination of ⌃, ⌥, ⇧, ⌘ (default), and fn. **Shortcut** displays the active combination. |
| | Open with a long press | Opens the popup by holding the left button on a folder or ZIP archive (default: off). |
| | Hold time | How long to hold the left button before the popup opens (0.3–1.5 s, default: 0.5 s). |
| | Accessibility | Shows whether Accessibility permission is allowed, with an **Allow Accessibility…** button when needed. **Some apps only** means that folderDig may control only the apps you chose, which is not enough (macOS 27.3 or later). |
| | Services | Explains how to open folderDig from the Services menu and assign a keyboard shortcut. |
| **Popup Menu** | Items per folder | Maximum items listed per folder in the popup menu (50–5000, default: 500). |
| | Show icons | Shows file and folder icons in the menu (default: on). |
| | Show “..” to go to the parent folder | Starts the popup with **..**, which leads to the parent folder (default: off). |
| | Show “Open” item for each folder | Starts each folder menu with **Open "name"** (default: on). When off, open a folder by clicking its item in the list. The folder the popup was opened for is in the list of its parent folder, which **..** shows. |
| | Show dates | When sorting by a date, shows that date at the right of each item, or the time for items from today (default: on). |
| | Show hidden files | Includes hidden files and folders such as dotfiles (default: off). |
| | Show folders first | Lists folders before files (default: on). |
| | Sort by | Orders items by **Name** (default), **Date Modified** or **Date Added**. Dates sort from newest to oldest. Items in ZIP archives use their modification date for both. |
| | Preview images automatically | Previews an image when the pointer rests on it, without pressing Space (default: off). |
| **Updates** | Check for Updates… | Checks for a new version immediately. Also displays the current version and last check date. |
| | Check for updates automatically | Checks once a day (default: on). |
| | Download and install updates automatically | Downloads updates in the background and installs them when folderDig quits, such as on log out (default: off). |
| **About folderDig** | — | Shows the app version, copyright, and Sparkle notice. |

When an update is installed, folderDig automatically restarts its background agent.

## Troubleshooting

- **Long press does not open the popup.**
  - Check that **Open with a long press** is turned on (it is off by default) and **Accessibility** shows **Allowed** in the **Opening** pane.
  - Keep the pointer still for the full **Hold time** without holding any modifier keys.
  - Make sure you are pressing on a supported target (a folder, folder alias, ZIP archive, window background, desktop, or sidebar folder) and that the background agent shows a green dot in the **General** pane.
- **Modifier-right-click shows Finder's menu.**
  - Check that **Use modifier-click** is on and **Accessibility** shows **Allowed** in the **Opening** pane.
  - Hold the **exact** keys shown next to **Shortcut** (holding an extra key, such as ⇧ when only ⌘ is set, shows Finder's menu).
  - If you just allowed Accessibility, wait a few seconds—folderDig detects the permission automatically.
  - If **Accessibility** shows **Some apps only**, open **System Settings ▸ Privacy & Security ▸ System & App Protection Override**, select folderDig in the list and remove it with **−**. Then add it again with **+** and choose **Override System Protections**. Long press needs this too.
  - Check that the background agent shows a green dot in the **General** pane. If not, click **Re-register Agent**.
- **Clicking a folder item or right-clicking an item in the popup does nothing.**
  - Both features require **Accessibility** permission, even when the popup was opened via the Services menu.
- **Folders in Documents, Desktop, or Downloads show "Cannot Read Folder".**
  - Allow access when macOS prompts, or turn on folderDig in **System Settings ▸ Privacy & Security ▸ Files and Folders**.
- **Get Info does nothing.**
  - Turn on **Finder** under **folderDig** in **System Settings ▸ Privacy & Security ▸ Automation**.
- **The Services menu item is missing.**
  - Log out and back in after installing, or check that **Dig into Folder with folderDig** is enabled in **System Settings ▸ Keyboard ▸ Keyboard Shortcuts… ▸ Services**.

## Uninstall

1. Turn off folderDig in **System Settings ▸ General ▸ Login Items & Extensions**.
2. Move `folderDig.app` to the Trash.
