import Foundation

/// A page of Pilot's help.
struct HelpTopic: Identifiable, Hashable {
    let id: String
    let title: String
    let symbol: String
    /// Extra words the search finds this topic by.
    var keywords = ""
    let blocks: [HelpBlock]
    /// Topics suggested at the end, by id.
    var related: [String] = []

    /// Everything the search looks through.
    var searchText: String {
        ([title, keywords] + blocks.flatMap(\.texts)).joined(separator: "\n")
    }

    static func == (left: HelpTopic, right: HelpTopic) -> Bool { left.id == right.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// A part of a help page. Texts may contain inline Markdown.
enum HelpBlock {
    case text(String)
    case heading(String)
    /// Numbered instructions.
    case steps([String])
    case bullets([String])
    /// Something to watch out for.
    case note(String)
    /// Actions with their keyboard shortcuts.
    case keys([(action: String, keys: String)])

    var texts: [String] {
        switch self {
        case .text(let text), .heading(let text), .note(let text): [text]
        case .steps(let texts), .bullets(let texts): texts
        case .keys(let rows): rows.flatMap { [$0.action, $0.keys] }
        }
    }
}

/// A group of topics in the help's table of contents.
struct HelpChapter: Identifiable {
    let title: String
    let topics: [HelpTopic]
    var id: String { title }
}

enum HelpContent {
    static let chapters = [gettingStarted, workingWithFiles, organizing, servers, tools, reference]
    static let topics = chapters.flatMap(\.topics)

    static func topic(_ id: String?) -> HelpTopic? { topics.first { $0.id == id } }

    /// Chapters with the topics containing every word; topics with a match in the title come first.
    static func search(_ text: String) -> [HelpChapter] {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return chapters }
        let found = topics.filter { topic in words.allSatisfy(topic.searchText.localizedStandardContains) }
        let inTitle = found.filter { topic in words.allSatisfy(topic.title.localizedStandardContains) }
        let others = found.filter { !inTitle.contains($0) }
        return [HelpChapter(title: "Best Matches", topics: inTitle), HelpChapter(title: inTitle.isEmpty ? "Results" : "Also Mentioned In", topics: others)]
            .filter { !$0.topics.isEmpty }
    }

    // MARK: Getting started

    private static let gettingStarted = HelpChapter(title: "Getting Started", topics: [
        HelpTopic(id: "welcome", title: "Welcome to Pilot", symbol: "sparkles", keywords: "introduction overview start", blocks: [
            .text("Pilot is a file browser for your Mac. It runs next to Finder, and both work with the same files, tags and Trash."),
            .heading("The window"),
            .bullets([
                "**Sidebar**: favorites, servers, recent folders and locations, with the Drop Stack at the bottom.",
                "**Tabs**: each tab shows its own folder, or two folders side by side.",
                "**File list**: as a list with columns of details, or as folders in columns.",
                "**Path bar** below the list: where you are, how the folder is sorted, and how much space is free.",
                "**Inspector** on the right, if you turn it on: preview and details of what you selected.",
            ]),
            .heading("Good first steps"),
            .steps([
                "Drag the folders you use most onto **Favorites** in the sidebar.",
                "Choose between list (⌥⌘1) and columns (⌥⌘2).",
                "Press ⌘U to see two folders side by side.",
                "Press ⌘P and type a few letters to jump to a folder or run a command.",
            ]),
        ], related: ["navigation", "sidebar", "shortcuts"]),
        HelpTopic(id: "navigation", title: "Moving Around", symbol: "arrow.left.arrow.right", keywords: "navigate open back forward path posix address go to folder", blocks: [
            .bullets([
                "Double-click a folder or press ⌘↓ to open it. ⌘↑ goes to the enclosing folder.",
                "⌘[ and ⌘] go back and forward.",
                "If you open several selected folders at once, each gets its own tab.",
                "The **Go** menu has shortcuts for common folders and lists your recent ones.",
            ]),
            .heading("Type a path"),
            .steps([
                "Click the empty space to the right of the path at the bottom of the window, or press ⇧⌘G for a separate window.",
                "Type or paste a path. `~` stands for your home folder.",
                "In the path bar, matching folders and files are listed while you type: ↑ and ↓ choose one, ⇥ completes it.",
                "Press Return to go there, or Esc to cancel.",
            ]),
            .text("A path to a file opens its folder with the file selected. An address such as `sftp://user@server/folder` opens a folder on a server."),
            .heading("Quick Open"),
            .text("⌘P finds favorites, servers, recent folders and commands by a few letters of their name."),
        ], related: ["views", "find", "sftp"]),
        HelpTopic(id: "views", title: "List and Column View", symbol: "rectangle.split.3x1", keywords: "layout columns header arrow keys", blocks: [
            .text("Switch with the control in the toolbar, or with ⌥⌘1 for the list and ⌥⌘2 for columns. New panes open in the view you used last."),
            .heading("List"),
            .text("Click a column header to sort by it. Right-click the headers to show or hide columns such as Date Added or File Type, and drag them to change their order."),
            .heading("Columns"),
            .bullets([
                "Click a folder to see its contents in the next column.",
                "→ moves into the next column and ← back.",
                "A folder opened from the sidebar always starts in the first column.",
                "Selecting a single file shows a preview column with its details.",
            ]),
        ], related: ["sorting", "hidden-files"]),
        HelpTopic(id: "tabs", title: "Tabs and Dual Pane", symbol: "rectangle.split.2x1", keywords: "split side by side two panes sync browsing window", blocks: [
            .heading("Tabs"),
            .bullets([
                "⌘T opens a tab and ⌘W closes it. ⌘N opens a new window.",
                "⌘1 to ⌘8 jump to a tab, ⌘9 to the last one.",
                "Drag tabs to change their order.",
            ]),
            .heading("Two folders side by side"),
            .bullets([
                "⌘U turns the second pane on or off for the current tab.",
                "⇥ or ⌥⌘U switches between the panes. Commands apply to the active one, which has a colored header.",
                "F5 copies the selection to the other pane and F6 moves it.",
            ]),
            .note("On many Mac keyboards you need to hold Fn for F5 and F6."),
            .text("**View ▸ Sync Browsing** makes both panes follow each other: open a subfolder in one, and the folder of the same name opens in the other."),
        ], related: ["sync", "copy-move"]),
    ])

    // MARK: Working with files

    private static let workingWithFiles = HelpChapter(title: "Working with Files", topics: [
        HelpTopic(id: "copy-move", title: "Copying and Moving", symbol: "doc.on.doc", keywords: "cut paste drag drop duplicate conflict replace merge keep both activity progress transfer cancel", blocks: [
            .heading("With the keyboard"),
            .bullets([
                "⌘C copies and ⌘X cuts. ⌘V pastes; files you cut are moved.",
                "⌥⌘V moves copied files instead of copying them.",
                "⌘D makes a duplicate in the same folder.",
            ]),
            .text("Pasting goes into the selected folder. If no single folder is selected, it goes into the folder you're looking at."),
            .heading("By dragging"),
            .text("Drag files onto a folder, into the other pane, or onto the path bar. On the same disk they are moved; to another disk or a server they are copied. Hold ⌥ to copy in any case."),
            .heading("If the name is taken"),
            .bullets([
                "**Keep Both** adds the new file under a different name.",
                "**Replace** swaps the files. On your Mac the old one goes to the Trash.",
                "**Replace If Older** only replaces files that are older than the new one.",
                "**Skip** leaves this file out, **Stop** ends the whole transfer.",
                "Two folders with the same name can be merged.",
            ]),
            .note("When you replace a file on a server, the old one is deleted for good."),
            .heading("Watching progress"),
            .text("The Activity button in the toolbar lists all copies, moves and uploads and lets you stop them. Two run at the same time; the rest wait."),
        ], related: ["drop-stack", "tabs", "delete"]),
        HelpTopic(id: "drop-stack", title: "Drop Stack", symbol: "tray.full", keywords: "shelf collect gather", blocks: [
            .text("The Drop Stack at the bottom of the sidebar collects files from different places, so you can copy or move them all at once."),
            .steps([
                "Drag files onto the Drop Stack, or select them and press ⌃⌘D.",
                "Open the folder they should go to, or select it.",
                "Click the ⋯ button on the Drop Stack and choose **Copy All** or **Move All**.",
            ]),
            .text("You can also drag single files out of the stack. Right-click one to show it or to remove it from the stack; the file itself stays where it is."),
            .note("Files on servers can't be added to the Drop Stack."),
        ], related: ["copy-move"]),
        HelpTopic(id: "rename", title: "Renaming", symbol: "pencil", keywords: "batch rename regular expression number sequence case", blocks: [
            .text("Select an item and press Return. With several items selected, the same key opens batch rename."),
            .heading("Batch rename"),
            .bullets([
                "**Replace Text**: find and replace, also with regular expressions.",
                "**Add Text**: before or after the name.",
                "**Number Sequence**: a name with a running number.",
                "**Change Case**: lowercase, UPPERCASE or Title Case.",
            ]),
            .text("The table shows every new name before anything happens. Names that would clash are marked in red, and you can't start until they are resolved."),
            .note("On servers, items can only be renamed one at a time."),
        ], related: ["select"]),
        HelpTopic(id: "select", title: "Selecting and Filtering", symbol: "checklist", keywords: "pattern wildcard regex select all filter", blocks: [
            .bullets([
                "⌘A selects everything in the folder.",
                "⌃⌘A selects by pattern: wildcards such as `*.jpg`, a part of the name, or a regular expression.",
                "The **Filter** field in the toolbar only shows items whose name contains your text. It is cleared when you change folder.",
            ]),
        ], related: ["find", "rename"]),
        HelpTopic(id: "find", title: "Finding Files", symbol: "magnifyingglass", keywords: "search subfolders", blocks: [
            .steps([
                "Open the folder to search in, or select it.",
                "Press ⌘F.",
                "Type part of the name, or a pattern such as `*.pdf`. `*` stands for any text and `?` for one character.",
                "Select a result and click **Show in Folder**.",
            ]),
            .text("Pilot looks through all subfolders by name, not inside the files. It shows up to 2,000 results. It also works on servers, though more slowly."),
            .note("Hidden files are only found if they are shown in the folder you search."),
        ], related: ["select", "hidden-files"]),
        HelpTopic(id: "preview", title: "Quick Look and Inspector", symbol: "eye", keywords: "preview info details permissions size", blocks: [
            .bullets([
                "Space or ⌘Y shows a preview of the selection.",
                "⌥⌘I opens the inspector with preview, size, dates, path, permissions and color.",
                "⌥⌘C copies the full path of the selection.",
            ]),
            .text("Without a selection, the inspector describes the current folder. The size of a folder is calculated with everything in it, which can take a moment."),
        ], related: ["colors"]),
        HelpTopic(id: "delete", title: "Deleting Files and Apps", symbol: "trash", keywords: "trash remove uninstall leftovers library", blocks: [
            .text("⌘⌫ moves the selection to the Trash, from where you can put it back in Finder."),
            .note("Servers have no Trash. Pilot asks first, and then the files are deleted for good."),
            .heading("Removing an app completely"),
            .text("When you trash an app, Pilot looks for files it left in your Library folder and offers to trash them too. Items that carry the app's exact identifier are checked. The others only have a similar name, so look at them before you check them."),
            .text("You can turn this off in Settings ▸ General."),
        ]),
        HelpTopic(id: "archives", title: "Archives", symbol: "archivebox", keywords: "zip tar gz xz 7z rar bz2 compress extract unpack", blocks: [
            .bullets([
                "**Compress**: right-click the selection and choose .zip, .tar.gz or .tar.xz, or use File ▸ Compress.",
                "**Extract**: right-click an archive and choose **Extract Here**. This also works for tar.bz2, 7z and rar.",
            ]),
            .text("The result appears next to the original. This works for files on your Mac, not directly on servers."),
        ]),
    ])

    // MARK: Organizing

    private static let organizing = HelpChapter(title: "Organizing", topics: [
        HelpTopic(id: "sidebar", title: "Sidebar, Favorites and Locations", symbol: "sidebar.left", keywords: "cloud icloud onedrive google drive dropbox disk order recent add remove", blocks: [
            .heading("Favorites"),
            .bullets([
                "Drag a folder or file onto **Favorites** to add it. Nothing is copied or moved.",
                "⌃⌘T adds the selected folder, or the current one if nothing is selected.",
                "Drag favorites to reorder them; right-click one to remove it.",
                "A favorite file opens in its usual app.",
            ]),
            .heading("Locations"),
            .text("Pilot finds your disks and cloud folders such as iCloud Drive, OneDrive, Google Drive and Dropbox. The **+** next to Locations adds other folders."),
            .text("Removing a location only takes it out of the sidebar. The folder and its files are not touched."),
            .heading("Order"),
            .text("**Settings ▸ Sidebar** sets the order of the sections and of the locations, and which locations are shown."),
        ], related: ["settings", "colors"]),
        HelpTopic(id: "sorting", title: "Sorting", symbol: "arrow.up.arrow.down", keywords: "order date added modified created kind size type levels priority default folders on top", blocks: [
            .text("Every folder remembers its own order, even after you rename or move it. The path bar shows it, for example “Date Added ↓, Name ↑”: colored if it belongs to this folder, gray if it is the default."),
            .steps([
                "Click the order in the path bar, or the Sort button in the toolbar.",
                "Add levels and drag them into the order you want. The first counts most; the next ones decide between equal items.",
                "Choose the direction of each level.",
            ]),
            .text("Clicking a column header puts that column first."),
            .bullets([
                "**Make Default** uses this order for all folders without their own.",
                "**Use Default** makes this folder follow the default again.",
                "**Folders always on top** applies to all folders.",
            ]),
            .note("In column view, sorting applies to the column you last clicked in, not to the folder selected in it."),
            .heading("Folder sizes"),
            .text("Turn on View ▸ Calculate Folder Sizes to see and sort by the size of folders."),
        ], related: ["views", "hidden-files"]),
        HelpTopic(id: "hidden-files", title: "Hidden Files", symbol: "eye.slash", keywords: "invisible dotfiles show hide", blocks: [
            .text("⇧⌘. or the eye in the toolbar shows or hides hidden files in the current folder. Pilot remembers this for each folder."),
            .bullets([
                "Right-click a folder and choose **Show Hidden Files Inside** to change it without opening the folder.",
                "**View ▸ Use Default for Hidden Files** makes the folder follow the general setting again.",
                "Settings ▸ General decides what all other folders do.",
            ]),
        ], related: ["sorting", "settings"]),
        HelpTopic(id: "colors", title: "Color Labels", symbol: "tag", keywords: "tags label custom picker palette red orange yellow green blue purple gray", blocks: [
            .text("Color files and folders with a right-click ▸ **Color**, in the inspector, or with ⌃1 to ⌃7. ⌃0 removes the color, and so does choosing the same color again."),
            .text("These are Finder's own tags, so both apps show the same. Tags you named yourself are kept."),
            .heading("Your own colors"),
            .steps([
                "Choose **Other Color…** in the Color menu, or click **+** beside the colors in the inspector.",
                "Pick a color and click **Use This Color**.",
            ]),
            .text("The color is added to the menus and the inspector, after the seven standard ones. To take it off the list, right-click it in the inspector or use Settings ▸ General. Files that have it keep it."),
            .note("Finder only knows seven colors. It shows the closest one, with a tag named after your color, such as #1F8A70."),
            .heading("How colors are shown"),
            .text("Settings ▸ General sets whether the whole row, only the name or nothing is colored, and whether folder icons are colored too. The sidebar follows the same settings."),
            .bullets([
                "Files on servers can't be colored.",
                "If ⌃1 and so on switch desktops on your Mac, use the menu instead.",
                "Colors changed in Finder appear when you switch back to Pilot.",
            ]),
        ], related: ["sidebar", "settings"]),
    ])

    // MARK: Servers

    private static let servers = HelpChapter(title: "Servers", topics: [
        HelpTopic(id: "sftp", title: "Connecting to a Server", symbol: "server.rack", keywords: "sftp ssh key password keychain passphrase port host login remote fingerprint", blocks: [
            .steps([
                "Press ⌘K, or click **Connect…** under Servers in the sidebar.",
                "Enter the server and, if needed, user and port. The menu next to the server field lists the ones from your ssh configuration, if it has any.",
                "Enter a password, or leave it empty if you use a key. Pilot finds your usual keys by itself; **Choose…** picks a specific one.",
                "Click **Connect**. With **Save to sidebar** on, the server stays in the sidebar.",
            ]),
            .text("The first time, Pilot shows the server's fingerprint. Compare it with the one from your administrator before you click **Trust and Connect**."),
            .heading("Good to know"),
            .bullets([
                "Pilot uses the ssh that comes with macOS, so aliases and jump hosts from `~/.ssh/config` work.",
                "Passwords are only saved if you ask for it, and then in your keychain.",
                "A green dot marks connected servers. Right-click a server to disconnect, edit or remove it.",
                "Only SFTP is supported, not FTP or WebDAV.",
            ]),
        ], related: ["remote-files", "trouble"]),
        HelpTopic(id: "remote-files", title: "Working with Files on a Server", symbol: "arrow.up.arrow.down.circle", keywords: "remote edit upload download save", blocks: [
            .text("Browse, copy, move and rename as you do on your Mac. Copying between two servers works as well."),
            .heading("Editing"),
            .steps([
                "Double-click a file. Pilot downloads it and opens it in its usual app.",
                "Edit and save. Every save uploads the file again.",
            ]),
            .text("If someone else changed the file on the server in the meantime, Pilot asks before it replaces their version."),
            .note("Keep Pilot open while you edit. After you quit it, saving no longer uploads."),
            .heading("What works differently"),
            .bullets([
                "Deleting and replacing on a server is final.",
                "Color labels, the Drop Stack, archives and batch rename only work for files on your Mac.",
                "Changes made by others appear after you refresh with ⌥⌘R.",
            ]),
        ], related: ["sftp", "sync"]),
        HelpTopic(id: "sync", title: "Comparing and Syncing Folders", symbol: "arrow.triangle.2.circlepath", keywords: "mirror backup difference compare filemerge", blocks: [
            .steps([
                "Press ⌘U and open the two folders side by side. One or both can be on a server.",
                "Press ⌃⌘S.",
                "Choose the direction: left to right, right to left, or both ways.",
                "Check the list of changes and uncheck what you don't want.",
                "Click **Sync**.",
            ]),
            .bullets([
                "Nothing changes before you click Sync.",
                "Changes that would replace a newer file are red and unchecked at first.",
                "**Delete what's missing on the other side** makes the receiving folder an exact copy. It is off at first and only available in one direction.",
                "**Ignore dates** compares by size only, for servers that don't keep dates.",
            ]),
            .note("On a server, files that sync deletes or replaces are gone for good. On your Mac they go to the Trash."),
            .heading("Just compare"),
            .bullets([
                "⌃⌘K selects the differences between the two panes, without looking into subfolders.",
                "To see the differences between two files, select both, right-click and choose **Compare Files**. This needs FileMerge, which comes with Xcode.",
            ]),
        ], related: ["tabs", "remote-files"]),
    ])

    // MARK: Tools

    private static let tools = HelpChapter(title: "Tools and Settings", topics: [
        HelpTopic(id: "terminal", title: "Terminal", symbol: "terminal", keywords: "shell command iterm run", blocks: [
            .bullets([
                "⇧⌘T opens the selected or current folder in your terminal app.",
                "⌃⌘R runs a single command there and shows its output.",
            ]),
            .text("Choose the terminal app in Settings ▸ General. For a folder on a server, both commands start an ssh session instead, which opens in your login folder on that server."),
            .note("Commands run right away and with your permissions. Pilot doesn't check what they do."),
        ]),
        HelpTopic(id: "settings", title: "Settings", symbol: "gearshape", keywords: "preferences options configure translucent opaque see-through", blocks: [
            .text("Open them with ⌘,"),
            .heading("General"),
            .bullets([
                "**Terminal app** and the view for new panes.",
                "**Hidden files** for folders without their own setting.",
                "**Keep folders on top** and **Calculate folder sizes**.",
                "Where **colors** are shown, and whether folder icons are colored.",
                "Whether to look for **leftover files** when you delete an app.",
            ]),
            .heading("Sidebar"),
            .bullets([
                "**Transparency** of the sidebar, from 0 % (solid) to 100 % (the full macOS effect).",
                "The order of the sections, and which locations are shown in which order.",
            ]),
            .note("If Reduce transparency is on in the macOS accessibility settings, the sidebar is always solid."),
        ], related: ["sidebar", "sorting", "hidden-files"]),
        HelpTopic(id: "trouble", title: "If Something Doesn't Work", symbol: "wrench.and.screwdriver", keywords: "problem error permission access denied troubleshooting fix connection failed", blocks: [
            .heading("A folder can't be opened"),
            .text("macOS may be blocking access. Open System Settings ▸ Privacy & Security ▸ Files and Folders and allow Pilot, or add it under Full Disk Access."),
            .heading("macOS asks for permission again"),
            .text("This can happen after installing a new version, also for passwords saved in the keychain."),
            .heading("The connection to a server fails"),
            .bullets([
                "Check server, user and port. Right-click the server and choose **Edit…**.",
                "For a wrong saved password, choose **Forget Password** and connect again.",
                "If `ssh` in Terminal can't connect either, the problem is not in Pilot.",
            ]),
            .note("If you're told that the server's key has changed, don't connect before your administrator confirms it."),
            .heading("The list looks outdated"),
            .text("Press ⌥⌘R to read the folder again."),
            .heading("A shortcut does nothing"),
            .text("Another app or macOS may use it. Look in System Settings ▸ Keyboard ▸ Keyboard Shortcuts, or use the menu."),
        ], related: ["sftp"]),
    ])

    // MARK: Reference

    private static let reference = HelpChapter(title: "Reference", topics: [
        HelpTopic(id: "shortcuts", title: "Keyboard Shortcuts", symbol: "keyboard", keywords: "keys hotkeys", blocks: [
            .heading("Moving around"),
            .keys([
                ("Quick Open", "⌘P"), ("Go to folder", "⇧⌘G"), ("Open", "⌘↓"), ("Enclosing folder", "⌘↑"),
                ("Back / forward", "⌘[ / ⌘]"), ("Column view: into / out of a folder", "→ / ←"),
                ("Applications / Desktop / Documents", "⇧⌘A / ⇧⌘D / ⇧⌘O"), ("Home / Downloads", "⇧⌘H / ⌥⌘L"), ("Refresh", "⌥⌘R"),
            ]),
            .heading("Windows, tabs and panes"),
            .keys([
                ("New window / tab", "⌘N / ⌘T"), ("Close tab / window", "⌘W / ⇧⌘W"),
                ("Previous / next tab", "⇧⌘[ / ⇧⌘]"), ("Next / previous tab", "⌃⇥ / ⌃⇧⇥"), ("Tab 1 to 8 / last tab", "⌘1 to ⌘8 / ⌘9"),
                ("Dual pane", "⌘U"), ("Switch pane", "⇥ or ⌥⌘U"), ("Copy / move to other pane", "F5 / F6"),
                ("Compare panes", "⌃⌘K"), ("Sync panes", "⌃⌘S"),
            ]),
            .heading("Files"),
            .keys([
                ("New folder", "⇧⌘N"), ("Rename", "Return"), ("Duplicate", "⌘D"), ("Move to Trash", "⌘⌫"),
                ("Cut / copy / paste", "⌘X / ⌘C / ⌘V"), ("Paste and move", "⌥⌘V"), ("Copy path", "⌥⌘C"),
                ("Quick Look", "Space or ⌘Y"), ("Color / no color", "⌃1 to ⌃7 / ⌃0"),
                ("Add to Drop Stack / sidebar", "⌃⌘D / ⌃⌘T"), ("Show in Finder", "⌘R"),
            ]),
            .heading("Finding and selecting"),
            .keys([("Find in subfolders", "⌘F"), ("Select all", "⌘A"), ("Select matching", "⌃⌘A")]),
            .heading("View and tools"),
            .keys([
                ("As list / columns", "⌥⌘1 / ⌥⌘2"), ("Hidden files in this folder", "⇧⌘."), ("Inspector", "⌥⌘I"),
                ("Connect to server", "⌘K"), ("Open in Terminal", "⇧⌘T"), ("Run a command", "⌃⌘R"),
                ("Settings", "⌘,"), ("This help", "⌘?"),
            ]),
        ]),
    ])
}
