import AppKit

extension PlayerApp {
    func updateCleanProgressUI() {
        let clean = prefs.cleanProgression == true
        progressionMenu.selectItem(at: clean ? 2 : prefs.autoIncrease == true ? 1 : 0)
        speedStep.isHidden = clean || prefs.autoIncrease != true
        cleanPracticeControls?.isHidden = !clean
        if !prefs.looping { cleanProgressLabel.stringValue = "Enable Repeat to build up speed." }
        else if prefs.speed >= 1 { cleanProgressLabel.stringValue = "At full speed. Clean marks still save to stats." }
        else if cleanProgress.pending {
            cleanProgressLabel.stringValue = "5 / 5 clean · \(Int((prefs.speed*100+1).rounded()))% next loop\nUndo cancels the increase."
        } else {
            cleanProgressLabel.stringValue = "\(cleanProgress.count) / 5 clean plays · +1% at five\nMark each finished loop with C."
        }
    }
    @objc func progressionChanged() {
        prefs.cleanProgression = progressionMenu.indexOfSelectedItem == 2
        prefs.autoIncrease = progressionMenu.indexOfSelectedItem == 1
        cleanProgress.reset(); stats.invalidateCurrentLoop(); updateCleanProgressUI(); save()
        status.stringValue = prefs.cleanProgression == true ? "Mark five completed loops with Played cleanly (C). Speed increases on the next loop." : prefs.autoIncrease == true ? "Speed increases every loop, up to 100%." : "Speed changes manually."
    }
    @objc func resetCleanCount() {
        cleanProgress.reset(); stats.invalidateCurrentLoop(); updateCleanProgressUI()
        status.stringValue = "Clean count reset. Practice stats are unchanged."
    }
    @objc func easePracticeSpeed() {
        setSpeed((prefs.speed*100-5).rounded()/100)
        status.stringValue = "Speed reduced. Start again with five clean plays."
    }
    func advancePracticeSpeed(allowEveryLoop: Bool = true) {
        guard practiceCheck == nil else { return }
        if let next = cleanProgress.takeIncrease(settings: prefs) { setSpeed(next,automatic: true) }
        else if allowEveryLoop, prefs.cleanProgression != true, prefs.autoIncrease == true {
            setSpeed(prefs.nextLoopSpeed,automatic: true)
        }
        updateCleanProgressUI()
    }
}
