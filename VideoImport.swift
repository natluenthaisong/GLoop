import AppKit
import UniformTypeIdentifiers

extension PlayerApp {
    private func chooseFile(_ panel: NSOpenPanel = NSOpenPanel(), type: UTType = .movie,
                            then action: @escaping (PlayerApp, URL) -> Void) {
        panel.allowedContentTypes = [type]
        panel.allowsOtherFileTypes = type == .movie
        panel.canChooseDirectories = false
        panel.beginSheetModal(for: window) { [weak self] answer in
            panel.orderOut(nil)
            guard answer == .OK, let url = panel.url else { return }
            DispatchQueue.main.async { if let self { action(self, url) } }
        }
    }

    @objc func openFile() { chooseFile { $0.importVideo($1) } }
    @objc func openPracticeFile() {
        chooseFile(type: UTType(filenameExtension: "gloop") ?? .json) { $0.importVideo($1) }
    }
    /// A link pasted or typed here is downloaded with the same yt-dlp/FFmpeg pipeline as a practice file.
    @objc func openYouTubeLink() { presentLinkDialog(prefill: NSPasteboard.general.string(forType: .string)) }
    func presentLinkDialog(prefill: String?) {
        guard downloadJob == nil, window.attachedSheet == nil else { status.stringValue = "Finish the current import first."; return }
        let alert = NSAlert(); alert.messageText = "Open a YouTube video"
        alert.informativeText = "GLoop downloads the full video to Movies/GLoop with yt-dlp and FFmpeg, adds it to the library and opens it ready to loop. A link with a time (t=) starts the loop there. Nothing is uploaded."
        let field = NSTextField(frame: NSRect(x: 0,y: 0,width: 440,height: 24)); field.placeholderString = "https://www.youtube.com/watch?v=…"
        field.setAccessibilityLabel("YouTube link"); field.cell?.usesSingleLineMode = true; field.cell?.wraps = false
        if let prefill, (try? PracticeHandoff.fromLink(prefill)) != nil { field.stringValue = prefill.trimmingCharacters(in: .whitespacesAndNewlines) }
        alert.accessoryView = field; alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Download"); alert.addButton(withTitle: "Cancel")
        if VideoDownload.executable("yt-dlp") == nil || VideoDownload.executable("ffmpeg") == nil {
            alert.informativeText += "\n\nyt-dlp or FFmpeg was not found in /opt/homebrew/bin or /usr/local/bin. Install them with: brew install yt-dlp ffmpeg"
        }
        alert.beginSheetModal(for: window) { [weak self] answer in
            guard answer == .alertFirstButtonReturn, let self else { return }
            let text = field.stringValue
            DispatchQueue.main.async { self.openLink(text) }
        }
    }
    func openLink(_ text: String) {
        guard downloadJob == nil else { status.stringValue = "Finish the current import first."; return }
        do {
            let request = try PracticeHandoff.fromLink(text)
            // The same video already in the library opens directly instead of downloading again.
            if let existing = clips.first(where: { $0.path.contains("[\(request.videoID)]") && FileManager.default.fileExists(atPath: $0.path) }) {
                song.selectItem(withTitle: "All songs"); search.stringValue = ""; filter(); load(existing)
                readyNotice = "Already in the library. Drag across the waveform to select a loop."; return
            }
            let root = VideoDownload.mediaRoot
            if let media = VideoDownload.existingDownload(videoID: request.videoID, root: root) {
                importPracticeVideo(media, request: request, notice: "Using the copy already in Movies/GLoop. Drag across the waveform to select a loop."); return
            }
            downloadVideo(request)
        } catch { showImportError(error, title: "Could not open link") }
    }
    /// ⌘V with the player focused: a YouTube link on the clipboard opens the download dialog.
    @objc func paste(_ sender: Any?) {
        guard let text = NSPasteboard.general.string(forType: .string), (try? PracticeHandoff.fromLink(text)) != nil else {
            status.stringValue = "Paste a YouTube video link to download it, or use File → Open YouTube Link…"; NSSound.beep(); return
        }
        presentLinkDialog(prefill: text)
    }
    @objc func convertFile() { chooseFile { $0.offerConversion($1) } }
    func offerConversion(_ url: URL, handoff: PracticeHandoff? = nil) {
        guard downloadJob == nil else { status.stringValue = "Finish the current import first."; return }
        let alert = NSAlert(); alert.messageText = "Convert to MP4?"
        alert.informativeText = "Create an H.264/AAC copy of \(url.lastPathComponent) in Movies/GLoop. The original file stays unchanged. This optional conversion needs FFmpeg."
        alert.addButton(withTitle: "Convert"); alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] answer in
            guard answer == .alertFirstButtonReturn, let self else { return }
            self.runMediaJob(title: "Converting video", message: "Creating an MP4 copy…",
                             cancelled: "Conversion cancelled.") { job, _ in
                try job.convert(url, root: VideoDownload.mediaRoot)
            } completion: { app, output in
                if let handoff { app.importPracticeVideo(output, request: handoff) }
                else {
                    app.saved.settings[output.path] = app.saved.settings[url.path]
                    app.importVideo(output)
                }
            }
        }
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        if window == nil { pendingFile = url } else { importVideo(url) }
    }
    func showImportError(_ error: Error, title: String = "Could not import file") {
        let alert = NSAlert(); alert.messageText = title; alert.informativeText = error.localizedDescription
        alert.beginSheetModal(for: window)
    }
    func openHandoff(_ url: URL) {
        guard downloadJob == nil, window.attachedSheet == nil else { status.stringValue = "Finish the current import first."; return }
        do {
            let request = try PracticeHandoff.read(url)
            let alert = NSAlert(); alert.messageText = request.title.isEmpty ? "Import YouTube practice" : request.title
            let range = request.b.map { "\(stamp(request.a, precise: true)) – \(stamp($0, precise: true))" } ?? "From \(stamp(request.a, precise: true))"
            alert.informativeText = "\(request.canonicalURL)\n\n\(range) · \(Int(request.speed))% speed\n\nDownload the full video to Movies/GLoop, or choose the original video if you already have it."
            alert.addButton(withTitle: "Download"); alert.addButton(withTitle: "Choose video…"); alert.addButton(withTitle: "Cancel")
            alert.beginSheetModal(for: window) { [weak self] answer in
                guard let self else { return }
                if answer == .alertFirstButtonReturn { self.downloadVideo(request) }
                else if answer == .alertSecondButtonReturn {
                    let panel = NSOpenPanel()
                    panel.directoryURL = url.deletingLastPathComponent()
                    self.chooseFile(panel) { $0.importPracticeVideo($1, request: request) }
                }
            }
        } catch { showImportError(error) }
    }
    func downloadVideo(_ request: PracticeHandoff) {
        runMediaJob(title: "Downloading video", message: "Starting…", cancelled: "Download cancelled.") { job, progress in
            try job.run(request, root: VideoDownload.mediaRoot, progress: progress)
        } completion: { app, media in
            app.importPracticeVideo(media, request: request)
        }
    }

    /// Both conversion and download own one sheet. Ignore progress and completion
    /// from a cancelled job, even if a replacement is already running.
    private func runMediaJob(title: String, message: String, cancelled: String,
                             work: @escaping (VideoDownload, @escaping (String) -> Void) throws -> URL,
                             completion: @escaping (PlayerApp, URL) -> Void) {
        guard downloadJob == nil else { return }
        importRequest = UUID()
        let job = VideoDownload()
        downloadJob = job
        let sheet = NSAlert()
        sheet.messageText = title
        sheet.informativeText = message
        sheet.addButton(withTitle: "Cancel")
        let spinner = NSProgressIndicator(frame: NSRect(x: 0, y: 0, width: 320, height: 16))
        spinner.style = .bar
        spinner.isIndeterminate = true
        spinner.startAnimation(nil)
        sheet.accessoryView = spinner
        sheet.beginSheetModal(for: window) { [weak self] answer in
            guard answer == .alertFirstButtonReturn, let self, self.downloadJob === job else { return }
            self.downloadJob = nil
            job.cancel()
            self.status.stringValue = cancelled
        }
        let progress: (String) -> Void = { [weak self] text in
            DispatchQueue.main.async { if self?.downloadJob === job { sheet.informativeText = text } }
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try work(job, progress) }
            DispatchQueue.main.async {
                guard let self, self.downloadJob === job else { return }
                self.downloadJob = nil
                self.window.endSheet(sheet.window, returnCode: .OK)
                do { completion(self, try result.get()) }
                catch { self.showImportError(error) }
            }
        }
    }

    private func readVideo(_ url: URL, errorTitle: String = "Could not import file",
                           then action: @escaping (PlayerApp, Double) throws -> Void) {
        let token = UUID()
        importRequest = token
        status.stringValue = "Reading video…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try NativeAudio.duration(url) }
            DispatchQueue.main.async {
                guard let self, self.importRequest == token else { return }
                do { try action(self, result.get()) }
                catch { self.showImportError(error, title: errorTitle) }
            }
        }
    }

    func importPracticeVideo(_ url: URL, request: PracticeHandoff, notice: String = "Downloaded. Drag across the waveform to select a loop.") {
        if !VideoDownload.isPlayable(url) { offerConversion(url, handoff: request); return }
        readVideo(url) { app, length in
            let existing = app.selected?.path == url.path ? app.prefs : app.saved.settings[url.path]
            let settings = try request.settings(duration: length, keeping: existing)
            let title = request.title.isEmpty ? PracticeHandoff.title(forDownloaded: url) : request.title
            let clip = Clip(title: title, song: "YouTube", path: url.path, duration: length)
            app.addToLibrary(clip, settings: settings, notice: notice)
        }
    }

    func addToLibrary(_ clip: Clip, settings: ClipSettings? = nil, selectSong: Bool = false, notice: String? = nil) {
        let existing = clips.first { $0.path == clip.path }
        saved.hiddenPaths?.removeAll { $0 == clip.path }
        if existing == nil {
            clips.append(clip)
            saved.imports.append(clip)
            rebuildSongs()
        }
        if let settings {
            if selected?.path == clip.path { prefs = settings }
            saved.settings[clip.path] = settings
        }
        let section = existing ?? clip
        song.selectItem(withTitle: selectSong ? section.song : "All songs")
        search.stringValue = ""
        filter()
        save()
        load(section)
        if selected?.path == section.path { readyNotice = notice }
    }
    func importVideo(_ url: URL) {
        guard downloadJob == nil else { status.stringValue = "Finish the current import first."; return }
        guard url.isFileURL else { return }
        if url.pathExtension.lowercased() == "gloop" { openHandoff(url); return }
        guard !url.hasDirectoryPath else { return }
        guard FileManager.default.isReadableFile(atPath: url.path) else { status.stringValue = "This file could not be read. Check its location and permissions."; return }
        if !VideoDownload.isPlayable(url) { offerConversion(url); return }
        if let existing = clips.first(where: { $0.path == url.path }) { load(existing); return }
        readVideo(url) { app, length in
            let clip = Clip(title: url.deletingPathExtension().lastPathComponent, song: "Imported videos",
                            path: url.path, duration: length)
            app.addToLibrary(clip)
        }
    }

    /// File → Locate Missing Video…: the section chosen in the sidebar, or the open one.
    @objc func locateSelectedVideo() {
        let row = table.selectedRow
        guard let clip = (visible.indices.contains(row) ? visible[row] : nil) ?? selected else { status.stringValue = "Choose the section whose video is missing first."; return }
        guard !FileManager.default.fileExists(atPath: clip.path) else { status.stringValue = "“\(clip.title)” is at its saved location."; return }
        locateVideo(for: clip)
    }
    /// Ask where a missing video is now, then point its library entry there.
    func locateVideo(for clip: Clip) {
        guard window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.message = "Choose the video for “\(clip.title)”. Its loop, speed, favorite and practice history stay with it."; panel.prompt = "Use This Video"
        chooseFile(panel) { $0.relocate(clip, to: $1) }
    }
    func relocate(_ clip: Clip, to url: URL) {
        guard downloadJob == nil, takesWindow?.hasWork != true else { status.stringValue = "Finish the current import or recording first."; return }
        guard url.isFileURL, !url.hasDirectoryPath, FileManager.default.isReadableFile(atPath: url.path) else { status.stringValue = "This file could not be read. Check its location and permissions."; return }
        guard VideoDownload.isPlayable(url) else { status.stringValue = "Choose an MP4 or MOV. Other formats can be converted with File → Convert Video to MP4…"; return }
        if let existing = clips.first(where: { $0.path == url.path }) {
            if existing.path != clip.path { status.stringValue = "That video is already in the library as “\(existing.title)”. Choose the file that belongs to “\(clip.title)”." }
            return
        }
        readVideo(url, errorTitle: "Could not use this video") { app, length in
            // A different length usually means a different recording; saved loop times would not fit it.
            guard clip.duration > 0, abs(length-clip.duration) > 0.5 else { app.applyRelocation(clip,to: url,length: length); return }
            let alert = NSAlert(); alert.messageText = "This video has a different length"
            alert.informativeText = "“\(url.lastPathComponent)” is \(stamp(length)) long. “\(clip.title)” was \(stamp(clip.duration)). Use it for this section anyway?"
            alert.addButton(withTitle: "Cancel"); alert.addButton(withTitle: "Use This Video")
            alert.beginSheetModal(for: app.window) { [weak app] answer in
                if answer == .alertSecondButtonReturn { app?.applyRelocation(clip,to: url,length: length) } else { app?.status.stringValue = "The section was left unchanged." }
            }
        }
    }
    func applyRelocation(_ clip: Clip, to url: URL, length: Double) {
        let old = clip.path, new = url.path
        guard clips.contains(where: { $0.path == old }), !clips.contains(where: { $0.path == new }) else { return }
        save()
        // Nothing may be saved under the old location again once the section has moved.
        if selected?.path == old { selected?.path = new }
        clips.relocate(from: old, to: new, duration: length)
        saved.relocate(from: old,to: new,duration: length)
        if libraryFavorites.remove(old) != nil { libraryFavorites.insert(new) }
        libraryRecent = libraryRecent.map { $0 == old ? new : $0 }
        if !isDiagnosticRun { appDefaults.set(libraryFavorites.sorted(),forKey: "libraryFavorites"); appDefaults.set(libraryRecent,forKey: "libraryRecent") }
        if stats.data.relocate(from: old,to: new) > 0 { stats.changed = true }
        if stats.clip?.path == old { stats.clip?.path = new }
        if guided.data.relocate(from: old,to: new) > 0 { guided.changed = true }
        missingPaths.remove(old); persistStats(); save()
        rebuildSongs(); filter(); if isShowingLibrary { libraryBrowser?.refreshLibrary() }; startView?.refresh()
        guard let moved = clips.first(where: { $0.path == new }) else { return }
        load(moved); readyNotice = "Video located. Its settings and practice history were kept."
    }
    @objc func revealVideo() { if let selected { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: selected.path)]) } }
    @objc func removeFromLibrary() {
        guard let selected else { return }
        sampleStats(); persistStats(); stats.select(nil); refreshStatsUI()
        waveform.clear("Open a video to see its waveform."); waveWasPlaying = false
        save(); smooth.clear(); player.stop(); player.av.replaceCurrentItem(with: nil); metronome.reset()
        _ = decodeGeneration.next(); bpmRequest = UUID(); importRequest = UUID(); audioBusy = false; bpmBusy = false
        clips.removeAll { $0.path == selected.path }; saved.imports.removeAll { $0.path == selected.path }
        if saved.hiddenPaths == nil { saved.hiddenPaths = [] }; saved.hiddenPaths!.append(selected.path)
        self.selected = nil; aiTrimWindow?.clipDidChange(); refreshStatsUI(); saved.lastPath = nil; duration = 0; prefs = ClipSettings(); counter.reset()
        titleLabel.stringValue = "Choose a video"; subtitle.stringValue = ""; rebuildSongs(); filter(); updateControls(); save()
        status.stringValue = "Removed from library. The video file is unchanged."
    }
}
