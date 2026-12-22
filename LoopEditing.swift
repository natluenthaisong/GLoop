import AppKit

extension PlayerApp {
    /// All interactive marker changes reset practice credit for the old phrase.
    /// Arrow keys keep playback in place when it still fits in the edited range.
    func applyLoop(a: Double, b: Double?, repeating: Bool, keepPosition: Bool = false) {
        let end = b ?? duration
        guard selected != nil, duration > 0 else { return }
        let wholeClip = a == 0 && b == nil
        guard wholeClip || (end <= duration && MarkerEdit.valid(start: a, end: end)) else {
            status.stringValue = "Keep A and B at least 0.15 seconds apart inside the clip."
            updateControls()
            return
        }
        let current = position()
        sampleStats()
        prefs.a = a
        prefs.b = b
        prefs.looping = repeating
        cleanProgress.reset()
        counter.reset()
        if keepPosition && current >= a && current <= end - 0.025 {
            metronome.reset()
            if smooth.ready { configureSmooth(at: current, playing: smooth.isPlaying) }
            else { prepareStats(at: current) }
        } else {
            seek(a)
        }
        updateControls()
        save()
        status.stringValue = "Loop saved from " + stamp(a, precise: true) + " to " + stamp(end, precise: true)
    }

    func nudgeMarker(_ control: NSControl, by delta: Double) {
        let isA = control === aField
        let old = isA ? prefs.a : (prefs.b ?? duration)
        let value = MarkerEdit.nudged(parseStamp(control.stringValue) ?? old, by: delta, duration: duration)
        guard value != old else { updateControls(); return }
        applyLoop(a: isA ? value : prefs.a, b: isA ? prefs.b : value, repeating: prefs.looping, keepPosition: true)
    }

    @objc func setA() { applyLoop(a: position(), b: prefs.b, repeating: prefs.looping) }
    @objc func setB() { applyLoop(a: prefs.a, b: min(duration, position()), repeating: true) }
    @objc func clearMarkers() { applyLoop(a: 0, b: nil, repeating: prefs.looping) }

    @objc func markersEdited() {
        switch MarkerEdit.read(a: aField.stringValue, b: bField.stringValue, a: prefs.a, b: prefs.b, duration: duration) {
        case .invalid:
            status.stringValue = "Use m:ss.mmm and keep the markers at least 0.15 seconds apart inside the clip."
            updateControls()
        case .unchanged: break
        case .changed(let a, let b): applyLoop(a: a, b: b, repeating: true)
        }
    }

    private func resetRepeatCount() {
        counter.reset()
        if smooth.ready { configureSmooth(at: position(), playing: smooth.isPlaying) }
        else { prepareStats(at: position()) }
        updateProgress()
        save()
    }

    @objc func loopChanged() {
        cleanProgress.reset()
        prefs.looping = loopCheck.state == .on
        resetRepeatCount()
        updateWaveform()
        updateCleanProgressUI()
    }

    @objc func repeatChanged() {
        guard let item = repeatMenu.selectedItem else { return }
        prefs.target = item.tag
        resetRepeatCount()
    }
}
