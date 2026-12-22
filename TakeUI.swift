import AppKit
import AVFoundation
import UniformTypeIdentifiers

final class TakeWaveView: NSView {
    var reference: [Float] = []
    var guitar: [Float] = []
    var chart: NoteChart?
    var report: TakeReport?
    var seconds = 0.0
    var speed = 1.0
    override var isFlipped: Bool { true }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        GLoopTheme.canvas.setFill(); bounds.fill()
        if let chart {
            let left: CGFloat = 64, span = max(100,bounds.width-left-20)
            let range = max(2.5,min(6,Double(span)/100))
            let start = max(0,seconds-0.5)
            for (i,midi) in chart.tuning.enumerated() {
                let string = ["C","C♯","D","E♭","E","F","F♯","G","A♭","A","B♭","B"][midi % 12] + String(midi/12-1)
                let y = CGFloat(24+i*24)
                (string as NSString).draw(at: NSPoint(x: 8,y: y-8),withAttributes: [.font:NSFont.systemFont(ofSize: 12),.foregroundColor:GLoopTheme.muted])
                GLoopTheme.border.setStroke(); let line = NSBezierPath(); line.move(to: NSPoint(x: 30,y: y)); line.line(to: NSPoint(x: bounds.width-8,y: y)); line.stroke()
            }
            for (index,note) in chart.notes.enumerated() {
                let x = left+CGFloat((note.time/speed-start)/range)*span
                guard x>=30, x<bounds.width-14 else { continue }
                let y = CGFloat(24+note.string*24)
                let color: NSColor
                if let notes = report?.notes, index<notes.count { color = notes[index].uncertain || (notes[index].correctPitch && notes[index].offset == nil) ? GLoopTheme.muted : notes[index].correctPitch && notes[index].onTime ? .systemGreen : .systemOrange }
                else { color = GLoopTheme.accent }
                color.setFill(); NSBezierPath(ovalIn: NSRect(x: x-11,y: y-11,width: 22,height: 22)).fill()
                let text = NSAttributedString(string: String(note.fret),attributes: [.font:NSFont.monospacedDigitSystemFont(ofSize: 12,weight: .medium),.foregroundColor:GLoopTheme.canvas])
                text.draw(at: NSPoint(x: x-text.size().width/2,y: y-8))
            }
            let x = left+CGFloat((seconds-start)/range)*span
            GLoopTheme.text.setStroke(); let cursor = NSBezierPath(); cursor.move(to: NSPoint(x: x,y: 8)); cursor.line(to: NSPoint(x: x,y: 160)); cursor.stroke()
        } else {
            for (values,index,name) in [(reference,0,"Reference"),(guitar,1,"Your take")] {
                let center = CGFloat(42+index*72), width = max(1,Int(bounds.width)-94)
                (name as NSString).draw(at: NSPoint(x: 4,y: center-7),withAttributes: [.font:NSFont.systemFont(ofSize: 11),.foregroundColor:GLoopTheme.muted])
                GLoopTheme.accent.setStroke(); let path = NSBezierPath()
                // Keep an idle interface's noise near the baseline instead of magnifying it.
                var peak: Float = 0.01
                for v in values { peak = max(peak,abs(v)) }
                let scale = values.isEmpty ? Float(1) : peak
                for x in 0..<width where !values.isEmpty {
                    let lo = x*values.count/width, hi = min(values.count,max(lo+1,(x+1)*values.count/width))
                    var p: Float = 0
                    for i in lo..<hi { p = max(p,abs(values[i])) }
                    let h = max(0.5,CGFloat(p/scale)*30)
                    path.move(to: NSPoint(x: CGFloat(88+x),y: center-h)); path.line(to: NSPoint(x: CGFloat(88+x),y: center+h))
                }
                path.stroke()
            }
        }
    }
}

final class TakesWindow: NSWindowController, NSWindowDelegate {
    unowned let app: PlayerApp
    let mode = NSPopUpButton(), input = NSPopUpButton(), history = NSPopUpButton(), listen = NSPopUpButton(), gain = NSPopUpButton()
    let record = NSButton(title: "Record one phrase",target: nil,action: nil)
    let stop = NSButton(title: "Stop",target: nil,action: nil)
    let playback = NSButton(title: "Play comparison",target: nil,action: nil)
    let exportAudio = NSButton(title: "Export audio…",target: nil,action: nil)
    let exportVideo = NSButton(title: "Export for Facebook…",target: nil,action: nil)
    let include = NSButton(checkboxWithTitle: "Include practice audio in export",target: nil,action: nil)
    let referenceVolume = NSSlider(value: 35,minValue: 0,maxValue: 100,target: nil,action: nil)
    let speed = NSSlider(value: 65,minValue: 25,maxValue: 100,target: nil,action: nil)
    let speedText = NSTextField(labelWithString: "65%")
    let alignment = NSTextField(string: "0")
    let start = NSTextField(string: "0:00.000"), end = NSTextField(string: "0:00.000")
    let target = NSTextField(wrappingLabelWithString: "")
    let state = NSTextField(wrappingLabelWithString: "Choose your input, then record one A–B phrase.")
    let analysis = NSTextField(wrappingLabelWithString: "Record a take to compare it with your practice audio.")
    let noteDetails = NSTextField(wrappingLabelWithString: "")
    let takeDetails = NSTextField(wrappingLabelWithString: "")
    let meter = NSLevelIndicator(), meterText = NSTextField(labelWithString: "Input idle")
    let wave = TakeWaveView()
    let chartView = TakeWaveView()
    let preview = VideoHost(frame: .zero), video = NativeVideo()
    var devices: [AVCaptureDevice] = []
    var takes: [GuitarTake] = [], selectedTake: GuitarTake?
    var loadedGuitar: AVAudioPCMBuffer?, loadedReference: AVAudioPCMBuffer?
    var customChart: NoteChart?
    var capture: GuitarCapture?
    var referencePlayer: AVAudioPlayer?, guitarPlayer: AVAudioPlayer?
    var timer: Timer?
    var exportTask: Task<Void,Never>?
    var generation = UUID()
    var phase = TakePhase.idle { didSet { phaseStarted = GuitarCapture.hostNow; if let status = phase.status { state.stringValue = status } } }
    var phaseStarted = 0.0
    var savingTake: GuitarTake?
    var firstSample = 0.0, scheduledStart = 0.0, lastSignal = 0.0, takeLength = 0.0
    var videoStarted = false
    var workingTake: GuitarTake?
    /// The input a take is being recorded from, to tell its disconnection from any other device's.
    var recordingInputID: String?
    var inputsChanged = false
    var deviceObservers: [NSObjectProtocol] = []
    var root: URL { app.support.appendingPathComponent("Takes",isDirectory: true) }
    var selectedChart: NoteChart? { mode.indexOfSelectedItem == 1 ? .stringChanges : mode.indexOfSelectedItem == 2 ? .picking : mode.indexOfSelectedItem == 3 ? customChart : nil }

    init(app: PlayerApp) {
        self.app = app
        let w = NSWindow(contentRect: NSRect(x: 0,y: 0,width: 820,height: 820),styleMask: [.titled,.closable,.resizable,.miniaturizable],backing: .buffered,defer: false)
        super.init(window: w); w.title = "Record & Compare"; w.minSize = NSSize(width: 700,height: 580); w.isReleasedWhenClosed = false; w.delegate = self
        let surface = StudioSurface(GLoopTheme.canvas); w.contentView = surface
        mode.addItems(withTitles: ["Current video phrase","Trainer: E minor string changes","Trainer: low E picking pulse"])
        mode.target = self; mode.action = #selector(modeChanged); mode.setAccessibilityLabel("Recording source")
        input.setAccessibilityLabel("Guitar recording input"); input.target = self; input.action = #selector(inputChanged)
        history.setAccessibilityLabel("Saved guitar takes"); history.target = self; history.action = #selector(selectTake)
        listen.addItems(withTitles: ["Your guitar","Reference","Both"]); listen.setAccessibilityLabel("Comparison audio")
        gain.addItems(withTitles: ["1×","2×","4×","8×"]); gain.setAccessibilityLabel("Guitar playback and export gain")
        gain.toolTip = "Changes playback/export only. The original recording is preserved. Export reduces the mix if needed to avoid clipping."
        alignment.target = self; alignment.action = #selector(alignChanged); alignment.setAccessibilityLabel("Recording alignment milliseconds")
        alignment.toolTip = "Positive values move your recording earlier. Match the waveforms or listen before interpreting timing. This also compensates for input/output latency."
        speed.target = self; speed.action = #selector(modeChanged); speed.setAccessibilityLabel("Trainer speed percent")
        referenceVolume.setAccessibilityLabel("Practice reference volume percent")
        referenceVolume.toolTip = "Practice audio uses the Mac's selected output. No live input monitoring is added."
        start.setAccessibilityLabel("Export start time"); end.setAccessibilityLabel("Export end time")
        meter.minValue = 0; meter.maxValue = 1; meter.warningValue = 0.75; meter.criticalValue = 0.99; meter.levelIndicatorStyle = .continuousCapacity
        for v in [target,state,analysis,noteDetails,takeDetails] { v.font = .systemFont(ofSize: 13); v.textColor = GLoopTheme.text }
        meterText.font = .monospacedDigitSystemFont(ofSize: 12,weight: .regular)
        for (button,action) in [(record,#selector(begin)),(stop,#selector(stopAction)),(playback,#selector(playComparison)),(exportAudio,#selector(exportM4A)),(exportVideo,#selector(exportMP4))] { button.bezelStyle = .rounded; button.target = self; button.action = action }
        preview.playerLayer = video.layer
        preview.heightAnchor.constraint(equalToConstant: 210).isActive = true; wave.heightAnchor.constraint(equalToConstant: 145).isActive = true; chartView.heightAnchor.constraint(equalToConstant: 170).isActive = true
        wave.setAccessibilityElement(true); wave.setAccessibilityLabel("Reference and guitar waveforms, with heights scaled separately")
        chartView.setAccessibilityElement(true); chartView.setAccessibilityLabel("Guitar note targets. String 1 at top, string 6 at bottom.")
        let refresh = NSButton(title: "Refresh inputs",target: self,action: #selector(refreshInputs)); refresh.bezelStyle = .rounded
        let chart = NSButton(title: "Import note chart…",target: self,action: #selector(importChart)); chart.bezelStyle = .rounded
        let reveal = NSButton(title: "Show takes in Finder",target: self,action: #selector(revealTakes)); reveal.bezelStyle = .rounded
        let content = app.col([
            app.row([mode,chart,app.flexible()]),target,
            app.row([app.muted("Input"),input,refresh,app.flexible()]),
            app.row([app.muted("Reference volume"),referenceVolume,app.muted("Trainer speed"),speed,speedText]),
            preview,chartView,
            app.row([record,stop,meter,meterText,app.flexible()]),state,NSBox.separator(),
            app.row([app.label("Saved takes",15,.semibold),history,app.flexible(),reveal]),takeDetails,wave,
            app.row([listen,playback,app.muted("Guitar gain"),gain,app.flexible()]),
            app.row([app.muted("Alignment (ms)"),alignment,app.muted("Positive = earlier · wave heights scaled separately"),app.flexible()]),
            analysis,noteDetails,NSBox.separator(),
            app.row([app.muted("Export from"),start,app.muted("to"),end,app.flexible()]),
            include,app.row([exportAudio,exportVideo,app.flexible()]),
            app.muted("Saved only on this Mac. Export creates a file; GLoop never posts to Facebook. MP4 uses a title image and your audio, not the lesson video.")
        ],spacing: 12)
        for v in content.arrangedSubviews { v.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true }
        for f in [alignment,start,end] { f.widthAnchor.constraint(equalToConstant: 100).isActive = true }
        for s in [referenceVolume,speed] { s.widthAnchor.constraint(equalToConstant: 100).isActive = true }
        meter.widthAnchor.constraint(equalToConstant: 80).isActive = true
        history.widthAnchor.constraint(lessThanOrEqualToConstant: 360).isActive = true
        input.widthAnchor.constraint(lessThanOrEqualToConstant: 370).isActive = true
        let doc = TopDownView(), scroll = NSScrollView(); doc.translatesAutoresizingMaskIntoConstraints = false; content.translatesAutoresizingMaskIntoConstraints = false; scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true; scroll.drawsBackground = false; scroll.documentView = doc; doc.addSubview(content); surface.addSubview(scroll)
        NSLayoutConstraint.activate([scroll.leadingAnchor.constraint(equalTo: surface.leadingAnchor),scroll.trailingAnchor.constraint(equalTo: surface.trailingAnchor),scroll.topAnchor.constraint(equalTo: surface.topAnchor),scroll.bottomAnchor.constraint(equalTo: surface.bottomAnchor),doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),content.leadingAnchor.constraint(equalTo: doc.leadingAnchor,constant: 20),content.trailingAnchor.constraint(equalTo: doc.trailingAnchor,constant: -20),content.topAnchor.constraint(equalTo: doc.topAnchor,constant: 20),content.bottomAnchor.constraint(equalTo: doc.bottomAnchor,constant: -20)])
        // A recording cut off by GLoop closing is listed as an interrupted take before the list is shown.
        let recovered = GuitarTake.recoverInterrupted(in: root)
        w.center(); refreshInputs(); modeChanged(); reloadTakes()
        if recovered > 0 { state.stringValue = recovered == 1 ? "Recovered a recording that was cut off when GLoop closed. It is listed as an interrupted take." : "Recovered \(recovered) recordings that were cut off when GLoop closed. They are listed as interrupted takes." }
        for name in [AVCaptureDevice.wasDisconnectedNotification,AVCaptureDevice.wasConnectedNotification] {
            deviceObservers.append(NotificationCenter.default.addObserver(forName: name,object: nil,queue: .main) { [weak self] note in
                guard let self, let device = note.object as? AVCaptureDevice, device.hasMediaType(.audio) else { return }
                self.inputsChanged = true
                if name == AVCaptureDevice.wasDisconnectedNotification, device.uniqueID == self.recordingInputID { self.inputLost("\(device.localizedName) was disconnected.") }
            })
        }
        // Common modes: a held menu or a window resize must not stop the clock that ends a take at its length.
        let clock = Timer(timeInterval: 0.04,repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(clock,forMode: .common); timer = clock
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { timer?.invalidate(); deviceObservers.forEach(NotificationCenter.default.removeObserver) }
    var hasWork: Bool { phase.isWorking }
    /// The recording input went away or stopped delivering audio. Keep what was played, or drop a take that had not started.
    func inputLost(_ reason: String) {
        switch phase.onInputLoss {
        case .savePartial: finishTake(interrupted: true,notice: reason + " The part you played is saved as an interrupted take. Reconnect the input before recording again.",endedAt: lastSignal+0.15)
        case .discard: cancelPreparation(reason + " Nothing was recorded. Reconnect the input and try again.")
        case .ignore: break
        }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if hasWork { state.stringValue = "Use Stop before closing. Your recording will be kept."; return false }
        referencePlayer?.stop(); guitarPlayer?.stop(); video.pause(true); return true
    }
    @objc func refreshInputs() {
        guard !hasWork else { return }
        let remembered = appDefaults.string(forKey: "takeInputUID")
        devices = GuitarCapture.devices(); Self.fill(input,titles: devices.map(\.localizedName))
        if let index = devices.firstIndex(where: { $0.uniqueID == remembered }) ?? devices.firstIndex(where: { $0.localizedName.contains("THR") }) { input.selectItem(at: index) }
        updateButtons()
    }
    @objc func inputChanged() { if devices.indices.contains(input.indexOfSelectedItem) { appDefaults.set(devices[input.indexOfSelectedItem].uniqueID,forKey: "takeInputUID") } }
    @objc func modeChanged() {
        // Analysis of a saved take only reads; the target may be shown while it runs (it does on first open).
        guard !hasWork || phase == .analyzing else { return }
        speedText.stringValue = String(format: "%.0f%%",speed.doubleValue)
        speed.isEnabled = selectedChart != nil; chartView.chart = selectedChart; chartView.report = nil; chartView.seconds = 0; chartView.speed = speed.doubleValue/100; chartView.needsDisplay = true; chartView.isHidden = selectedChart == nil
        chartView.setAccessibilityValue(selectedChart?.notes.enumerated().map { String(format: "Note %d: string %d, fret %d, at %.2f seconds, for %.2f seconds",$0.offset+1,$0.element.string+1,$0.element.fret,$0.element.time/chartView.speed,$0.element.duration/chartView.speed) }.joined(separator: "; ") ?? "")
        preview.isHidden = selectedChart != nil
        if let chart = selectedChart { target.stringValue = "\(chart.title) · \(chart.notes.count) single notes · scored after recording\nUse a clean guitar signal. Original exercises, scored after the take."; video.stop(); target.stringValue += "\nTuning (low to high): " + chart.tuning.reversed().map { ["C","C♯","D","E♭","E","F","F♯","G","A♭","A","B♭","B"][$0 % 12] }.joined(separator: " ") }
        else if let clip = app.selected {
            target.stringValue = "\(clip.song) · \(clip.title)\n\(stamp(app.prefs.a,precise: true))–\(stamp(app.prefs.b ?? app.duration,precise: true)) · \(practiceSpeed(app.prefs.speed)) · Pitch \(app.prefs.pitchShift)"
            video.open(URL(fileURLWithPath: clip.path)); video.setVolume(0); video.seek(app.prefs.a)
        } else { target.stringValue = "Open a video in GLoop, or choose a trainer exercise." }
        updateButtons()
    }
    /// One menu item per title, in order. `addItem(withTitle:)` removes an existing item with the same title,
    /// which left the menu shorter than the list behind it and made later rows open a different take.
    static func fill(_ popup: NSPopUpButton, titles: [String], toolTips: [String] = []) {
        popup.removeAllItems()
        for (index,title) in titles.enumerated() {
            let item = NSMenuItem(title: title,action: nil,keyEquivalent: "")
            if toolTips.indices.contains(index) { item.toolTip = toolTips[index] }
            popup.menu?.addItem(item)
        }
        if !titles.isEmpty { popup.selectItem(at: 0) }
    }
    /// Removes the working files of a take that never got its details saved.
    /// A folder with take details is a saved take and is never touched.
    nonisolated static func discardUnsaved(_ folder: URL) {
        guard !FileManager.default.fileExists(atPath: folder.appendingPathComponent("take.json").path) else { return }
        for name in ["reference.wav","raw.caf",GuitarTake.partialName] { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
        try? FileManager.default.removeItem(at: folder)
    }
    func updateButtons() {
        record.isEnabled = !hasWork && devices.indices.contains(input.indexOfSelectedItem) && (selectedChart != nil || (app.smooth.ready && !app.audioBusy && app.practiceTarget != nil))
        stop.isEnabled = hasWork || referencePlayer?.isPlaying == true || guitarPlayer?.isPlaying == true
        playback.isEnabled = !hasWork && loadedGuitar != nil && loadedReference != nil
        for b in [exportAudio,exportVideo] { b.isEnabled = !hasWork && loadedGuitar != nil && selectedTake != nil }
        for c in [mode,input,history,listen,gain] { c.isEnabled = !hasWork }
        for c in [alignment,start,end] { c.isEnabled = !hasWork && selectedTake != nil }
        include.isEnabled = !hasWork; speed.isEnabled = !hasWork && selectedChart != nil; referenceVolume.isEnabled = !hasWork
    }
    @objc func begin() {
        guard record.isEnabled else { return }
        let permissionToken = UUID(); generation = permissionToken
        phase = .askingPermission; updateButtons()
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] allowed in DispatchQueue.main.async {
            guard let self, self.generation == permissionToken else { return }; self.phase = .idle
            guard allowed else { self.state.stringValue = "Microphone access is off. Enable GLoop in System Settings → Privacy & Security → Microphone, then try again."; self.updateButtons(); return }
            self.prepareTake()
        } }
    }
    func prepareTake() {
        guard devices.indices.contains(input.indexOfSelectedItem) else { updateButtons(); return }
        app.pausePracticePlayback(); referencePlayer?.stop(); guitarPlayer?.stop()
        let device = devices[input.indexOfSelectedItem], chart = selectedChart, source = app.smooth.buffer
        let rate = chart == nil ? app.prefs.speed : speed.doubleValue/100, pitch = chart == nil ? app.prefs.pitchShift : 0
        let a = chart == nil ? app.prefs.a : 0, b = chart?.duration ?? min(app.duration,app.prefs.b ?? app.duration)
        guard b>a, (b-a)/rate<=120 else { state.stringValue = "Choose a phrase up to two minutes long at this speed."; updateButtons(); return }
        let title = chart?.title ?? [app.selected?.song,app.selected?.title].compactMap { $0 }.joined(separator: " · ")
        let take = GuitarTake(title: title,sourcePath: chart == nil ? app.selected?.path : nil,a: a,b: b,speed: rate,pitch: pitch,inputName: device.localizedName,duration: (b-a)/rate,rawStart: 0,chart: chart)
        recordingInputID = device.uniqueID
        let token = UUID(); generation = token; phase = .renderingReference; updateButtons()
        // From here on this is the take a cancel discards, never an earlier one whose details could not be saved.
        let folder = take.folder(in: root); workingTake = take
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { () -> AVAudioPCMBuffer in
                try FileManager.default.createDirectory(at: folder,withIntermediateDirectories: true)
                let pcm: AVAudioPCMBuffer
                if let chart { pcm = chart.synthesize(speed: rate,pitch: pitch) }
                else if let source { pcm = try TakePCM.reference(source,a: a,b: b,speed: rate,pitch: pitch) }
                else { throw TakeError(message: "Wait for the video's audio to finish loading.") }
                try TakePCM.write(pcm,to: folder.appendingPathComponent("reference.wav")); return pcm
            }
            DispatchQueue.main.async { [self] in
                // Cancelled while rendering: the reference may have been written after the cancel cleaned up.
                guard self.generation == token else { Self.discardUnsaved(folder); return }
                do {
                    // Keep the selected take's buffers intact until the new take is saved.
                    _ = try result.get(); self.workingTake = take
                    self.referencePlayer = try AVAudioPlayer(contentsOf: folder.appendingPathComponent("reference.wav"))
                    self.referencePlayer?.volume = Float(self.referenceVolume.doubleValue/100); self.referencePlayer?.prepareToPlay()
                    self.videoStarted = false; self.video.pause(true)
                    if let path = take.sourcePath { self.video.open(URL(fileURLWithPath: path)); self.video.setVolume(0); self.video.seek(a); self.video.setRate(Float(rate)) }
                    self.chartView.chart = chart; self.chartView.speed = rate; self.chartView.seconds = 0; self.chartView.report = nil
                    let capture = GuitarCapture(); self.capture = capture
                    capture.onFailure = { [weak self, weak capture] error in
                        guard let self, let capture, self.capture === capture else { return }
                        self.inputLost(error.localizedDescription)
                    }
                    capture.meter = { [weak self] peak in
                        guard let self else { return }; self.lastSignal = GuitarCapture.hostNow
                        self.meter.doubleValue = Double(peak); self.meterText.stringValue = peak>0 ? String(format: "%.0f dBFS%@",20*log10(Double(peak)),peak>=0.99 ? " · clipping" : "") : "No signal"
                    }
                    self.phase = .openingInput(device.localizedName)
                    capture.start(device: device,url: folder.appendingPathComponent("raw.caf")) { result in
                        guard self.generation == token else { capture.stop { _ in }; return }
                        do {
                            self.firstSample = try result.get(); self.lastSignal = GuitarCapture.hostNow
                            guard let player = self.referencePlayer else { throw TakeError(message: "Reference playback is unavailable.") }
                            self.scheduledStart = GuitarCapture.hostNow+1
                            guard player.play(atTime: player.deviceCurrentTime+1) else { throw TakeError(message: "Reference playback could not start.") }
                            self.takeLength = take.duration; self.phase = .countIn; self.updateButtons()
                        } catch { self.capture?.stop { _ in Self.discardUnsaved(folder) }; self.capture = nil; self.workingTake = nil; self.phase = .idle; self.state.stringValue = error.localizedDescription; self.updateButtons() }
                    }
                } catch { Self.discardUnsaved(folder); self.workingTake = nil; self.phase = .idle; self.state.stringValue = error.localizedDescription; self.updateButtons() }
            }
        }
    }
    func tick() {
        guard hasWork || window?.isVisible == true else { return }
        if let limit = phase.deadline, let message = phase.stuckMessage, GuitarCapture.hostNow-phaseStarted>limit {
            // Waiting phases report themselves instead of staying in preparation without a word.
            if phase.isPreparing { cancelPreparation(message) } else if phase == .saving { abandonSave(message) }
        }
        if phase.isCapturing {
            let elapsed = GuitarCapture.hostNow-scheduledStart
            if elapsed>=0 {
                if phase == .countIn {
                    phase = .recording
                    // From here the take is worth keeping: its details go to disk now, so audio captured
                    // before a crash or force-quit can be listed again as an interrupted take.
                    if var partial = workingTake { partial.rawStart = scheduledStart-firstSample; partial.interrupted = true; try? partial.savePartial(in: root) }
                }
                if !videoStarted { videoStarted = true; if workingTake?.sourcePath != nil { video.play() } }
                chartView.seconds = min(takeLength,elapsed); chartView.needsDisplay = true
                state.stringValue = "Recording \(stamp(min(takeLength,elapsed))) / \(stamp(takeLength)) · \(workingTake?.inputName ?? "")"
            }
            if GuitarCapture.hostNow-lastSignal>2 { inputLost("The input stopped sending audio.") }
            else if elapsed>=takeLength+0.25 { finishTake(interrupted: false) }
        } else {
            // Inputs that were connected or removed during a take show up once the recorder is free again.
            if inputsChanged && !hasWork { inputsChanged = false; refreshInputs() }
            updateButtons()
        }
    }
    @objc func stopAction() {
        if phase == .recording { finishTake(interrupted: true); return }
        // Nothing of the phrase has been played yet, so there is no take to keep.
        if phase.isPreparing || phase == .countIn { cancelPreparation("Recording cancelled before the phrase started.") }
        exportTask?.cancel(); referencePlayer?.stop(); guitarPlayer?.stop(); video.pause(true); updateButtons()
    }
    /// Drop a take that never started: later callbacks for it are ignored and the input is released.
    func cancelPreparation(_ message: String) {
        generation = UUID(); referencePlayer?.stop()
        let folder = workingTake?.folder(in: root); workingTake = nil
        // Only the unstarted take's own working files.
        let discard = { if let folder { Self.discardUnsaved(folder) } }
        if let capture { capture.stop { _ in discard() } } else { discard() }
        capture = nil; phase = .idle; state.stringValue = message; updateButtons()
    }
    /// The input never confirmed it stopped. Record what is known so the window, Stop and Quit work again.
    func abandonSave(_ message: String) {
        guard phase == .saving, var take = savingTake else { return }
        take.interrupted = true; savingTake = nil; capture = nil; workingTake = nil
        let saved = (try? take.save(in: root)) != nil
        phase = .idle; if saved { reloadTakes(select: take.id) }
        state.stringValue = message; updateButtons()
    }
    /// `endedAt` is when audio last arrived, for a take that ended because the input went quiet:
    /// the silence between then and noticing it is not part of the take.
    func finishTake(interrupted: Bool, notice: String? = nil, endedAt: Double? = nil) {
        guard phase.isCapturing, var take = workingTake else { return }
        phase = .saving; referencePlayer?.stop(); video.pause(true)
        take.rawStart = scheduledStart-firstSample
        take.duration = min(take.duration,max(0.05,min(GuitarCapture.hostNow,endedAt ?? .infinity)-scheduledStart))
        take.interrupted = interrupted; savingTake = take; updateButtons()
        capture?.stop { result in
            // A save that was already abandoned at its deadline has been written as interrupted.
            guard self.phase == .saving, self.savingTake?.id == take.id else { return }
            // The take is finished either way. If its details cannot be saved below, its audio stays in the
            // Takes folder, and a later cancelled recording must not mistake that folder for its own.
            self.capture = nil; self.savingTake = nil; self.workingTake = nil
            var notice = notice
            do {
                if case .failure(let error) = result { take.interrupted = true; notice = "Partial take saved. \(error.localizedDescription)" }
                try take.save(in: self.root)
                self.phase = .idle; self.reloadTakes(select: take.id)
                self.state.stringValue = notice ?? (take.interrupted ? "Partial take saved. Automatic scoring is disabled for interrupted takes." : "Take saved. Check alignment, then compare your playing.")
            } catch { self.phase = .idle; self.state.stringValue = "Could not save take information: \(error.localizedDescription). Captured audio remains in the Takes folder." }
            self.updateButtons()
        }
    }
    func reloadTakes(select id: UUID? = nil) {
        takes = GuitarTake.load(in: root)
        // Seconds tell apart takes recorded in the same minute, which is the usual case when repeating a phrase.
        Self.fill(history,titles: takes.map { "\($0.date.formatted(date: .abbreviated,time: .standard)) · \($0.title)" },toolTips: takes.map(\.title))
        if let id, let i = takes.firstIndex(where: { $0.id == id }) { history.selectItem(at: i) }
        if !takes.isEmpty { selectTake() } else { history.addItem(withTitle: "No recordings yet") }
    }
    @objc func selectTake() {
        guard !hasWork, takes.indices.contains(history.indexOfSelectedItem) else { return }
        referencePlayer?.stop(); guitarPlayer?.stop()
        selectedTake = takes[history.indexOfSelectedItem]
        let take = selectedTake!
        takeDetails.stringValue = "\(take.title)\nRecorded phrase \(stamp(take.a,precise: true))–\(stamp(take.b,precise: true)) · \(practiceSpeed(take.speed)) · Pitch \(take.pitch) · \(take.inputName)"
        alignment.doubleValue = selectedTake!.alignmentMS; start.stringValue = "0:00.000"; end.stringValue = stamp(selectedTake!.duration,precise: true)
        loadComparison()
    }
    @objc func alignChanged() {
        guard !hasWork, var take = selectedTake, let value = Double(alignment.stringValue), value.isFinite, abs(value)<=1000 else { alignment.doubleValue = selectedTake?.alignmentMS ?? 0; return }
        take.alignmentMS = value
        do { try take.save(in: root); selectedTake = take; if let i = takes.firstIndex(where: { $0.id == take.id }) { takes[i] = take }; loadComparison() }
        catch { state.stringValue = "Alignment could not be saved: \(error.localizedDescription)" }
    }
    func loadComparison() {
        guard let take = selectedTake else { return }
        phase = .analyzing; loadedGuitar = nil; updateButtons(); analysis.stringValue = "Analyzing this take…"; noteDetails.stringValue = ""
        let root = self.root
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try TakeComparison.load(take,root: root) }
            DispatchQueue.main.async {
                self.phase = .idle
                do {
                    let loaded = try result.get(), guitar = loaded.guitar, reference = loaded.reference, report = loaded.report; self.loadedGuitar = guitar; self.loadedReference = reference
                    self.wave.chart = nil; self.wave.speed = take.speed; self.wave.seconds = 0; self.wave.report = nil
                    self.wave.reference = TakePCM.mono(reference,stride: 100); self.wave.guitar = TakePCM.mono(guitar,stride: 100); self.wave.needsDisplay = true
                    let text = report.text(interrupted: take.interrupted)
                    self.analysis.stringValue = text.summary; self.noteDetails.stringValue = text.notes
                } catch { self.analysis.stringValue = "This take could not be opened: \(error.localizedDescription). Its files have been preserved." }
                self.updateButtons()
            }
        }
    }
    @objc func playComparison() {
        guard !hasWork, let guitar = loadedGuitar, let reference = loadedReference else { return }
        app.pausePracticePlayback(); referencePlayer?.stop(); guitarPlayer?.stop()
        do {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("GLoop-preview-"+UUID().uuidString,isDirectory: true)
            try FileManager.default.createDirectory(at: folder,withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appendingPathComponent("preview.wav")
            let g = pow(2,Double(max(0,gain.indexOfSelectedItem)))
            let pcm = listen.indexOfSelectedItem == 1 ? reference : TakePCM.mix(guitar,reference: listen.indexOfSelectedItem == 2 ? reference : nil,gain: g)
            try TakePCM.write(pcm,to: url); guitarPlayer = try AVAudioPlayer(data: Data(contentsOf: url)); guitarPlayer?.play()
            state.stringValue = "Playing \(listen.titleOfSelectedItem?.lowercased() ?? "comparison")."; updateButtons()
        } catch { state.stringValue = error.localizedDescription }
    }
    @objc func exportM4A() { export(video: false) }
    @objc func exportMP4() { export(video: true) }
    func export(video: Bool) {
        guard !hasWork, let take = selectedTake else { return }
        guard let a = parseStamp(start.stringValue), let b = parseStamp(end.stringValue), a>=0, b>a+0.1, b<=take.duration+0.01 else { state.stringValue = "Enter export times inside this take, with at least 0.1 seconds between them."; return }
        let panel = NSSavePanel(); panel.allowedContentTypes = [video ? .mpeg4Movie : .mpeg4Audio]; panel.nameFieldStringValue = "GLoop take.\(video ? "mp4" : "m4a")"
        panel.beginSheetModal(for: window!) { response in
            guard response == .OK, let url = panel.url else { return }
            self.phase = .exporting; self.updateButtons()
            let root = self.root, backing = self.include.state == .on, gain = pow(2,Double(max(0,self.gain.indexOfSelectedItem)))
            self.exportTask = Task.detached(priority: .userInitiated) {
                let result: Result<Void,Error>
                do { try await TakeExport.run(take: take,root: root,to: url,video: video,includeReference: backing,gain: gain,start: a,end: b); result = .success(()) }
                catch { result = .failure(error) }
                await MainActor.run {
                    self.phase = .idle; self.exportTask = nil
                    switch result {
                    case .success: self.state.stringValue = "Export saved: \(url.lastPathComponent). Review it before uploading."; NSWorkspace.shared.activateFileViewerSelecting([url])
                    case .failure(let error): self.state.stringValue = error is CancellationError ? "Export cancelled. Your take is unchanged." : "Export failed: \(error.localizedDescription)"
                    }
                    self.updateButtons()
                }
            }
        }
    }
    @objc func revealTakes() { try? FileManager.default.createDirectory(at: root,withIntermediateDirectories: true); NSWorkspace.shared.open(root) }
    @objc func importChart() {
        guard !hasWork else { return }
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.json]; panel.beginSheetModal(for: window!) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let data = try Data(contentsOf: url); guard data.count<=1_000_000 else { throw TakeError(message: "The chart file is too large.") }
                let chart = try JSONDecoder().decode(NoteChart.self,from: data); try chart.validate(); self.customChart = chart
                if self.mode.numberOfItems>3 { self.mode.removeItem(at: 3) }; self.mode.addItem(withTitle: "Chart: "+chart.title); self.mode.selectItem(at: 3); self.modeChanged()
            } catch { self.state.stringValue = "Chart could not be opened: \(error.localizedDescription)" }
        }
    }
}

extension PlayerApp {
    @objc func showTakes() {
        if isShowingStart { startRecorder(); return }
        pausePracticePlayback()
        if takesWindow == nil { takesWindow = TakesWindow(app: self) }
        takesWindow?.window?.appearance = window.appearance
        takesWindow?.showWindow(nil); if takesWindow?.hasWork == false { takesWindow?.modeChanged() }
    }
}
