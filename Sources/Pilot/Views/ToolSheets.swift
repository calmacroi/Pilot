import SwiftUI

private struct RenameRow: Identifiable {
    let id: Int
    let original: String
    let newName: String
    let problem: String?
}

struct BatchRenameSheet: View {
    let urls: [URL]
    let pane: PaneModel
    let browser: BrowserModel
    @State private var options = BatchRenameOptions()
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let newNames = BatchRenamer.newNames(for: urls, options: options)
        let problems = BatchRenamer.problems(for: urls, newNames: newNames)
        let changed = zip(urls, newNames).filter { $0.lastPathComponent != $1 }.count
        let hasProblems = problems.contains { $0 != nil }

        VStack(alignment: .leading, spacing: 14) {
            Text("Rename \(urls.count) Items").font(.headline)

            Picker("", selection: $options.mode) {
                ForEach(BatchRenameOptions.Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Form { modeOptions }
                .formStyle(.columns)
                .frame(minHeight: 70, alignment: .top)

            Table(urls.indices.map { RenameRow(id: $0, original: urls[$0].lastPathComponent, newName: newNames[$0], problem: problems[$0]) }) {
                TableColumn("Original") { Text($0.original).lineLimit(1) }
                TableColumn("New Name") { row in
                    HStack {
                        Text(row.newName)
                            .lineLimit(1)
                            .foregroundStyle(row.problem != nil ? .red : row.newName == row.original ? .secondary : .primary)
                        if let problem = row.problem {
                            Text(problem).font(.caption).foregroundStyle(.red)
                        }
                    }
                }
            }
            .frame(minHeight: 220)

            if let error { Text(error).foregroundStyle(.red).font(.callout) }

            HStack {
                Text("\(changed) of \(urls.count) will change").foregroundStyle(.secondary).font(.callout)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Rename") {
                    do {
                        try BatchRenamer.apply(urls, newNames: newNames)
                        pane.reload()
                        pane.selection = Set(zip(urls, newNames).map {
                            $0.deletingLastPathComponent().appendingPathComponent($1).normalizedFileURL
                        })
                        dismiss()
                    } catch {
                        self.error = error.localizedDescription
                        pane.reload()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(hasProblems || changed == 0)
            }
        }
        .padding(20)
        .frame(width: 620)
    }

    @ViewBuilder
    private var modeOptions: some View {
        switch options.mode {
        case .replace:
            TextField("Find:", text: $options.find)
            TextField("Replace with:", text: $options.replacement)
            HStack {
                Toggle("Regular expression", isOn: $options.useRegex)
                Toggle("Ignore case", isOn: $options.ignoreCase)
                Toggle("Include extension", isOn: $options.includeExtension)
            }
        case .add:
            TextField("Text:", text: $options.addedText)
            Picker("Position:", selection: $options.addAtEnd) {
                Text("Before name").tag(false)
                Text("After name").tag(true)
            }
            .pickerStyle(.radioGroup)
            .horizontalRadioGroupLayout()
        case .number:
            TextField("Name:", text: $options.baseName)
            Stepper("Start at: \(options.startNumber)", value: $options.startNumber, in: 0...99_999)
            Stepper("Digits: \(options.digits)", value: $options.digits, in: 1...8)
        case .changeCase:
            Picker("Case:", selection: $options.caseStyle) {
                ForEach(BatchRenameOptions.CaseStyle.allCases) { Text($0.rawValue).tag($0) }
            }
            Toggle("Include extension", isOn: $options.includeExtension)
        }
    }
}

struct SelectMatchingSheet: View {
    let pane: PaneModel
    @State private var pattern = ""
    @State private var mode = MatchMode.wildcard
    @State private var addToSelection = false
    @Environment(\.dismiss) private var dismiss

    enum MatchMode: String, CaseIterable, Identifiable {
        case wildcard = "Wildcard (*.jpg)"
        case contains = "Contains"
        case regex = "Regular Expression"
        var id: String { rawValue }
    }

    var body: some View {
        let matches = matchingItems
        VStack(alignment: .leading, spacing: 12) {
            Text("Select Items Matching").font(.headline)
            TextField("Pattern", text: $pattern)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                .onSubmit(select)
            Picker("Match:", selection: $mode) {
                ForEach(MatchMode.allCases) { Text($0.rawValue).tag($0) }
            }
            Toggle("Add to current selection", isOn: $addToSelection)
            HStack {
                Text("\(matches.count) matching").foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Select", action: select)
                    .keyboardShortcut(.defaultAction)
                    .disabled(matches.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private var matchingItems: [FileItem] {
        guard !pattern.isEmpty else { return [] }
        switch mode {
        case .wildcard:
            let predicate = NSPredicate(format: "SELF LIKE[c] %@", pattern)
            return pane.items.filter { predicate.evaluate(with: $0.url.lastPathComponent) }
        case .contains:
            return pane.items.filter { $0.url.lastPathComponent.localizedCaseInsensitiveContains(pattern) }
        case .regex:
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
            return pane.items.filter {
                let name = $0.url.lastPathComponent
                return regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
            }
        }
    }

    private func select() {
        let ids = Set(matchingItems.map(\.id))
        guard !ids.isEmpty else { return }
        pane.selection = addToSelection ? pane.selection.union(ids) : ids
        dismiss()
    }
}

/// Runs a shell command in a folder and shows its output.
struct RunCommandSheet: View {
    let folder: URL
    let browser: BrowserModel
    @State private var command = ""
    @State private var output = ""
    @State private var process: Process?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "terminal")
                Text(folder.path)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            HStack {
                Text("$").font(.system(.body, design: .monospaced))
                TextField("Command, e.g. ls -la", text: $command)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .onSubmit(run)
                    .disabled(process != nil)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    Text(output.isEmpty ? " " : output)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                    Color.clear.frame(height: 1).id("end")
                }
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .onChange(of: output) { proxy.scrollTo("end", anchor: .bottom) }
            }
            .frame(minHeight: 260)
            HStack {
                Button("Open in Terminal") { browser.openInTerminal(folder) }
                Spacer()
                if process != nil {
                    ProgressView().controlSize(.small)
                    Button("Stop") { process?.terminate() }
                }
                Button("Close") {
                    process?.terminate()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("Run", action: run)
                    .keyboardShortcut(.defaultAction)
                    .disabled(command.trimmingCharacters(in: .whitespaces).isEmpty || process != nil)
            }
        }
        .padding(16)
        .frame(width: 640)
    }

    private func run() {
        let command = command.trimmingCharacters(in: .whitespaces)
        guard !command.isEmpty, process == nil else { return }
        output += "$ \(command)\n"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
        process.arguments = ["-lc", command]
        process.currentDirectoryURL = folder
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let text = String(decoding: handle.availableData, as: UTF8.self)
            guard !text.isEmpty else { return }
            DispatchQueue.main.async { output += text }
        }
        process.terminationHandler = { finished in
            DispatchQueue.main.async {
                pipe.fileHandleForReading.readabilityHandler = nil
                if finished.terminationStatus != 0 {
                    output += "[exit \(finished.terminationStatus)]\n"
                }
                self.process = nil
            }
        }
        do {
            try process.run()
            self.process = process
        } catch {
            output += "\(error.localizedDescription)\n"
        }
    }
}

enum SettingsTab: String {
    case general, sidebar

    /// Preferences key of the tab shown last.
    static let key = "settingsTab"
}

struct SettingsView: View {
    @AppStorage(SettingsTab.key) private var tab = SettingsTab.general

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            SidebarSettings()
                .tabItem { Label("Sidebar", systemImage: "sidebar.left") }
                .tag(SettingsTab.sidebar)
        }
    }
}

/// Arranges the sidebar's sections and chooses what it shows under Locations.
struct SidebarSettings: View {
    @Environment(AppSettings.self) private var settings
    private let store = LocationStore.shared

    var body: some View {
        @Bindable var settings = settings
        VStack(alignment: .leading, spacing: 8) {
            Text("Transparency").font(.headline)
            HStack {
                Slider(
                    value: Binding(get: { Double(settings.sidebarTransparency) }, set: { settings.sidebarTransparency = Int($0.rounded()) }),
                    in: 0...100
                ) {
                    Text("Transparency")
                } minimumValueLabel: {
                    Text("Solid").foregroundStyle(.secondary)
                } maximumValueLabel: {
                    Text("Transparent").foregroundStyle(.secondary)
                }
                .labelsHidden()
                Text("\(settings.sidebarTransparency) %").monospacedDigit().frame(width: 48, alignment: .trailing)
            }

            Text("Order of Sections").font(.headline).padding(.top, 8)
            List {
                ForEach(settings.sidebarOrder) { section in
                    row(at: settings.sidebarOrder.firstIndex(of: section) ?? 0, of: settings.sidebarOrder.count, title: section.title) {
                        settings.sidebarOrder.move(fromOffsets: $0, toOffset: $1)
                    } content: {
                        Label(section.title, systemImage: section.symbol)
                    }
                }
                .onMove { settings.sidebarOrder.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.bordered)
            .frame(height: 122)

            Text("Locations").font(.headline).padding(.top, 8)
            List {
                let locations = store.all
                ForEach(Array(locations.enumerated()), id: \.element.id) { index, location in
                    row(at: index, of: locations.count, title: location.title, onMove: store.move) {
                        Toggle(isOn: Binding(get: { store.isVisible(location) }, set: { store.setVisible($0, for: location) })) {
                            Label(location.title, systemImage: location.symbol).lineLimit(1).truncationMode(.middle)
                        }
                        .help(location.url.path)
                        Spacer(minLength: 0)
                        if location.kind == .folder {
                            Button { store.remove(location) } label: { Image(systemName: "minus.circle.fill") }
                                .help("Remove from this list; the folder itself is kept")
                                .accessibilityLabel("Remove \(location.title)")
                        }
                    }
                }
                .onMove { store.move(from: $0, to: $1) }
            }
            .listStyle(.bordered)
            .frame(height: 230)
            HStack {
                Button("Add Folder…") { store.addFromPanel() }
                Spacer()
                Text("Only checked locations are shown. Drag to reorder.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(width: 520)
        .fixedSize()
        .onAppear { store.refresh() }
    }

    /// List row with arrows as an alternative to dragging.
    private func row(at index: Int, of count: Int, title: String, onMove: @escaping (IndexSet, Int) -> Void,
                     @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
            content()
            Spacer(minLength: 0)
            Button { onMove([index], index - 1) } label: { Image(systemName: "chevron.up") }
                .disabled(index == 0)
                .accessibilityLabel("Move \(title) up")
            Button { onMove([index], index + 2) } label: { Image(systemName: "chevron.down") }
                .disabled(index == count - 1)
                .accessibilityLabel("Move \(title) down")
        }
        .buttonStyle(.borderless)
    }
}

/// The colors the user added, each with a button that takes it off the list.
private struct CustomColorList: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 40, maximum: 40), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(settings.customLabels) { label in
                HStack(spacing: 3) {
                    Circle().fill(Color(nsColor: label.color)).frame(width: 16, height: 16)
                        .overlay { Circle().strokeBorder(.primary.opacity(0.2)) }
                    Button { settings.customLabels.removeAll { $0 == label } } label: { Image(systemName: "minus.circle.fill") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(label.title)")
                }
                .help("\(label.title). Removing it here doesn't change files that have it.")
            }
        }
        .frame(width: 270)
    }
}

struct GeneralSettings: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            Picker("Terminal app:", selection: $settings.terminalBundleID) {
                ForEach(TerminalLauncher.installedApps) { Text($0.name).tag($0.bundleID) }
            }
            Picker("New panes open as:", selection: $settings.defaultViewMode) {
                Text("List").tag(ViewMode.list)
                Text("Columns").tag(ViewMode.columns)
            }
            Toggle("Show hidden files in folders without their own setting", isOn: $settings.showHidden)
            Toggle("Keep folders on top", isOn: $settings.foldersOnTop)
            Toggle("Calculate folder sizes", isOn: $settings.calculateFolderSizes)
            Picker("Show colors on:", selection: $settings.labelStyle) {
                ForEach(LabelStyle.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Color the icons of labeled folders", isOn: $settings.tintsFolderIcons)
            if !settings.customLabels.isEmpty {
                LabeledContent("Your colors:") { CustomColorList() }
            }
            Toggle("Find leftover files when deleting an app", isOn: $settings.findsAppLeftovers)
        }
        .padding(20)
        .frame(minWidth: 460)
        // Keeps the window from cutting off labels wider than it.
        .fixedSize()
    }
}
