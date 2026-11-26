import Foundation
import AppKit
import AVFoundation

/// Optimized builds trap on `precondition` without printing why; a test must say what failed.
private func require(_ condition: Bool, _ message: String) {
    if !condition { fputs("FAIL: \(message)\n",stderr); exit(1) }
}

func takeTests() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("GLoop-take-tests-"+UUID().uuidString,isDirectory: true)
    try FileManager.default.createDirectory(at: root,withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let interleaved = AVAudioFormat(commonFormat: .pcmFormatFloat32,sampleRate: 48000,channels: 2,interleaved: true)!
    let usb = AVAudioPCMBuffer(pcmFormat: interleaved,frameCapacity: 128)!
    usb.frameLength = 128
    for i in 0..<128 { usb.floatChannelData![0][i*2] = 0.25; usb.floatChannelData![0][i*2+1] = -0.5 }
    var converter: AVAudioConverter?
    let canonical = try TakePCM.captureBuffer(usb,target: TakePCM.format,converter: &converter)
    require(canonical.frameLength == 128 && canonical.floatChannelData![0][127] == 0.25 && canonical.floatChannelData![1][127] == -0.5,"USB channel conversion must preserve every frame and channel")
    let chart = NoteChart.stringChanges; try chart.validate(); try NoteChart.picking.validate()
    let reference = chart.synthesize(speed: 1,pitch: 0)
    var take = GuitarTake(title: "Synthetic validation",sourcePath: nil,a: 0,b: chart.duration,speed: 1,pitch: 0,inputName: "Generated fixture",duration: chart.duration,rawStart: 0,chart: chart)
    let report = TakeAnalysis.analyze(reference,reference: reference,take: take)
    print("Synthetic chart: \(report.summary)")
    require(report.notes.count==chart.notes.count && report.notes.allSatisfy(\.correctPitch),"Reference pitches should match every chart note")
    require(report.notes.filter(\.onTime).count>=chart.notes.count-1,"Reference attacks should land within the timing window")
    let wrong = chart.synthesize(speed: 1,pitch: 2)
    let wrongReport = TakeAnalysis.analyze(wrong,reference: reference,take: take)
    require(wrongReport.notes.allSatisfy { !$0.correctPitch },"Wrong notes must not earn pitch credit")
    let silence = TakePCM.empty(seconds: chart.duration)
    let silent = TakeAnalysis.analyze(silence,reference: reference,take: take)
    require(silent.notes.allSatisfy { $0.silent && !$0.correctPitch && !$0.onTime },"Silence cannot pass")
    let shifted = TakePCM.crop(reference,start: -0.18,duration: chart.duration+0.18)
    let lateReport = TakeAnalysis.analyze(shifted,reference: reference,take: take)
    require(lateReport.notes.filter(\.onTime).isEmpty,"A take delayed by 180 ms must not earn timing credit")
    let corrected = TakePCM.crop(shifted,start: 0.18,duration: chart.duration)
    require(TakePCM.mono(reference)==TakePCM.mono(corrected),"Latency correction must retain exact aligned samples")
    let slowed = try TakePCM.reference(reference,a: 0,b: chart.duration,speed: 0.65,pitch: -1)
    require(abs(Double(slowed.frameLength)/48000-chart.duration/0.65)<0.0001,"Slowed reference must have the scaled length")
    let probe = TakePCM.mono(TakePCM.crop(slowed,start: 1.65,duration: 0.12),stride: 4)
    if let pitch = TakeAnalysis.pitch(probe,rate: 12000) { require(abs(pitch-39)<0.6,"Pitch shift must be independent of speed") }
    else { require(false,"Slowed pitch should be detectable") }
    var invalid = chart; invalid.notes[1].time = 0
    do { try invalid.validate(); require(false,"Overlapping charts must be rejected") } catch {}
    let folder = take.folder(in: root); try FileManager.default.createDirectory(at: folder,withIntermediateDirectories: true)
    try TakePCM.write(reference,to: folder.appendingPathComponent("reference.wav")); try TakePCM.write(reference,to: folder.appendingPathComponent("raw.caf")); try take.save(in: root)
    require(GuitarTake.load(in: root).first?.id==take.id,"A saved take must load again")
    take.alignmentMS = 180; try take.save(in: root); require(GuitarTake.load(in: root).first?.alignmentMS==180,"Alignment must persist")
    take.alignmentMS = 0; try take.save(in: root)
    let audio = root.appendingPathComponent("share.m4a"), video = root.appendingPathComponent("share.mp4")
    try await TakeExport.run(take: take,root: root,to: audio,video: false,includeReference: false,gain: 2,start: 1,end: 3)
    try await TakeExport.run(take: take,root: root,to: video,video: true,includeReference: true,gain: 2,start: 1,end: 3)
    let asset = AVURLAsset(url: video)
    let duration = try await asset.load(.duration).seconds
    let videoTracks = try await asset.loadTracks(withMediaType: .video), audioTracks = try await asset.loadTracks(withMediaType: .audio)
    require(abs(duration-2)<0.1 && videoTracks.count==1 && audioTracks.count==1,"MP4 must contain audio and video for the selected trim")
    let decoded = try TakePCM.read(audio); require(decoded.frameLength>90000 && TakePCM.mono(decoded).contains { abs($0)>0.01 },"Exported audio must contain the trimmed take")
    do { try await TakeExport.run(take: take,root: root,to: audio,video: false,includeReference: false,gain: 1,start: 1,end: 3); require(false,"Existing exports must not be overwritten") } catch {}
    // Failed or cancelled exports and failed saves must leave the recording exactly as it was.
    func contents() throws -> [String: Data] {
        Dictionary(uniqueKeysWithValues: try FileManager.default.contentsOfDirectory(atPath: folder.path).map { ($0,try Data(contentsOf: folder.appendingPathComponent($0))) })
    }
    let original = try contents()
    require(Set(original.keys) == ["raw.caf","reference.wav","take.json"],"A take folder holds the raw capture, the reference and its details")
    let missing = root.appendingPathComponent("no-such-folder/share.m4a")
    do { try await TakeExport.run(take: take,root: root,to: missing,video: false,includeReference: false,gain: 1,start: 1,end: 3); require(false,"Exporting into a missing folder must fail") } catch {}
    require(!FileManager.default.fileExists(atPath: missing.path),"A failed export must not leave a file")
    let cancelled = root.appendingPathComponent("cancelled.mp4")
    let export = Task { try await TakeExport.run(take: take,root: root,to: cancelled,video: true,includeReference: true,gain: 1,start: 0,end: 5) }
    try await Task.sleep(nanoseconds: 60_000_000)
    export.cancel()
    do { try await export.value; require(false,"A cancelled export must not report success") } catch {}
    require(!FileManager.default.fileExists(atPath: cancelled.path),"A cancelled export must not leave a file")
    require(try FileManager.default.contentsOfDirectory(atPath: root.path).allSatisfy { !$0.hasPrefix(".gloop-") },"A cancelled export must not leave a staging file")
    do { try await TakeExport.run(take: take,root: root,to: root.appendingPathComponent("bad-range.m4a"),video: false,includeReference: false,gain: 1,start: 3,end: 1); require(false,"A reversed export range must be refused") } catch {}
    try FileManager.default.setAttributes([.posixPermissions: 0o555],ofItemAtPath: folder.path)
    var edited = take; edited.alignmentMS = 250
    do { try edited.save(in: root); require(false,"Saving into a read-only take folder must fail") } catch {}
    try FileManager.default.setAttributes([.posixPermissions: 0o755],ofItemAtPath: folder.path)
    require(try contents() == original,"Failed exports and a failed save must leave every take file byte-identical")
    require(GuitarTake.load(in: root).first?.alignmentMS == 0,"A failed save must keep the previous take details")
    // A take whose details are unreadable is skipped, never deleted.
    let damaged = root.appendingPathComponent(UUID().uuidString,isDirectory: true)
    try FileManager.default.createDirectory(at: damaged,withIntermediateDirectories: true)
    try Data("{ not json".utf8).write(to: damaged.appendingPathComponent("take.json")); try Data([1,2,3]).write(to: damaged.appendingPathComponent("raw.caf"))
    require(GuitarTake.load(in: root).map(\.id) == [take.id] && FileManager.default.fileExists(atPath: damaged.appendingPathComponent("raw.caf").path),"An unreadable take is left on disk and out of the list")
    try FileManager.default.removeItem(at: damaged)
    if let path = ProcessInfo.processInfo.environment["GLOOP_TAKE_TEST_OUTPUT"] {
        let destination = URL(fileURLWithPath: path,isDirectory: true)
        try FileManager.default.createDirectory(at: destination.appendingPathComponent("Takes"),withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: folder,to: destination.appendingPathComponent("Takes").appendingPathComponent(take.id.uuidString))
        try FileManager.default.copyItem(at: video,to: destination.appendingPathComponent("export.mp4"))
        try FileManager.default.copyItem(at: audio,to: destination.appendingPathComponent("export.m4a"))
    }
    let analysis = takeAnalysisCoreChecks()
    for failure in analysis.failures { print("FAIL: \(failure)") }
    require(analysis.failures.isEmpty,"Take analysis checks failed")
    print("Take analysis checks: \(analysis.passed) passed")
    // Two takes of one phrase in the same minute used to share a menu title; the menu then lost a row.
    await MainActor.run {
        let popup = NSPopUpButton()
        TakesWindow.fill(popup,titles: ["16 Nov 2026 at 9:41 · Intro","16 Nov 2026 at 9:41 · Intro","16 Nov 2026 at 9:40 · Intro"],toolTips: ["Intro","Intro","Intro"])
        require(popup.numberOfItems == 3 && popup.indexOfSelectedItem == 0,"Every take keeps its own row in the saved-takes menu")
        popup.removeAllItems(); for title in ["Same","Same","Other"] { popup.addItem(withTitle: title) }
        require(popup.numberOfItems == 2,"The menu behaviour this guards against has changed; revisit TakesWindow.fill")
    }
    // A capture that ran past two minutes (its stop was delayed) must still open.
    let long = root.appendingPathComponent("long.caf")
    try TakePCM.write(TakePCM.empty(seconds: 150),to: long)
    let longRead = try TakePCM.read(long)
    require(abs(Double(longRead.frameLength)/48000-140) < 0.1,"A capture longer than a take can use is read up to the usable length")
    // Working files of a take that never started are removed; a saved take's folder never is.
    var abandoned = take; abandoned.id = UUID()
    let abandonedFolder = abandoned.folder(in: root)
    try FileManager.default.createDirectory(at: abandonedFolder,withIntermediateDirectories: true)
    try TakePCM.write(TakePCM.empty(seconds: 0.1),to: abandonedFolder.appendingPathComponent("reference.wav"))
    TakesWindow.discardUnsaved(abandonedFolder)
    require(!FileManager.default.fileExists(atPath: abandonedFolder.path),"An unstarted take leaves no folder behind")
    try FileManager.default.createDirectory(at: abandonedFolder,withIntermediateDirectories: true)
    try TakePCM.write(TakePCM.empty(seconds: 0.1),to: abandonedFolder.appendingPathComponent("raw.caf")); try abandoned.save(in: root)
    TakesWindow.discardUnsaved(abandonedFolder)
    require(FileManager.default.fileExists(atPath: abandonedFolder.appendingPathComponent("raw.caf").path) && FileManager.default.fileExists(atPath: abandonedFolder.appendingPathComponent("take.json").path),"A saved take is never discarded")
    try FileManager.default.removeItem(at: abandonedFolder)
    // A recording cut off by GLoop closing: its details were written when the phrase started, its audio is on disk.
    func bytes(_ folder: URL) -> [Data?] { ["raw.caf","reference.wav"].map { try? Data(contentsOf: folder.appendingPathComponent($0)) } }
    func cutOff(planned: Double, rawStart: Double, captured: Double) throws -> GuitarTake {
        var cut = take; cut.id = UUID(); cut.duration = planned; cut.rawStart = rawStart; cut.interrupted = true
        let folder = cut.folder(in: root)
        try FileManager.default.createDirectory(at: folder,withIntermediateDirectories: true)
        try TakePCM.write(TakePCM.empty(seconds: captured),to: folder.appendingPathComponent("raw.caf"))
        try TakePCM.write(TakePCM.empty(seconds: planned),to: folder.appendingPathComponent("reference.wav"))
        try cut.savePartial(in: root)
        return cut
    }
    let listedBefore = GuitarTake.load(in: root).count
    let playedPart = try cutOff(planned: 5,rawStart: 0.5,captured: 2), neverStarted = try cutOff(planned: 5,rawStart: 0.5,captured: 0.52)
    let playedBytes = bytes(playedPart.folder(in: root)), unstartedBytes = bytes(neverStarted.folder(in: root))
    require(GuitarTake.load(in: root).count == listedBefore,"A recording in progress is not listed as a take")
    require(GuitarTake.recoverInterrupted(in: root) == 1,"Only the recording that reached into the phrase is recovered")
    let recoveredTake = GuitarTake.load(in: root).first { $0.id == playedPart.id }
    require(recoveredTake?.interrupted == true && abs((recoveredTake?.duration ?? 0)-1.5) < 0.001 && recoveredTake?.rawStart == 0.5,"A recovered take is interrupted and as long as the audio that was captured")
    require(!FileManager.default.fileExists(atPath: playedPart.folder(in: root).appendingPathComponent(GuitarTake.partialName).path),"Recovery happens once")
    require(bytes(playedPart.folder(in: root)) == playedBytes && bytes(neverStarted.folder(in: root)) == unstartedBytes,"Recovery only reads the audio")
    require(!GuitarTake.load(in: root).contains { $0.id == neverStarted.id } && FileManager.default.fileExists(atPath: neverStarted.folder(in: root).appendingPathComponent("raw.caf").path),"Audio that never reached the phrase is left alone and not listed")
    require((try? TakeComparison.load(recoveredTake!,root: root)) != nil,"A recovered take opens for listening")
    require(GuitarTake.recoverInterrupted(in: root) == 0,"Nothing is recovered twice")
    // A normal save clears the in-progress details, so a finished take is never recovered over.
    var finished = try cutOff(planned: 3,rawStart: 0.5,captured: 4); finished.interrupted = false; finished.alignmentMS = 40
    try finished.save(in: root)
    require(!FileManager.default.fileExists(atPath: finished.folder(in: root).appendingPathComponent(GuitarTake.partialName).path) && GuitarTake.recoverInterrupted(in: root) == 0,"Saving a take removes its in-progress details")
    let kept = GuitarTake.load(in: root).first { $0.id == finished.id }
    require(kept?.interrupted == false && kept?.alignmentMS == 40 && kept?.duration == 3,"A saved take keeps its own details")
    for folder in [playedPart,neverStarted,finished].map({ $0.folder(in: root) }) { try FileManager.default.removeItem(at: folder) }
    print("Take tests passed: chart pitches/timing, wrong notes, silence, latency correction, speed/pitch rendering, persistence, audio and MP4 exports, overwrite protection, failed and cancelled exports, failed saves and unreadable takes without data loss.; takes kept apart in the menu, over-long captures, unstarted takes discarded, and a recording cut off by GLoop closing recovered as an interrupted take")
}
