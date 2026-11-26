import AppKit

final class SectionJoinSheet: NSObject {
    let alert = NSAlert()
    let song = NSPopUpButton()
    let first = NSPopUpButton()
    let last = NSPopUpButton()
    let summary = NSTextField(wrappingLabelWithString: "")
    let library: [Clip]
    var sections: [Clip] = []
    var plan: SectionJoinPlan?

    init(clips: [Clip], preferredSong: String?, selectedPath: String?) {
        library = clips
        super.init()
        alert.messageText = "Join sections"
        alert.informativeText = "Create one longer clip to play or repeat as a whole passage. Uses the full sections in library order. Originals and their settings stay unchanged."
        alert.addButton(withTitle: "Create clip"); alert.addButton(withTitle: "Cancel")
        let songs = Set(clips.filter { $0.joinedFrom == nil }.map(\.song)).sorted().filter { SectionJoinPlan.sections(in: clips, song: $0).count > 1 }
        song.addItems(withTitles: songs)
        if let preferredSong, songs.contains(preferredSong) { song.selectItem(withTitle: preferredSong) }
        for (control, name) in [(song, "Song to join"), (first, "First section"), (last, "Last section")] {
            control.setAccessibilityLabel(name); control.target = self
            control.action = control === song ? #selector(songChanged) : #selector(rangeChanged)
        }
        let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 8
        for (name, control) in [("Song", song), ("From", first), ("Through", last)] {
            let label = NSTextField(labelWithString: name); label.font = .systemFont(ofSize: 12); label.textColor = .secondaryLabelColor
            stack.addArrangedSubview(label); stack.addArrangedSubview(control)
            control.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        summary.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        summary.maximumNumberOfLines = 3; stack.addArrangedSubview(summary)
        summary.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        stack.frame = NSRect(x: 0, y: 0, width: 460, height: 225)
        stack.widthAnchor.constraint(equalToConstant: 460).isActive = true
        alert.accessoryView = stack
        songChanged()
        if let selectedPath, let index = sections.firstIndex(where: { $0.path == selectedPath }), index < sections.count - 1 {
            first.selectItem(at: index); last.selectItem(at: index + 1); rangeChanged()
        }
    }
    @objc func songChanged() {
        sections = SectionJoinPlan.sections(in: library, song: song.titleOfSelectedItem ?? "")
        first.removeAllItems(); last.removeAllItems()
        for clip in sections {
            let title = "\(clip.title) — \(stamp(clip.duration))"
            for control in [first, last] {
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: ""); item.toolTip = title
                control.menu?.addItem(item)
            }
        }
        first.selectItem(at: 0)
        last.selectItem(at: min(1, sections.count - 1)); rangeChanged()
    }
    @objc func rangeChanged() {
        do {
            let selection = try SectionJoinPlan(sections: sections, first: first.indexOfSelectedItem, last: last.indexOfSelectedItem)
            if let missing = selection.clips.first(where: { !FileManager.default.fileExists(atPath: $0.path) }) {
                throw SectionJoinError(message: "“\(missing.title)” is missing. Restore the file or choose another range.")
            }
            plan = selection
            summary.stringValue = "\(selection.clips.count) sections · about \(stamp(selection.duration))\nSaves to Movies/GLoop/Joined Sections."
            alert.buttons[0].isEnabled = true
        } catch {
            plan = nil; summary.stringValue = error.localizedDescription; alert.buttons[0].isEnabled = false
        }
    }
}

extension PlayerApp {
    @objc func joinSections() {
        guard window.attachedSheet == nil, joinExporter == nil else { return }
        guard Dictionary(grouping: clips.filter { $0.joinedFrom == nil }, by: \.song).values.contains(where: { $0.count > 1 }) else {
            let alert = NSAlert(); alert.messageText = "Add sections to join"
            alert.informativeText = "Your library needs at least two sections of the same song. Open the section videos, then choose Join sections again."
            alert.beginSheetModal(for: window); return
        }
        let preferred = song.titleOfSelectedItem == "All songs" ? selected?.song : song.titleOfSelectedItem
        let picker = SectionJoinSheet(clips: clips, preferredSong: preferred, selectedPath: selected?.path)
        picker.alert.beginSheetModal(for: window) { [weak self, picker] response in
            guard response == .alertFirstButtonReturn, let plan = picker.plan, let self else { return }
            self.createJoinedClip(plan)
        }
    }
    func createJoinedClip(_ plan: SectionJoinPlan) {
        let directory = support == FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/GLoop", isDirectory: true)
            ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/GLoop/Joined Sections", isDirectory: true)
            : support.appendingPathComponent("Joined Sections", isDirectory: true)
        do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        catch { showImportError(error, title: "Could not create joined clip"); return }
        let name = String((plan.clips[0].song + " - " + plan.title).map { "/:\n\r".contains($0) ? "-" : $0 }.prefix(160))
        let destination = directory.appendingPathComponent("\(name) - \(UUID().uuidString.prefix(8)).mp4")
        let exporter = SectionJoinExporter(); joinExporter = exporter
        let progress = NSAlert(); progress.messageText = "Joining \(plan.clips.count) sections"
        progress.informativeText = "Creating one continuous practice clip…"; progress.addButton(withTitle: "Cancel")
        let spinner = NSProgressIndicator(frame: NSRect(x: 0, y: 0, width: 300, height: 16)); spinner.style = .bar; spinner.isIndeterminate = true; spinner.startAnimation(nil); progress.accessoryView = spinner
        progress.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { exporter.cancel() }
        }
        exporter.export(plan, to: destination) { [weak self] result in
            guard let self else { return }
            self.window.endSheet(progress.window, returnCode: .OK); self.joinExporter = nil
            switch result {
            case .success(let duration):
                self.save()
                let clip = Clip(title: plan.title, song: plan.clips[0].song, path: destination.path, duration: duration, joinedFrom: plan.clips.map(\.path))
                // New clip owns its settings. Existing A/B ranges and history are untouched.
                var settings = self.saved.settings[plan.clips[0].path] ?? ClipSettings()
                settings.a = 0; settings.b = nil; settings.beatAnchor = nil; settings.metronomeEnabled = false
                self.saved.settings[clip.path] = settings
                self.clips.append(clip); self.saved.imports.append(clip)
                self.rebuildSongs(); self.song.selectItem(withTitle: clip.song); self.search.stringValue = ""; self.filter(); self.load(clip)
                self.readyNotice = "Joined \(plan.clips.count) sections. Repeat and auto speed apply to the whole passage."
            case .failure(let error):
                if error is CancellationError { self.status.stringValue = "Join cancelled." }
                else { self.showImportError(error, title: "Could not join sections") }
            }
        }
    }
}
