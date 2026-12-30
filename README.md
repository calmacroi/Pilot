# Pilot

A native file browser for macOS 14+ with tabs, dual pane, list and column views, cut & paste of files,
color labels, sorting remembered per folder, an inspector, a Drop Stack, batch rename, folder sizes and
terminal integration. It also works with servers over SFTP, with a transfer queue, folder sync and remote editing.
It runs as a standalone SwiftUI app, so it needs no Finder injection and works with System Integrity Protection on.

## Build, run, test

```bash
./scripts/build-app.sh            # builds build/Pilot.app
./scripts/build-app.sh --install  # also copies it to ~/Applications
open build/Pilot.app
swift test                        # includes SFTP tests against a private sshd on localhost
```

You can also open `Package.swift` in Xcode and run the `Pilot` scheme. Preferences (terminal app,
default view, hidden files, folder sizes) are under Pilot ▸ Settings (⌘,).

The app has its own help with instructions for every feature: Help ▸ Pilot Help (⌘?).

## Shortcuts

| Action | Keys |
|---|---|
| New tab / close tab | ⌘T / ⌘W |
| Next / previous tab | ⌃⇥ / ⌃⇧⇥, ⇧⌘] / ⇧⌘[ |
| Jump to tab 1–8, last tab | ⌘1–⌘8, ⌘9 |
| Dual pane on/off | ⌘U |
| Switch pane | ⌥⌘U, or ⇥ to move focus |
| Copy / move selection to other pane | F5 / F6 (or the context menu) |
| Compare panes (selects differences) | ⌃⌘K |
| Sync panes | ⌃⌘S |
| Quick Open (folders, servers, commands) | ⌘P |
| Connect to server | ⌘K |
| Find in subfolders | ⌘F |
| Refresh | ⌥⌘R |
| Cut / copy / paste files | ⌘X / ⌘C / ⌘V |
| Paste as move | ⌥⌘V |
| Open / enclosing folder | ⌘↓ or double-click / ⌘↑ |
| Back / forward | ⌘[ / ⌘] |
| Rename (several selected: batch rename) | Return |
| Quick Look | Space or ⌘Y |
| Move to Trash | ⌘⌫ |
| New folder | ⇧⌘N |
| Go to folder | ⇧⌘G |
| Show hidden files in this folder | ⇧⌘. |
| Color label (red, orange, yellow, green, blue, purple, gray) / none | ⌃1–⌃7 / ⌃0 |
| Copy POSIX path | ⌥⌘C, or right-click → Copy POSIX Path |
| List / column view | ⌥⌘1 / ⌥⌘2, or the toolbar switch |
| Column view: into / out of folder | → / ← |
| Inspector | ⌥⌘I |
| Filter current folder | toolbar Filter field |
| Select items matching a pattern | ⌃⌘A |
| Add to sidebar / Drop Stack | ⌃⌘T / ⌃⌘D |
| Open in Terminal / run a command here | ⇧⌘T / ⌃⌘R |

## Features

- **Path bar** — click the empty space right of the breadcrumbs (or the I-beam icon) to edit the POSIX path in place.
  Return goes there like Go to Folder (`~` works; a file path opens its folder with the file selected), Esc or clicking away cancels.
  A list below the field shows matching existing paths as you type: ↑/↓ pick one, Tab completes (and descends
  into folders), Return or a click goes there.
- **Inspector** — preview, size (folder sizes computed), dates, path and permissions for the selection.
- **Drop Stack** — bottom of the sidebar: drop files from anywhere, then copy or move them all to the current folder.
- **Sidebar** — drop folders or files on Favorites to add them there (nothing is copied or moved), reorder favorites by dragging, right-click to remove, recent folders below
  (also Go ▸ Recent Folders). Settings ▸ Sidebar sets the order of the sections and of the locations,
  and how transparent the sidebar is.
- **Sorting** — sort by name, date added, modified or created, kind, file type and size, several at once:
  the toolbar's Sort button lists the levels highest priority first (drag to reorder, pick direction,
  add or remove levels). Clicking a column header makes that column the top level. "Folders always on top"
  is a separate switch there and in the View menu. Right-click the list header to show or hide columns.
- **Color labels** — right-click ▸ Color, File ▸ Color or the inspector. These are Finder's own color tags, so both
  apps show the same; other tags are kept. Settings (⌘,) choose between coloring the whole row, the name only or
  nothing, and whether folder icons are colored too; the sidebar follows the same settings. Not available for files on servers.
  "Other Color…" opens a color picker; chosen colors join the seven standard ones. Finder shows the closest color it has,
  with a tag named after the value (`#1F8A70`). Remove a color in the inspector (right-click) or in Settings ▸ General.
- **Hidden files per folder** — ⇧⌘., the eye in the toolbar or a right-click shows or hides them for one folder, and
  Pilot remembers it for that folder. Settings ▸ General sets what all other folders do.
- **Locations** — disks and cloud folders (iCloud Drive, OneDrive, Google Drive, Dropbox …) are found by themselves.
  Settings ▸ Sidebar chooses which ones the sidebar shows and adds other folders; the section's + and a right-click
  do the same. Removing a location never touches the folder.
- **Sorting per folder** — every folder remembers its own order, also after being renamed or moved, and in column
  view each column follows its folder's. The path bar shows the current one (colored if it is the folder's own;
  click to edit). Folders without one use the default: "Make Default" in the sort editor changes it, "Use Default"
  returns a folder to it.
- **Folder sizes** — View ▸ Calculate Folder Sizes fills and sorts the Size column; Recalculate refreshes.
- **Servers (SFTP)** — ⌘K or Servers in the sidebar. Uses the system's `ssh`, so keys, the agent, jump hosts and
  aliases from `~/.ssh/config` work. Passwords can be kept in the keychain. Browse, copy, move, rename and delete like
  local files; deleting on a server is final. Typing `sftp://user@server/folder` in the path field works too.
- **Remote editing** — opening a server file downloads it, and every save uploads it again. Pilot asks first if the
  file was changed on the server in the meantime.
- **Activity** — the toolbar button lists all copies, moves and uploads with progress; two run at a time.
  Name conflicts offer Keep Both, Replace, Replace If Older, Skip and Stop. Replaced local files go to the Trash.
- **Sync** — compares both panes with all subfolders, one way or both ways, and lists every change before doing it.
- **Sync browsing** — View ▸ Sync Browsing makes both panes follow each other into subfolders.
- **Archives** — compress as zip, tar.gz or tar.xz; extract those and tar.bz2, 7z and rar.
- **Removing apps** — trashing an app offers to remove its files in ~/Library as well (can be turned off in Settings).
- **Compare files** — select two files and choose Compare Files (needs FileMerge from Xcode).
- **Terminal** — opens your chosen terminal app in the folder, or runs a one-off command and shows its output.

Drag files between panes, onto recent folders, locations or breadcrumbs, or out to other apps. Within one volume a
drop moves, across volumes it copies, like Finder.

## Layout

- `Models/` — `BrowserModel` (window: tabs and actions), `TabModel`, `PaneModel` (listing, history, selection, filter), `SidebarStore` and `DropStack`, `AppSettings`
- `Remote/` — SFTP client, password and host key prompts, connections and sessions, remote editing
- `Services/` — file operations and clipboard, folder watcher, folder sizes, batch renamer, folder comparer, terminal launcher
- `Views/` — window, tab bar, sidebar and Drop Stack, list and column views, inspector, tool sheets
- `Commands/` — menu bar and keyboard shortcuts
- `Help/` — the help window and its texts (`HelpContent.swift`); update them together with the features

## App icon

Concepts live in `Design/icons` (SVG sources, PNG renders and `concepts.png` side by side).
`./scripts/make-icon.sh Design/icons/<concept>.svg` builds `Resources/AppIcon.icns` from one and
remembers the choice in `Design/icons/CHOSEN`; `build-app.sh` bundles it.

## License

[MIT](LICENSE)
