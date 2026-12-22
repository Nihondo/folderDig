# folderDig

folderDig shows a folder's contents as a menu. Hold a modifier key and right-click a folder in Finder, then move through its subfolders as submenus and choose a file to open it.

## Requirements

- macOS 14 or later

## Install

1. Move `folderDig.app` to the Applications folder and open it. The settings window appears.
2. If macOS shows "Background Items Added", allow folderDig. You can also turn it on later in **System Settings ▸ General ▸ Login Items & Extensions**. folderDig runs a small background agent that catches the click and shows the menu.
3. Allow **Accessibility** when macOS asks. You can also click **Allow Accessibility…** in the **Opening** pane of the settings window and turn on folderDig in **System Settings ▸ Privacy & Security ▸ Accessibility**.
4. The **General** pane shows a green dot for the background agent, and the **Opening** pane shows **Allowed** for Accessibility, when everything is ready.

## Use

### Modifier-right-click a folder

Hold **Command (⌘)** (the default key) and right-click a folder in Finder. Instead of Finder's menu, a popup menu opens with the folder's contents. Right-clicking the background of a Finder window or the desktop shows the contents of that folder. Right-clicking a folder or volume in the Finder sidebar (for example Documents, iCloud Drive or Dropbox) shows its contents too.

- Choose a file to open it with its default app.
- Click a folder to open it in Finder. Pointing at it without clicking shows its contents as a submenu.
- Each folder's menu also starts with **Open "name"**, which opens that folder in Finder. You can hide it in the **Popup Menu** pane.
- Hold **Option** to change **Open** into **Show in Finder**. Option-clicking a folder also shows it in Finder.
- Folders are read only when you open them, so you can go as deep as you like.
- **N more items…** appears when a folder has more items than the limit. It opens the folder in Finder.
- Aliases and symbolic links of folders open as submenus with the original folder's contents. Modifier-right-clicking an alias of a folder shows the original folder.
- Files, apps, sidebar items that are not folders (Recents, AirDrop, tags, devices, network) and other apps' windows are not affected. Right-clicking them with the keys held shows the usual menu.

### Right-click an item in the popup menu

Right-click (or ⌃-click) a file or folder in the popup menu to show commands for that item in a submenu next to it. The popup stays open, and pointing at another item puts the usual item back:

- **Open**, and **Open With ▸** another app (the default app comes first).
- **Show in Finder**, **Get Info** and **Quick Look**.
- **Copy** (paste it in Finder to copy the item) and **Copy Path**.
- **Share ▸** and **Move to Trash**.

The first time you choose **Get Info**, macOS asks whether folderDig may control Finder. Allow it, because Finder opens the Get Info window.

### Choose the keys

In the **Opening** pane of the settings window, choose the keys under **Modifier-Click** or turn this off.

- You can choose any combination of ⌃ Control, ⌥ Option, ⇧ Shift, ⌘ Command and fn, such as ⌥⇧. The click opens the popup only when exactly the chosen keys are held.
- When the keys include ⌃, a ⌃-click (Control-click with the main button) also opens the popup, because macOS treats it as a right-click.

### Long press (optional)

Turn on **Open with a long press** in the **Opening** pane, then press and hold the left button on a folder (or a window's background, the desktop, or a folder in the sidebar) in Finder. After the hold time (default 0.5 s) the popup menu opens.

- Releasing sooner, or moving the pointer, clicks or drags as usual. If you pause before dragging, the popup may open instead, so a longer hold time can help.
- Holds with a modifier key (for example ⌘ for multiple selection) are not affected.
- It needs the same **Accessibility** permission as modifier-right-click.

### Services menu

Right-click a folder and choose **Services ▸ Dig into Folder with folderDig** to open the same popup menu without the modifier keys.

- On some macOS versions this item is under **Quick Actions** or appears directly in the menu.
- To assign a keyboard shortcut, go to **System Settings ▸ Keyboard ▸ Keyboard Shortcuts… ▸ Services ▸ Files and Folders**.
- In iCloud Drive and cloud storage folders (Dropbox, OneDrive, Google Drive and others), the first listing of a folder may take a few seconds.

## Settings

Open folderDig again from the Applications folder to show the settings window. Choose a pane in the sidebar.

| Pane | Setting | Description |
| --- | --- | --- |
| General | Background agent | Shows whether the agent is running, with buttons to fix it. |
| Opening | Use modifier-click | Turns modifier-right-click on or off (default on). |
| | Modifier key | Keys to hold during a right-click: any combination of ⌃ Control, ⌥ Option, ⇧ Shift, ⌘ Command (default) and fn. |
| | Open with a long press | Opens the popup when the left button is held on a folder (default off). |
| | Hold time | How long to hold the button (0.3–1.5 s, default 0.5 s). |
| | Accessibility | Shows whether the permission that modifier-click and long press need is allowed, with a button to allow it. |
| Popup Menu | Items per folder | Items listed in each folder of the popup menu (default 500). |
| | Show icons | Show file icons in the menu. |
| | Show "Open" item for each folder | Start each folder's menu with **Open "name"** (default on). When off, open a folder by clicking its item; the folder the popup was opened for can no longer be opened from the popup. |
| | Show hidden files | Include files whose names start with a dot and other hidden items. |
| | Show folders first | List folders before files. |
| Updates | Check for Updates… | Checks for a new version now. The pane also shows the current version and the last check. |
| | Check for updates automatically | Checks once a day (default on). |
| | Download and install updates automatically | Downloads updates in the background and installs them when folderDig quits, for example when you log out (default off). |
| About folderDig | — | Shows the version and copyright. |

When you install an update, folderDig restarts its background agent by itself.

## Troubleshooting

- **Modifier-right-click shows Finder's menu.**
  - Check that **Use modifier-click** is on and **Accessibility** shows **Allowed** in the **Opening** pane of the settings window.
  - Hold exactly the keys shown next to **Shortcut** in that pane. An extra key, such as ⇧ with ⌘ alone chosen, shows Finder's menu.
  - If you just allowed Accessibility, wait a few seconds; folderDig picks up the permission automatically.
  - It works on folders, aliases of folders, window backgrounds, the desktop and folders in the sidebar, not on files or other sidebar items.
  - Check that the background agent shows a green dot in the **General** pane. If not, click **Re-register Agent**.
- **Folders in Documents, Desktop or Downloads show "Cannot Read Folder".**
  - Allow folderDig when macOS asks for access.
  - You can also turn folderDig on in **System Settings ▸ Privacy & Security ▸ Files and Folders**.
- **Get Info does nothing.**
  - Turn on Finder under folderDig in **System Settings ▸ Privacy & Security ▸ Automation**.
- **Right-clicking an item in the popup does not show its commands.**
  - The popup needs **Accessibility** permission for this, as for modifier-click.
- **The Services item is missing.**
  - Log out and back in after installing.
  - Or check that **Dig into Folder with folderDig** is turned on in **System Settings ▸ Keyboard ▸ Keyboard Shortcuts… ▸ Services**.

## Uninstall

1. Turn off folderDig in **System Settings ▸ General ▸ Login Items & Extensions**.
2. Move `folderDig.app` to the Trash.
