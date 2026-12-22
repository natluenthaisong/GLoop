import AppKit

final class LibraryTable: NSTableView {
    var openSelection: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 { openSelection?() }
        else { super.keyDown(with: event) }
    }
}

final class LibraryBrowserView: StudioSurface, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    unowned let app: PlayerApp
    let search = NSSearchField()
    let scope = NSSegmentedControl(labels: ["All sections","Favorites","Recently opened"],trackingMode: .selectOne,target: nil,action: nil)
    let songs = NSTableView()
    let sections = LibraryTable()
    let summary = NSTextField(labelWithString: "")
    let resultsTitle = NSTextField(labelWithString: "")
    let empty = NSTextField(wrappingLabelWithString: "")
    let selection = NSTextField(wrappingLabelWithString: "")
    let open = NSButton(title: "Open section",target: nil,action: nil)
    var groups: [(name: String,count: Int)] = []
    var totalMatches = 0
    var rows: [Clip] = []
    var selectedSong: String?
    var reloading = false
    var returnToStart = false

    init(app: PlayerApp) {
        self.app = app; super.init(GLoopTheme.canvas)
        search.placeholderString = "Search songs and sections"; search.delegate = self
        search.setAccessibilityLabel("Search entire library")
        scope.selectedSegment = 0; scope.target = self; scope.action = #selector(scopeChanged)
        scope.setAccessibilityLabel("Library collection")
        summary.font = .systemFont(ofSize: 13); summary.textColor = GLoopTheme.muted
        resultsTitle.font = .systemFont(ofSize: 15,weight: .semibold); resultsTitle.textColor = GLoopTheme.text
        empty.font = .systemFont(ofSize: 13); empty.textColor = GLoopTheme.muted
        selection.font = .systemFont(ofSize: 13); selection.textColor = GLoopTheme.muted
        open.bezelStyle = .rounded; open.target = self; open.action = #selector(openSelected)
        let back = app.button("Back",#selector(PlayerApp.backFromLibrary),symbol: "chevron.left")
        let heading = app.row([app.label("Library",24,.semibold),summary,app.flexible(),back])
        let filters = app.row([search,scope],spacing: 16)
        search.setContentHuggingPriority(.init(1),for: .horizontal)
        let body = NSView(), left = app.col([app.label("Songs & lessons",13,.semibold)],spacing: 10), right = app.col([resultsTitle],spacing: 10)
        for view in [left,right] { view.translatesAutoresizingMaskIntoConstraints = false; body.addSubview(view) }
        func scroll(_ table: NSTableView, _ label: String) -> NSScrollView {
            table.headerView = nil; table.style = .plain; table.rowHeight = 62; table.intercellSpacing = NSSize(width: 0,height: 2)
            table.backgroundColor = .clear; table.delegate = self; table.dataSource = self; table.setAccessibilityLabel(label)
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name")); column.width = 400; table.addTableColumn(column)
            table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
            let scroll = NSScrollView(); scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.drawsBackground = false
            return scroll
        }
        let songScroll = scroll(songs,"Songs and lesson groups"), sectionScroll = scroll(sections,"Library sections")
        let star = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("favorite")); star.width = 36; star.minWidth = 36; star.maxWidth = 36; sections.addTableColumn(star)
        sections.target = self; sections.doubleAction = #selector(openSelected)
        sections.openSelection = { [weak self] in self?.openSelected() }
        left.addArrangedSubview(songScroll); right.addArrangedSubview(empty); right.addArrangedSubview(sectionScroll)
        for (stack,views) in [(left,[songScroll]),(right,[sectionScroll,empty])] {
            for view in views { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        }
        NSLayoutConstraint.activate([
            left.leadingAnchor.constraint(equalTo: body.leadingAnchor),left.topAnchor.constraint(equalTo: body.topAnchor),left.bottomAnchor.constraint(equalTo: body.bottomAnchor),left.widthAnchor.constraint(equalToConstant: 280),
            right.leadingAnchor.constraint(equalTo: left.trailingAnchor,constant: 28),right.trailingAnchor.constraint(equalTo: body.trailingAnchor),right.topAnchor.constraint(equalTo: body.topAnchor),right.bottomAnchor.constraint(equalTo: body.bottomAnchor),
            resultsTitle.widthAnchor.constraint(equalTo: right.widthAnchor)
        ])
        let footer = app.row([selection,app.flexible(),app.button("Open video…",#selector(PlayerApp.openFile)),open])
        selection.setContentCompressionResistancePriority(.init(500),for: .horizontal)
        let content = app.col([heading,filters,NSBox.separator(),body,NSBox.separator(),footer],spacing: 16)
        content.translatesAutoresizingMaskIntoConstraints = false; addSubview(content)
        for view in content.arrangedSubviews { view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true }
        NSLayoutConstraint.activate([content.leadingAnchor.constraint(equalTo: leadingAnchor,constant: 28),content.trailingAnchor.constraint(equalTo: trailingAnchor,constant: -28),content.topAnchor.constraint(equalTo: topAnchor,constant: 24),content.bottomAnchor.constraint(equalTo: bottomAnchor,constant: -24)])
    }
    required init?(coder: NSCoder) { fatalError() }
    func refreshLibrary() {
        summary.stringValue = "\(app.libraryIndex.songs.count) songs & lessons · \(app.clips.count) sections"
        refresh()
    }
    func refresh() {
        let previous = chosen?.path ?? app.selected?.path ?? app.saved.lastPath
        let matches = app.libraryIndex.results(query: search.stringValue,scope: scope.selectedSegment,favorites: app.libraryFavorites,recent: app.recentLibraryPaths)
        let counts = matches.reduce(into: [String: Int]()) { $0[$1.song, default: 0] += 1 }
        groups = counts.map { ($0.key, $0.value) }.sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
        totalMatches = matches.count
        if let name = selectedSong, counts[name] == nil { selectedSong = nil }
        rows = matches.filter { selectedSong == nil || $0.song == selectedSong }
        reloading = true
        songs.reloadData(); songs.selectRowIndexes(IndexSet(integer: selectedSong.flatMap { name in groups.firstIndex { $0.name == name }.map { $0+1 } } ?? 0),byExtendingSelection: false)
        sections.reloadData()
        if !rows.isEmpty {
            let row = rows.firstIndex { $0.path == previous } ?? 0
            sections.selectRowIndexes(IndexSet(integer: row),byExtendingSelection: false); sections.scrollRowToVisible(row)
        }
        songs.scrollRowToVisible(songs.selectedRow)
        reloading = false
        resultsTitle.stringValue = "\(selectedSong ?? "All songs") · \(rows.count) \(rows.count == 1 ? "section" : "sections")"
        empty.isHidden = !rows.isEmpty
        empty.stringValue = app.clips.isEmpty ? "Open a video to add your first section." : !search.stringValue.isEmpty ? "No matches. Try fewer words, or switch to All sections." : scope.selectedSegment == 1 ? "Star sections to keep them here. Switch to All sections to choose some." : "No recently opened sections yet. Choose a section from All sections."
        updateSelection()
    }
    var chosen: Clip? { rows.indices.contains(sections.selectedRow) ? rows[sections.selectedRow] : nil }
    func updateSelection() {
        guard let clip = chosen else { selection.stringValue = "Choose a song, then a section."; open.title = "Open section"; open.isEnabled = false; return }
        let missing = app.missingPaths.contains(clip.path)
        let settings = app.saved.settings[clip.path] ?? ClipSettings()
        selection.stringValue = missing ? "Video missing. Locate it to keep this section's settings and history." : "\(practiceSpeed(settings.speed)) speed · \(stamp(clip.duration)) · Return opens the section"
        open.title = missing ? "Locate video…" : "Open section"; open.isEnabled = true
    }
    @objc func scopeChanged() { selectedSong = nil; refresh() }
    func controlTextDidChange(_ obj: Notification) { selectedSong = nil; refresh() }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) { openSelected(); return true }
        if selector == #selector(NSResponder.moveDown(_:)) { window?.makeFirstResponder(sections); return true }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            if search.stringValue.isEmpty { app.backFromLibrary() } else { search.stringValue = ""; refresh() }; return true
        }
        return false
    }
    func numberOfRows(in tableView: NSTableView) -> Int { tableView === songs ? groups.count+1 : rows.count }
    private func clipCell(in tableView: NSTableView) -> ClipCellView {
        let identifier = NSUserInterfaceItemIdentifier("clip")
        return tableView.makeView(withIdentifier: identifier,owner: nil) as? ClipCellView ?? {
            let view = ClipCellView(frame: .zero); view.identifier = identifier; return view
        }()
    }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        if tableView === songs {
            let cell = clipCell(in: tableView)
            let group = row == 0 ? ("All songs",totalMatches) : (groups[row-1].name,groups[row-1].count)
            let count = "\(group.1) \(group.1 == 1 ? "section" : "sections")"
            cell.name.stringValue = group.0; cell.name.toolTip = group.0; cell.detail.stringValue = count
            cell.setAccessibilityLabel("\(group.0), \(count)"); return cell
        }
        let clip = rows[row]
        if column?.identifier.rawValue == "favorite" {
            let marked = app.libraryFavorites.contains(clip.path)
            let button = NSButton(image: NSImage(systemSymbolName: marked ? "star.fill" : "star",accessibilityDescription: nil)!,target: self,action: #selector(toggleFavorite(_:)))
            button.isBordered = false; button.tag = row
            let label = "\(marked ? "Remove from" : "Add to") favorites: \(clip.title)"
            button.toolTip = label; button.setAccessibilityLabel(label); return button
        }
        let cell = clipCell(in: tableView); cell.configure(clip,missing: app.missingPaths.contains(clip.path)); return cell
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !reloading else { return }
        if notification.object as? NSTableView === songs {
            let row = songs.selectedRow; selectedSong = row > 0 && row <= groups.count ? groups[row-1].name : nil; refresh()
        } else { updateSelection() }
    }
    @objc func toggleFavorite(_ sender: NSButton) {
        guard rows.indices.contains(sender.tag) else { return }
        let path = rows[sender.tag].path
        if app.libraryFavorites.contains(path) { app.libraryFavorites.remove(path) } else { app.libraryFavorites.insert(path) }
        if !app.isDiagnosticRun { appDefaults.set(app.libraryFavorites.sorted(),forKey: "libraryFavorites") }
        refresh()
    }
    @objc func openSelected() {
        guard let clip = chosen else { return }
        guard app.takesWindow?.hasWork != true else { app.takesWindow?.showWindow(nil); return }
        if app.missingPaths.contains(clip.path) { app.locateVideo(for: clip); return }
        app.leaveLibrary(); app.song.selectItem(withTitle: clip.song); app.search.stringValue = ""; app.filter(); app.load(clip)
        app.window.makeFirstResponder(app.video)
    }
}

extension PlayerApp {
    var isShowingLibrary: Bool { libraryBrowser?.isHidden == false }
    var recentLibraryPaths: [String] {
        var seen = Set<String>()
        return (libraryRecent + stats.data.sessions.sorted { $0.ended > $1.ended }.map { $0.clip.path }).filter { seen.insert($0).inserted }.prefix(50).map { $0 }
    }
    func rememberLibraryClip(_ path: String) {
        guard !isDiagnosticRun else { return }
        libraryRecent.removeAll { $0 == path }; libraryRecent.insert(path,at: 0); libraryRecent = Array(libraryRecent.prefix(50))
        appDefaults.set(libraryRecent,forKey: "libraryRecent")
    }
    @objc func showLibrary() {
        guard takesWindow?.hasWork != true else { takesWindow?.showWindow(nil); return }
        let cameFromStart = isShowingStart
        if libraryBrowser == nil {
            let browser = LibraryBrowserView(app: self); libraryBrowser = browser; browser.isHidden = true; browser.translatesAutoresizingMaskIntoConstraints = false
            browser.selectedSong = startClip?.song
            let root = window.contentView!; root.addSubview(browser)
            NSLayoutConstraint.activate([browser.leadingAnchor.constraint(equalTo: root.leadingAnchor),browser.trailingAnchor.constraint(equalTo: root.trailingAnchor),browser.topAnchor.constraint(equalTo: root.topAnchor),browser.bottomAnchor.constraint(equalTo: root.bottomAnchor)])
        }
        if !isShowingLibrary { libraryBrowser?.returnToStart = cameFromStart }
        playWhenReady = false; pausePracticePlayback(); leaveStart()
        workspaceViews.forEach { $0.isHidden = true }; libraryBrowser?.isHidden = false
        libraryBrowser?.refreshLibrary(); window.makeFirstResponder(libraryBrowser?.search)
        window.defaultButtonCell = libraryBrowser?.open.cell as? NSButtonCell
    }
    func leaveLibrary() {
        libraryBrowser?.isHidden = true; workspaceViews.forEach { $0.isHidden = false }; window.defaultButtonCell = nil
    }
    @objc func backFromLibrary() {
        let home = libraryBrowser?.returnToStart == true
        leaveLibrary(); if home { showStart() } else { browsePlayer() }
    }
}
