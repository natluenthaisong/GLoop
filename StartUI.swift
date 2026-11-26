import AppKit

/// A task chooser in the main window, not a blocking tour or a new data store.
final class PracticeStartView: StudioStartSurface {
    unowned let app: PlayerApp
    let sectionTitle = NSTextField(wrappingLabelWithString: "")
    let sectionDetail = NSTextField(wrappingLabelWithString: "")
    let primary = NSButton()
    let choose = NSButton()
    let launch = NSButton(checkboxWithTitle: "Show this screen when GLoop opens",target: nil,action: nil)
    let session = NSButton()
    let sessionDetail = NSTextField(wrappingLabelWithString: "")

    init(app: PlayerApp) {
        self.app = app
        super.init(frame: .zero)
        func text(_ value: String, size: CGFloat = 13, weight: NSFont.Weight = .regular) -> NSTextField {
            let field = NSTextField(wrappingLabelWithString: value)
            field.font = .systemFont(ofSize: size,weight: weight); field.textColor = GLoopTheme.text
            return field
        }
        func action(_ control: NSButton, _ title: String, _ selector: Selector) -> NSButton {
            control.title = title; control.target = app; control.action = selector; control.bezelStyle = .rounded
            return control
        }
        sectionTitle.font = .systemFont(ofSize: 18,weight: .semibold); sectionTitle.textColor = GLoopTheme.text
        sectionDetail.font = .systemFont(ofSize: 13); sectionDetail.textColor = GLoopTheme.muted
        sessionDetail.font = .systemFont(ofSize: 13); sessionDetail.textColor = GLoopTheme.muted
        action(primary,"Play this section",#selector(PlayerApp.startSection)); primary.controlSize = .large
        primary.heightAnchor.constraint(equalToConstant: 36).isActive = true
        action(choose,"Choose another section…",#selector(PlayerApp.chooseStartSection))
        action(session,"Set up a session…",#selector(PlayerApp.startGuided))
        let recorder = app.button("Open recorder…",#selector(PlayerApp.startRecorder))
        let player = app.button("Go to player",#selector(PlayerApp.browsePlayer))
        launch.target = app; launch.action = #selector(PlayerApp.startPreferenceChanged)
        let headline = text("Start practicing",size: 26,weight: .semibold)
        let intro = text("Choose a section, set a comfortable speed, then press Play.")
        intro.textColor = GLoopTheme.muted
        let steps = text("To repeat a short phrase: drag across the waveform and turn on Repeat.\nUse Speed on the right to slow it down. Your saved settings stay in place.")
        steps.textColor = GLoopTheme.muted
        let recordDetail = text("Record through your guitar interface, listen against the lesson, and export a take.\nNo video yet? Choose a built-in single-note trainer in the recorder.")
        recordDetail.textColor = GLoopTheme.muted
        let content = app.col([
            headline,intro,NSBox.separator(),sectionTitle,sectionDetail,
            app.row([primary,choose,app.flexible()]),steps,NSBox.separator(),
            app.row([app.label("Follow a practice routine",15,.semibold),app.flexible(),session]),sessionDetail,
            NSBox.separator(),app.row([app.label("Record and compare",15,.semibold),app.flexible(),recorder]),recordDetail,
            NSBox.separator(),app.row([launch,app.flexible(),player])
        ],spacing: 16)
        content.translatesAutoresizingMaskIntoConstraints = false
        for view in content.arrangedSubviews { view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true }
        let doc = TopDownView(), scroll = NSScrollView()
        doc.translatesAutoresizingMaskIntoConstraints = false; scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true; scroll.drawsBackground = false; scroll.documentView = doc
        doc.addSubview(content); addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            content.widthAnchor.constraint(equalToConstant: 700),content.centerXAnchor.constraint(equalTo: doc.centerXAnchor),
            content.topAnchor.constraint(equalTo: doc.topAnchor,constant: 38),content.bottomAnchor.constraint(equalTo: doc.bottomAnchor,constant: -38)
        ])
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }
    func refresh() {
        let clip = app.startClip
        let available = clip.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        if let clip {
            let settings = app.selected?.path == clip.path ? app.prefs : (app.saved.settings[clip.path] ?? ClipSettings()).normalized(duration: clip.duration)
            sectionTitle.stringValue = clip.song + "\n" + clip.title
            sectionDetail.stringValue = available ? "\(practiceSpeed(settings.speed)) speed · \(settings.looping ? "Repeat on" : "Repeat off") · Phrase \(stamp(settings.a))–\(stamp(settings.b ?? clip.duration))" : "This video is no longer at its saved location. Locate it to keep this section's settings and history, or choose another section."
            primary.title = available ? "Play this section" : "Locate video…"
            choose.title = "Choose another section…"
        } else {
            sectionTitle.stringValue = "Open your first practice video"
            sectionDetail.stringValue = "Use an MP4 or MOV guitar lesson or cover. It will appear in your library."
            primary.title = "Open a video…"; choose.title = "Browse library"
        }
        session.isEnabled = available
        sessionDetail.stringValue = available ? "Choose 10 or 20 minutes for warm-up, a tricky phrase, connected sections, and a play-through." : "Open or choose a video section first, then set up a 10- or 20-minute routine."
        launch.state = app.showStartOnLaunch ? .on : .off
    }
}

class StudioStartSurface: NSView {
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) { GLoopTheme.canvas.setFill(); bounds.fill() }
}

extension PlayerApp {
    var showStartOnLaunch: Bool { appDefaults.object(forKey: "showStartOnLaunch") as? Bool ?? true }
    var startClip: Clip? { selected ?? clips.first(where: { $0.path == saved.lastPath }) ?? clips.first }
    var isShowingStart: Bool { startView?.isHidden == false }
    var shouldShowStartAtLaunch: Bool {
        if smoke || measuring || switchTiming { return false }
        if uiTest { return ProcessInfo.processInfo.arguments.contains("--ui-test-start") }
        return showStartOnLaunch && pendingFiles.isEmpty
    }
    func installStartView(in root: NSView) {
        let view = PracticeStartView(app: self); startView = view
        view.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(view); view.isHidden = true
        NSLayoutConstraint.activate([view.leadingAnchor.constraint(equalTo: root.leadingAnchor),view.trailingAnchor.constraint(equalTo: root.trailingAnchor),view.topAnchor.constraint(equalTo: root.topAnchor),view.bottomAnchor.constraint(equalTo: root.bottomAnchor)])
    }
    @objc func showStart() {
        guard takesWindow?.hasWork != true else { takesWindow?.showWindow(nil); return }
        if isShowingLibrary { leaveLibrary() }
        playWhenReady = false; pausePracticePlayback()
        workspaceViews.forEach { $0.isHidden = true }
        startView?.refresh(); startView?.isHidden = false
        window.makeKeyAndOrderFront(nil); window.makeFirstResponder(startView?.primary)
        window.defaultButtonCell = startView?.primary.cell as? NSButtonCell
    }
    @objc func leaveStart() {
        startView?.isHidden = true; workspaceViews.forEach { $0.isHidden = false }
        window.defaultButtonCell = nil; window.makeFirstResponder(video)
    }
    @objc func startPreferenceChanged() {
        if !uiTest { appDefaults.set(startView?.launch.state == .on,forKey: "showStartOnLaunch") }
    }
    @objc func browsePlayer() {
        let clip = startClip
        leaveStart()
        if selected == nil, let clip, FileManager.default.fileExists(atPath: clip.path) { load(clip) }
    }
    @objc func startSection() {
        guard let clip = startClip else { openFile(); return }
        // "Locate video…": the section keeps its settings instead of being imported again as a new entry.
        guard FileManager.default.fileExists(atPath: clip.path) else { locateVideo(for: clip); return }
        leaveStart()
        if selected?.path != clip.path {
            load(clip)
            // Loading briefly runs muted video for decoding. Queue real playback
            // even while that temporary video state reports playing.
            if selected?.path == clip.path { togglePlay() }
        } else if !isPlaying { togglePlay() }
    }
    @objc func chooseStartSection() {
        showLibrary()
    }
    @objc func startGuided() {
        browsePlayer(); showGuidedPractice()
    }
    @objc func startRecorder() {
        let clip = startClip
        leaveStart()
        if selected == nil, let clip, FileManager.default.fileExists(atPath: clip.path) { load(clip) }
        showTakes()
        if selected == nil { takesWindow?.mode.selectItem(at: 1); takesWindow?.modeChanged() }
    }
}
