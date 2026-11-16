# Pilot

A file browser for macOS 14+ combining TotalFinder (tabs, dual pane, folders on top, cut & paste)
with Path Finder's power tools (inspector, Drop Stack, batch rename, folder sizes, compare & sync, terminal).
It runs as a standalone SwiftUI app, so it needs no Finder injection and works with System Integrity Protection on.

## Build, run, test

```bash
./scripts/build-app.sh            # builds build/Pilot.app
./scripts/build-app.sh --install  # also copies it to ~/Applications
open build/Pilot.app
swift test                        # batch rename and folder comparison tests
```

You can also open `Package.swift` in Xcode and run the `Pilot` scheme. Preferences (terminal app,
default view, hidden files, folder sizes) are under Pilot ▸ Settings (⌘,).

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
| Sync active pane to the other | View ▸ Sync to Other Pane… |
| Cut / copy / paste files | ⌘X / ⌘C / ⌘V |
| Paste as move | ⌥⌘V |
| Open / enclosing folder | ⌘↓ or double-click / ⌘↑ |
| Back / forward | ⌘[ / ⌘] |
| Rename (several selected: batch rename) | Return |
| Quick Look | Space or ⌘Y |
| Move to Trash | ⌘⌫ |
| New folder | ⇧⌘N |
| Go to folder | ⇧⌘G |
| Show hidden files | ⇧⌘. |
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
- **Sidebar** — reorder favorites by dragging, right-click to remove, recent folders below (also Go ▸ Recent Folders).
- **Sorting** — sort by name, date added, modified or created, kind, file type and size, several at once:
  the toolbar's Sort button lists the levels highest priority first (drag to reorder, pick direction,
  add or remove levels). Clicking a column header makes that column the top level. "Folders always on top"
  is a separate switch there and in the View menu. Right-click the list header to show or hide columns.
- **Folder sizes** — View ▸ Calculate Folder Sizes fills and sorts the Size column; Recalculate refreshes.
- **Compare & sync** — in dual pane, compares the top level of both folders by name, size and date. Sync copies
  missing or newer items to the other pane and moves the replaced older versions to the Trash.
- **Terminal** — opens your chosen terminal app in the folder, or runs a one-off command and shows its output.

Drag files between panes, onto sidebar entries or breadcrumbs, or out to other apps. Within one volume a
drop moves, across volumes it copies, like Finder.

## Layout

- `Models/` — `BrowserModel` (window: tabs and actions), `TabModel`, `PaneModel` (listing, history, selection, filter), `SidebarStore` and `DropStack`, `AppSettings`
- `Services/` — file operations and clipboard, folder watcher, folder sizes, batch renamer, folder comparer, terminal launcher
- `Views/` — window, tab bar, sidebar and Drop Stack, list and column views, inspector, tool sheets
- `Commands/` — menu bar and keyboard shortcuts

## App icon

Concepts live in `Design/icons` (SVG sources, PNG renders and `concepts.png` side by side).
`./scripts/make-icon.sh Design/icons/<concept>.svg` builds `Resources/AppIcon.icns` from one and
remembers the choice in `Design/icons/CHOSEN`; `build-app.sh` bundles it.
