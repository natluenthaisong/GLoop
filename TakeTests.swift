import Foundation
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
    print("Take tests passed: chart pitches/timing, wrong notes, silence, latency correction, speed/pitch rendering, persistence, audio and MP4 exports, overwrite protection, failed and cancelled exports, failed saves and unreadable takes without data loss.")
}
