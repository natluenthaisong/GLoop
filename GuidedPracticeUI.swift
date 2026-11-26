import AppKit

final class GuidedPracticeWindow: NSWindowController, NSWindowDelegate {
    unowned let app: PlayerApp
    let length = NSPopUpButton()
    let focus = NSPopUpButton()
    let stage = NSTextField(labelWithString: "")
    let clock = NSTextField(labelWithString: "")
    let instruction = NSTextField(wrappingLabelWithString: "")
    let stages = NSTextField(wrappingLabelWithString: "")
    let sessionNote = NSTextField(wrappingLabelWithString: "")
    let target = NSTextField(wrappingLabelWithString: "")
    let checkNote = NSTextField(wrappingLabelWithString: "")
    let comparison = NSTextField(wrappingLabelWithString: "")
    let history = NSTextField(wrappingLabelWithString: "")
    let notice = NSTextField(wrappingLabelWithString: "")
    let start = NSButton(title: "Start session",target: nil,action: nil)
    let next = NSButton(title: "Next stage",target: nil,action: nil)
    let finish = NSButton(title: "End session",target: nil,action: nil)
    var progressionHelper: NSButton!
    let beginCheck = NSButton(title: "Start five-take check",target: nil,action: nil)
    let replay = NSButton(title: "Play next take",target: nil,action: nil)
    let clean = NSButton(title: "Clean",target: nil,action: nil)
    let needsWork = NSButton(title: "Needs work",target: nil,action: nil)
    let cancel = NSButton(title: "Cancel check",target: nil,action: nil)
    let dateFormat: DateFormatter = { let f = DateFormatter(); f.dateStyle = .short; f.timeStyle = .short; return f }()
    init(app: PlayerApp) {
        self.app = app
        let w = NSWindow(contentRect: NSRect(x: 0,y: 0,width: 720,height: 740),styleMask: [.titled,.closable,.miniaturizable,.resizable],backing: .buffered,defer: false)
        super.init(window: w); w.title = "Practice Session"; w.minSize = NSSize(width: 660,height: 540); w.isReleasedWhenClosed = false; w.delegate = self
        let root = StudioSurface(GLoopTheme.canvas); w.contentView = root
        length.addItems(withTitles: ["20 minutes","10 minutes"]); length.setAccessibilityLabel("Practice session length")
        focus.addItems(withTitles: ["Shuffle feel & muting","Hand synchronization","String changes","Picking endurance"]); focus.setAccessibilityLabel("Practice focus")
        stage.font = .systemFont(ofSize: 18,weight: .semibold)
        clock.font = .monospacedDigitSystemFont(ofSize: 24,weight: .medium); clock.setAccessibilityLabel("Stage time remaining")
        for label in [instruction,stages,sessionNote,target,checkNote,comparison,history,notice] { label.font = .systemFont(ofSize: 13); label.textColor = GLoopTheme.text }
        for label in [sessionNote,notice,history] { label.font = .systemFont(ofSize: 12); label.textColor = GLoopTheme.muted }
        for (button,action) in [(start,#selector(toggleSession)),(next,#selector(nextStage)),(finish,#selector(endSession)),(beginCheck,#selector(startCheck)),(replay,#selector(playTake)),(clean,#selector(rateClean)),(needsWork,#selector(rateNeedsWork)),(cancel,#selector(cancelCheck))] { button.bezelStyle = .rounded; button.target = self; button.action = action }
        next.toolTip = "Move on when ready. Unused time is not counted as practice."
        clean.toolTip = "Your assessment: intended notes and rhythm, controlled string noise, comfortable motion."
        beginCheck.toolTip = "Play five takes of the current A–B phrase. Playback pauses after each take. Automatic speed increases wait until the check ends."
        progressionHelper = app.button("Use clean-play progression",#selector(PlayerApp.useGuidedProgression))
        progressionHelper.toolTip = "Open a clip and finish or cancel the fixed-speed check first."
        let helper = app.row([app.button("Join sections…",#selector(PlayerApp.joinFromPractice)),progressionHelper,app.flexible()])
        let content = app.col([
            app.row([length,focus,app.flexible()]),
            app.row([stage,app.flexible(),clock]),instruction,stages,
            app.row([start,next,finish,app.flexible()]),sessionNote,helper,NSBox.separator(),
            app.label("Five-take check",15,.semibold),target,checkNote,
            app.row([beginCheck,replay,clean,needsWork,cancel,app.flexible()],spacing: 6),
            comparison,NSBox.separator(),app.label("Recent sessions",13,.semibold),history,notice
        ],spacing: 14)
        let doc = TopDownView(); content.translatesAutoresizingMaskIntoConstraints = false; doc.addSubview(content)
        for v in content.arrangedSubviews { v.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true }
        let scroll = NSScrollView(); scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.documentView = doc
        scroll.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(scroll); doc.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),scroll.topAnchor.constraint(equalTo: root.topAnchor),scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),content.leadingAnchor.constraint(equalTo: doc.leadingAnchor,constant: 24),content.trailingAnchor.constraint(equalTo: doc.trailingAnchor,constant: -24),content.topAnchor.constraint(equalTo: doc.topAnchor,constant: 24),content.bottomAnchor.constraint(equalTo: doc.bottomAnchor,constant: -24)
        ])
        w.center(); refresh()
    }
    required init?(coder: NSCoder) { fatalError() }
    func windowWillClose(_ notification: Notification) { app.guided.running = false; app.cancelPracticeCheck(message: "Check cancelled. Completed checks remain saved."); app.persistGuided() }
    @objc func toggleSession() {
        app.sampleStats()
        if app.guided.current == nil { app.guided.start(minutes: length.indexOfSelectedItem == 1 ? 10 : 20,focus: focus.titleOfSelectedItem ?? "Timing") }
        else { app.guided.running.toggle() }
        app.persistGuided(); refresh()
    }
    @objc func nextStage() { app.sampleStats(); app.guided.next(); app.persistGuided(); refresh() }
    @objc func endSession() { app.sampleStats(); app.guided.finish(); app.persistGuided(); refresh() }
    @objc func startCheck() { app.startPracticeCheck() }
    @objc func playTake() { app.playPracticeTake() }
    @objc func rateClean() { app.ratePracticeTake(clean: true) }
    @objc func rateNeedsWork() { app.ratePracticeTake(clean: false) }
    @objc func cancelCheck() { app.cancelPracticeCheck(message: "Check cancelled. Completed checks remain saved."); refresh() }
    func refresh() {
        let s = app.guided.current
        length.isEnabled = s == nil; focus.isEnabled = s == nil
        if let s {
            length.selectItem(at: s.minutes == 10 ? 1 : 0); focus.selectItem(withTitle: s.focus)
            stage.stringValue = GuidedPractice.stages[s.stage]; clock.stringValue = stamp(ceil(s.remaining))
            instruction.stringValue = GuidedPractice.guidance[s.stage]
            stages.stringValue = GuidedPractice.stages.enumerated().map { "\($0.offset == s.stage ? "• " : "")\($0.element)   \(practiceDuration(s.seconds[$0.offset])) / \(Int(s.goals[$0.offset]/60))m" }.joined(separator: "\n")
            sessionNote.stringValue = s.remaining <= 0 ? "Stage time reached. Take a break, then choose Next stage. Playback stays under your control." : app.guided.running ? "Counts active video playback only. Pausing playback stops the clock; hand breaks are not counted." : "Session clock paused. Resume when ready."
        } else {
            stage.stringValue = "Your practice session"; clock.stringValue = ""
            instruction.stringValue = "Warm up, work on one phrase, connect sections, then play for enjoyment."
            stages.stringValue = "20 minutes: 2 + 6 + 6 + 6   ·   10 minutes: 1 + 3 + 3 + 3"
            sessionNote.stringValue = "Choose a focus and start the session. Open any clip in the player."
        }
        start.title = s == nil ? "Start session" : app.guided.running ? "Pause session" : "Resume session"
        start.isEnabled = s?.remaining != 0; next.isEnabled = s != nil; finish.isEnabled = s != nil
        next.title = s?.stage == 3 ? "Finish session" : "Next stage"
        let current = app.practiceTarget
        target.stringValue = current.map { "\($0.clip.song) · \($0.clip.title)\n\(stamp($0.a,precise: true))–\(stamp($0.b,precise: true)) · \(practiceSpeed($0.speed)) · Pitch \($0.pitch)" } ?? "Open a clip and select a short A–B phrase in the player."
        let check = app.practiceCheck
        progressionHelper.isEnabled = current != nil && check == nil
        beginCheck.isHidden = check != nil; replay.isHidden = check == nil; clean.isHidden = check == nil; needsWork.isHidden = check == nil; cancel.isHidden = check == nil
        beginCheck.isEnabled = current != nil && app.smooth.ready && !app.audioBusy && !app.pendingPause
        clean.isEnabled = check?.pending != nil; needsWork.isEnabled = clean.isEnabled
        replay.isEnabled = check != nil && check?.pending == nil && !app.isPlaying
        replay.title = "Play take \((check?.ratings.count ?? 0)+1)"
        if let check {
            checkNote.stringValue = check.pending != nil ? "Take \(check.ratings.count+1) finished. Rate the sound and rhythm: Clean or Needs work." : "\(check.ratings.count) / 5 rated · \(check.ratings.filter { $0 }.count) clean. \(app.isPlaying ? "Playing this take…" : "Ready for the next take.")"
        } else { checkNote.stringValue = app.practiceCheckNotice ?? "Five full takes, one at a time, at a fixed speed. You rate each one; GLoop does not listen to your guitar." }
        if let current {
            let matching = app.guided.data.comparison(for: current)
            let best = app.guided.data.checks.filter { $0.target.matches(current,includeSpeed: false) && $0.cleanCount == 5 }.map { $0.target.speed }.max()
            let rows = matching.enumerated().map { index, result in "\(index == 0 ? "Baseline · " : "")\(dateFormat.string(from: result.date))   \(result.cleanCount) / 5 rated clean at \(practiceSpeed(result.target.speed))" }
            comparison.stringValue = (rows.isEmpty ? "No check for this exact phrase, speed and pitch yet. Your first result becomes the baseline." : "Same phrase, speed and pitch:\n" + rows.joined(separator: "\n")) + (best.map { "\nHighest speed with a 5 / 5 check: \(practiceSpeed($0)). Repeat it another day to confirm." } ?? "")
        } else { comparison.stringValue = "Checks compare the same clip, A–B markers, speed and pitch." }
        let past = app.guided.data.sessions.filter { $0.ended != nil }.suffix(3).reversed()
        history.stringValue = past.isEmpty ? "No completed sessions yet. Ending early still saves your actual playback time." : past.map { "\(dateFormat.string(from: $0.started))   \(practiceDuration($0.total)) / \($0.minutes)m   ·   \($0.focus)" }.joined(separator: "\n")
        notice.stringValue = app.guidedStore?.notice ?? "Saved only on this Mac. Check ratings are final; player Undo applies only to ordinary clean marks. Closing this window pauses the session clock."
    }
}

extension PlayerApp {
    var practiceTarget: PracticeTarget? {
        guard let selected, duration > 0 else { return nil }
        let value = PracticeTarget(clip: selected,a: prefs.a,b: min(duration,prefs.b ?? duration),speed: prefs.speed,pitch: prefs.pitchShift)
        return value.valid ? value : nil
    }
    func setupGuidedPractice() {
        guidedStore = GuidedPracticeStore(url: uiTest || smoke || measuring ? nil : support.appendingPathComponent("GuidedPractice.json"))
        guided.data = guidedStore.load()
    }
    func persistGuided() { if guided.changed, guidedStore?.save(guided.data) == true { guided.changed = false } }
    @objc func showGuidedPractice() {
        if isShowingStart { startGuided(); return }
        if guidedWindow == nil {
            guidedWindow = GuidedPracticeWindow(app: self)
            if uiTest && ProcessInfo.processInfo.arguments.contains("--ui-test-small") { guidedWindow?.window?.setContentSize(NSSize(width: 660,height: 508)) }
        }
        guidedWindow?.window?.appearance = window.appearance; guidedWindow?.showWindow(nil); guidedWindow?.refresh()
    }
    @objc func joinFromPractice() { window.makeKeyAndOrderFront(nil); joinSections() }
    @objc func useGuidedProgression() {
        guard selected != nil, practiceCheck == nil else { return }
        prefs.looping = true; loopCheck.state = .on; loopChanged()
        progressionMenu.selectItem(at: 2); progressionChanged(); guidedWindow?.refresh()
    }
    func pausePracticePlayback() {
        sampleStats(); smooth.pause(); player.pause(true); metronome.stop(); stats.resetClock(); setPlayTitle("Play")
    }
    func startPracticeCheck() {
        guard practiceCheck == nil, let target = practiceTarget, smooth.ready, !audioBusy, !pendingPause else { return }
        pausePracticePlayback(); cleanProgress.reset(); updateCleanProgressUI()
        practiceCheck = PracticeCheck(target: target); practiceCheckNotice = nil
        playPracticeTake()
    }
    func playPracticeTake() {
        guard let check = practiceCheck, check.pending == nil, let target = practiceTarget, target.matches(check.target) else { return }
        pausePracticePlayback(); counter.reset(); seek(prefs.a); updateProgress(); togglePlay(); guidedWindow?.refresh()
    }
    /// Called after the normal playback boundary has accounted for a full loop.
    func practiceCheckBoundary() {
        guard practiceCheck != nil else { return }
        if let loop = stats.latestLoop, practiceCheck?.receive(loop) == true {
            pausePracticePlayback(); status.stringValue = "Take finished. Rate it in Practice Session."; guidedWindow?.refresh()
        }
    }
    func validatePracticeCheck() {
        guard let check = practiceCheck else { return }
        guard let current = practiceTarget, check.target.matches(current) else { cancelPracticeCheck(message: "Check cancelled because the clip, loop, speed or pitch changed. Start a new check for this phrase."); return }
    }
    func ratePracticeTake(clean: Bool) {
        guard practiceCheck?.rate(clean: clean) == true else { return }
        stats.markCheckRating(clean); persistStats()
        if let result = practiceCheck?.result {
            guided.data.checks.append(result); guided.changed = true; persistGuided()
            practiceCheck = nil; practiceCheckNotice = "Check saved: \(result.cleanCount) / 5 rated clean. Compare the same phrase and speed next time."
        }
        refreshStatsUI(); guidedWindow?.refresh()
    }
    func cancelPracticeCheck(message: String) {
        guard practiceCheck != nil else { return }
        practiceCheck = nil; practiceCheckNotice = message
        pausePracticePlayback(); guidedWindow?.refresh()
    }
}
