import Foundation
import AVFoundation

/// Generated guitar-like audio with known attack times and pitches.
/// It models one string: a new pick stops the previous note, as a real pick does.
struct TakeFixture {
    struct Pluck {
        var time: Double
        var midi: Double
        /// Seconds the note rings if nothing re-picks the string.
        var ring: Double
    }
    var plucks: [Pluck]
    var seconds: Double
    /// e-fold time of the string's decay. Long values keep notes ringing into the next pick.
    var decay = 1.2
    var level: Float = 0.25
    /// Amp-style saturation. Higher values flatten the level so a pick barely changes loudness.
    var drive: Float = 0
    /// RMS of 100 Hz-harmonic mains hum, also present in the pre-roll.
    var hum: Float = 0
    var noise: Float = 0
    var gain: Float = 1
    var preRoll = 0.0

    private struct Random {
        var state: UInt64
        mutating func next() -> Float {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Float(state >> 40)/Float(1 << 24)*2-1
        }
    }
    static func chart(_ chart: NoteChart, speed: Double, shift: (Int) -> Double = { _ in 0 }, midi: (Int,Int) -> Double = { _,expected in Double(expected) }, ring: Double? = nil) -> [Pluck] {
        chart.notes.enumerated().map { index,note in
            Pluck(time: note.time/speed+shift(index),midi: midi(index,chart.tuning[note.string]+note.fret),ring: ring ?? note.duration/speed)
        }
    }
    /// Returns the take as the analyzer sees it, plus the audio captured before the phrase started.
    func render() -> (take: AVAudioPCMBuffer, preRoll: AVAudioPCMBuffer?) {
        let rate = TakePCM.rate, lead = Int(preRoll*rate), total = lead+Int(seconds*rate)
        var guitar = [Float](repeating: 0,count: total), random = Random(state: 0x5EED)
        let ordered = plucks.sorted { $0.time<$1.time }
        for (index,pluck) in ordered.enumerated() {
            let start = lead+Int(pluck.time*rate)
            let nextPick = index+1<ordered.count ? ordered[index+1].time-0.008 : .infinity
            let length = Int(min(pluck.ring,nextPick-pluck.time)*rate), release = Int(0.008*rate)
            let hz = 440*pow(2,(pluck.midi-69)/12)
            let phases = (0..<6).map { _ in Double(random.next()) * .pi }
            for i in 0..<max(0,length) where start+i>=0 && start+i<total {
                let t = Double(i)/rate
                var sample = 0.0
                for h in 1...6 { sample += sin(2 * .pi*hz*Double(h)*t+phases[h-1])/Double(h)*exp(-t/decay*sqrt(Double(h))) }
                let envelope = min(1,t/0.003)*min(1,Double(length-i)/Double(release))
                var value = Float(sample*envelope)*level
                if i<Int(0.004*rate) { value += random.next()*level*0.5*Float(1-Double(i)/(0.004*rate)) }
                guitar[start+i] += value
            }
        }
        if drive>0 { for i in 0..<total { guitar[i] = tanh(drive*guitar[i])/tanh(drive)*level } }
        let partials: [Float] = [0.5,0.3,1,0.8,0.55,0.2,0.25], norm = sqrt(partials.reduce(0) { $0+$1*$1 }/2)
        for i in 0..<total {
            var value = guitar[i]
            if hum>0 { let t = Double(i)/rate; for (h,a) in partials.enumerated() { value += hum/norm*a*Float(sin(2 * .pi*100*Double(h+1)*t+Double(h))) } }
            if noise>0 { value += random.next()*noise*sqrt(3) }
            guitar[i] = max(-1,min(1,value*gain))
        }
        func buffer(_ range: Range<Int>) -> AVAudioPCMBuffer {
            let pcm = TakePCM.empty(seconds: Double(range.count)/rate)
            for c in 0..<2 { for (i,source) in range.enumerated() where i<Int(pcm.frameLength) { pcm.floatChannelData![c][i] = guitar[source] } }
            return pcm
        }
        return (buffer(lead..<total),lead>0 ? buffer(0..<lead) : nil)
    }
}

struct TakeCheck {
    var failures: [String] = []
    var passed = 0
    mutating func expect(_ condition: Bool, _ message: @autoclosure () -> String) {
        if condition { passed += 1 } else { failures.append(message()) }
    }
}

/// Attack, pitch and timing checks against audio whose true timing is known.
/// These use only report fields a listener can verify: which note, how late, what pitch.
func takeAnalysisCoreChecks() -> TakeCheck {
    var check = TakeCheck()
    func run(_ name: String, chart: NoteChart, speed: Double, fixture: TakeFixture) -> TakeReport {
        let audio = fixture.render()
        let take = GuitarTake(title: name,sourcePath: nil,a: 0,b: chart.duration,speed: speed,pitch: 0,inputName: "Generated fixture",duration: chart.duration/speed,rawStart: fixture.preRoll,chart: chart)
        return TakeAnalysis.analyze(audio.take,noise: audio.preRoll,reference: chart.synthesize(speed: speed,pitch: 0),take: take)
    }
    func offsets(_ report: TakeReport) -> String { report.notes.map { $0.offset.map { String(format: "%+.0f",$0*1000) } ?? "–" }.joined(separator: " ") }
    let picking = NoteChart.picking, strings = NoteChart.stringChanges

    for speed in [1.0,0.65] {
        let report = run("ringing low E",chart: picking,speed: speed,fixture: TakeFixture(plucks: TakeFixture.chart(picking,speed: speed,ring: 3),seconds: picking.duration/speed))
        check.expect(report.notes.allSatisfy { $0.offset.map { abs($0)<=0.02 } ?? false },"Ringing repeated low E at \(Int(speed*100))%: every re-pick should be found within 20 ms [\(offsets(report))]")
        check.expect(report.notes.allSatisfy(\.correctPitch),"Ringing repeated low E at \(Int(speed*100))%: every pitch should be correct")
    }

    let humFixture = TakeFixture(plucks: TakeFixture.chart(picking,speed: 0.65,ring: 3),seconds: picking.duration/0.65,drive: 6,hum: 0.045,preRoll: 1)
    let hummed = run("driven low E over hum",chart: picking,speed: 0.65,fixture: humFixture)
    check.expect(hummed.notes.filter { $0.offset.map { abs($0)<=0.025 } ?? false }.count>=22,"Driven low E over −27 dBFS hum: at least 22 of 24 re-picks should be found within 25 ms [\(offsets(hummed))]")
    check.expect(hummed.notes.filter(\.correctPitch).count>=22,"Driven low E over hum: at least 22 of 24 pitches should be correct, got \(hummed.notes.filter(\.correctPitch).count)")
    check.expect(!hummed.notes.contains { !$0.correctPitch && !$0.uncertain && !$0.silent },"Driven low E over hum: no correct note may be called a wrong pitch")

    let truth: [Int: Double] = [2: 0.12,6: -0.10,9: 0.06]
    let shifted = run("known early and late notes",chart: strings,speed: 1,fixture: TakeFixture(plucks: TakeFixture.chart(strings,speed: 1,shift: { truth[$0] ?? 0 }),seconds: strings.duration))
    for (index,note) in shifted.notes.enumerated() {
        let expected = truth[index] ?? 0
        check.expect(note.offset.map { abs($0-expected)<=0.015 } ?? false,"Note \(index+1) played \(Int(expected*1000)) ms off should measure within 15 ms, got \(note.offset.map { String(Int($0*1000)) } ?? "no attack")")
    }
    check.expect(!shifted.notes[2].onTime && !shifted.notes[6].onTime && shifted.notes[9].onTime && shifted.notes[0].onTime,"120 ms late and 100 ms early are outside the window; 60 ms late and exact are inside")

    let latent = run("every note 150 ms late",chart: strings,speed: 1,fixture: TakeFixture(plucks: TakeFixture.chart(strings,speed: 1,shift: { _ in 0.15 }),seconds: strings.duration+0.2))
    check.expect(latent.notes.allSatisfy { $0.offset.map { abs($0-0.15)<=0.015 } ?? false },"A fixed 150 ms delay must be reported as measured, not shifted away [\(offsets(latent))]")
    check.expect(latent.notes.allSatisfy { !$0.onTime },"A fixed 150 ms delay must not earn timing credit")

    let wrongAt: Set<Int> = [1,4]
    let wrong = run("two wrong pitches",chart: strings,speed: 1,fixture: TakeFixture(plucks: TakeFixture.chart(strings,speed: 1,midi: { wrongAt.contains($0) ? Double($1+2) : Double($1) }),seconds: strings.duration))
    for (index,note) in wrong.notes.enumerated() {
        check.expect(note.correctPitch != wrongAt.contains(index) && !note.uncertain,"Note \(index+1) should be \(wrongAt.contains(index) ? "wrong" : "correct") pitch, heard \(note.heardMIDI.map { String(format: "%.1f",$0) } ?? "nothing")")
    }

    let silent = run("silence",chart: strings,speed: 1,fixture: TakeFixture(plucks: [],seconds: strings.duration))
    check.expect(silent.notes.allSatisfy { $0.silent && !$0.correctPitch && !$0.onTime },"Silence: every note is missed")

    let noisy = run("noise only",chart: strings,speed: 1,fixture: TakeFixture(plucks: [],seconds: strings.duration,noise: 0.1,preRoll: 0))
    check.expect(noisy.notes.allSatisfy { !$0.correctPitch && !$0.onTime },"Noise without playing: no pitch or timing credit")
    check.expect(!noisy.summary.contains("Timing 0 /"),"Noise without playing: timing must be reported as not assessable, not as zero")

    let humOnly = run("hum only",chart: strings,speed: 1,fixture: TakeFixture(plucks: [],seconds: strings.duration,hum: 0.045,preRoll: 1))
    check.expect(humOnly.notes.allSatisfy { !$0.correctPitch && !$0.onTime && $0.offset == nil },"Hum without playing: no attacks, no credit [\(offsets(humOnly))]")

    let clipped = run("clipped input",chart: picking,speed: 1,fixture: TakeFixture(plucks: TakeFixture.chart(picking,speed: 1,ring: 3),seconds: picking.duration,gain: 8))
    check.expect(clipped.clipped,"Clipped input must be flagged")
    check.expect(clipped.notes.filter { $0.offset.map { abs($0)<=0.025 } ?? false }.count>=22,"Clipped input: attacks should still be found [\(offsets(clipped))]")

    var legato = TakeFixture.chart(strings,speed: 1,ring: 0.35)
    legato[4].ring = 0.9; legato.remove(at: 5)
    let held = run("held note with no re-pick",chart: strings,speed: 1,fixture: TakeFixture(plucks: legato,seconds: strings.duration))
    check.expect(held.notes[5].offset == nil,"A note with no new pick has no attack to time, got \(held.notes[5].offset.map { String(Int($0*1000)) } ?? "none") ms")
    check.expect(held.notes.enumerated().allSatisfy { $0.offset == 5 || ($0.element.offset.map { abs($0)<=0.02 } ?? false) },"The notes around a held note keep their own attacks [\(offsets(held))]")

    let tone = strings.synthesize(speed: 1,pitch: 0)
    let delayedTake = GuitarTake(title: "delayed tones",sourcePath: nil,a: 0,b: strings.duration,speed: 1,pitch: 0,inputName: "Generated fixture",duration: strings.duration,rawStart: 0,chart: strings)
    let delayed = TakeAnalysis.analyze(TakePCM.crop(tone,start: -0.18,duration: strings.duration+0.18),reference: tone,take: delayedTake)
    check.expect(delayed.notes.allSatisfy { $0.offset.map { abs($0-0.18)<=0.015 } ?? false },"Soft-attack tones delayed 180 ms should all measure 180 ms late [\(offsets(delayed))]")

    // On a fast even pulse a delay can exceed half the note spacing. It must still read as late, never as early or on time.
    for delay in [0.10,0.13,0.18,0.25] {
        let late = run("fast pulse \(Int(delay*1000)) ms late",chart: picking,speed: 1,fixture: TakeFixture(plucks: TakeFixture.chart(picking,speed: 1,shift: { _ in delay },ring: 3),seconds: picking.duration+0.3))
        check.expect(late.notes.allSatisfy { $0.offset.map { abs($0-delay)<=0.02 } ?? false } && late.notes.allSatisfy { !$0.onTime } && late.summary.contains("late") && !late.summary.contains("early"),"A fast pulse delayed \(Int(delay*1000)) ms must measure as that delay on every note [\(offsets(late))] \(late.summary.prefix(160))")
    }
    let onTimeFast = run("fast pulse on time",chart: picking,speed: 1,fixture: TakeFixture(plucks: TakeFixture.chart(picking,speed: 1,ring: 3),seconds: picking.duration))
    check.expect(onTimeFast.notes.allSatisfy(\.onTime),"An on-time fast pulse is not mistaken for a delayed one")
    check.expect(TakeDSP.commonDelay(times: [1,2,3,4],attacks: [1.01,2.2,2.9,4.05]) == 0,"Scattered timing has no common delay")

    // Pitch lines count missed and unmeasurable notes apart from wrong ones.
    check.expect(silent.summary.contains("Pitch: nothing was played") && !silent.summary.contains("0 /"),"Silence shows no zero score: \(silent.summary)")
    let half = run("stopped halfway",chart: strings,speed: 1,fixture: TakeFixture(plucks: Array(TakeFixture.chart(strings,speed: 1).prefix(6)),seconds: strings.duration))
    check.expect(half.summary.contains("Pitch 6 / 6 correct · 6 of 12 notes were not played") && half.summary.contains("Timing 6 / 6"),"Stopping halfway grades the played half and names the rest: \(half.summary)")
    let high = NoteChart(title: "high frets",notes: [22,23,24].enumerated().map { ChartNote(time: 1+Double($0.offset)*0.5,duration: 0.35,string: 0,fret: $0.element) })
    let highReport = run("above the detector's range",chart: high,speed: 1,fixture: TakeFixture(plucks: TakeFixture.chart(high,speed: 1),seconds: high.duration))
    check.expect(highReport.notes.allSatisfy { $0.heardMIDI == nil && !$0.correctPitch && $0.label.contains("Pitch unclear") },"Notes above 1 kHz are left ungraded, not called wrong: \(highReport.notes.map(\.label))")
    let pair = NoteChart(title: "two notes",notes: [ChartNote(time: 1,duration: 0.35,string: 5,fret: 0),ChartNote(time: 1.5,duration: 0.35,string: 5,fret: 3)])
    check.expect(run("two notes",chart: pair,speed: 1,fixture: TakeFixture(plucks: TakeFixture.chart(pair,speed: 1),seconds: pair.duration)).summary.contains("Timing 2 / 2"),"A two-note chart with both attacks found is graded")

    // What the report tells the player.
    check.expect(latent.summary.contains("consistently about 1") && latent.summary.contains("Nothing was shifted"),"A fixed delay is described as a constant offset that could be latency: \(latent.summary)")
    check.expect(!shifted.summary.contains("consistently") && !shifted.summary.contains("gaps between"),"Three scattered timing errors are neither a constant offset nor a tempo difference")
    let rushed = run("played 12% fast",chart: picking,speed: 1,fixture: TakeFixture(plucks: TakeFixture.chart(picking,speed: 1,shift: { -0.03*Double($0) },ring: 3),seconds: picking.duration))
    check.expect(rushed.spacingRatio.map { abs($0-0.88)<=0.03 } ?? false,"Notes played 12% closer together should measure a spacing ratio near 0.88, got \(rushed.spacingRatio.map { String(format: "%.2f",$0) } ?? "none")")
    check.expect(rushed.summary.contains("shorter than the chart") && rushed.summary.contains("Device latency cannot cause that"),"Rushing is reported as a spacing difference, which latency cannot explain")
    check.expect(latent.spacingRatio.map { abs($0-1)<0.02 } ?? false,"A fixed delay leaves the spacing ratio at 1")
    check.expect(held.timed.count == strings.notes.count-1 && held.summary.contains("1 of 12 notes had no clear attack and are not graded"),"A held note is left out of the timing grade, not counted late: \(held.summary)")
    check.expect(noisy.summary.contains("not enough evidence to grade") || noisy.summary.contains("not assessable"),"Noise without playing explains why nothing is graded: \(noisy.summary)")
    check.expect(silent.summary.contains("nothing was played"),"Silence is reported as nothing played: \(silent.summary)")
    check.expect(hummed.backgroundDB.map { abs($0 - -27)<=1.5 } ?? false && hummed.summary.contains("removed for analysis"),"Measured hum level is reported: \(hummed.backgroundDB ?? 0)")
    let interrupted = hummed.text(interrupted: true)
    check.expect(interrupted.notes.isEmpty && !interrupted.summary.contains("Timing") && !interrupted.summary.contains("Pitch"),"An interrupted take shows no scores")

    // Playing that starts before the phrase leaves no clean stretch to measure hum from.
    var early = humFixture; early.plucks.insert(TakeFixture.Pluck(time: -0.6,midi: 40,ring: 0.5),at: 0)
    let unsteady = run("playing during the pre-roll",chart: picking,speed: 0.65,fixture: early)
    check.expect(unsteady.backgroundDB == nil && unsteady.summary.contains("could not be measured"),"Playing in the pre-roll must not be mistaken for background: \(unsteady.summary)")

    // Capture format handling.
    func converts(rate: Double, channels: AVAudioChannelCount, interleaved: Bool) -> Bool {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32,sampleRate: rate,channels: channels,interleaved: interleaved), let buffer = AVAudioPCMBuffer(pcmFormat: format,frameCapacity: 64) else { return false }
        buffer.frameLength = 64
        var converter: AVAudioConverter?
        return (try? TakePCM.captureBuffer(buffer,target: TakePCM.format,converter: &converter))?.frameLength == 64
    }
    check.expect(converts(rate: 48000,channels: 2,interleaved: true) && converts(rate: 48000,channels: 2,interleaved: false),"Stereo 48 kHz input is accepted in either channel layout")
    check.expect(!converts(rate: 44100,channels: 2,interleaved: false) && !converts(rate: 48000,channels: 1,interleaved: false) && !converts(rate: 96000,channels: 2,interleaved: true),"Other sample rates and channel counts are refused, never silently resampled")
    return check
}

/// How results degrade as steady hum approaches the playing level. Printed by `--take-analysis-sweep`;
/// the level below which reports stop grading comes from this table.
func takeAnalysisNoiseSweep() {
    let chart = NoteChart.picking, speed = 0.65
    print("hum dBFS  above dB  attacks≤25ms  false  pitch ok  pitch wrong  unclear")
    for (drive,level) in [(Float(0),Float(0.25)),(6,0.25),(6,0.08)] {
        print("drive \(drive), level \(level)")
        for hum in [Float(0.005),0.01,0.02,0.03,0.045,0.06,0.08,0.11,0.15,0.2] {
            let fixture = TakeFixture(plucks: TakeFixture.chart(chart,speed: speed,ring: 3),seconds: chart.duration/speed,level: level,drive: drive,hum: hum,preRoll: 1)
            let audio = fixture.render()
            let take = GuitarTake(title: "sweep",sourcePath: nil,a: 0,b: chart.duration,speed: speed,pitch: 0,inputName: "Generated fixture",duration: chart.duration/speed,rawStart: 1,chart: chart)
            let report = TakeAnalysis.analyze(audio.take,noise: audio.preRoll,reference: chart.synthesize(speed: speed,pitch: 0),take: take)
            let good = report.notes.filter { $0.offset.map { abs($0)<=0.025 } ?? false }.count
            let wrong = report.notes.filter { !$0.correctPitch && !$0.uncertain && !$0.silent }.count
            print(String(format: "%7.0f  %8.1f  %12d  %5d  %8d  %11d  %7d",20*log10(Double(hum)),report.signalAboveBackgroundDB ?? .nan,good,report.attackTimes.count-good,report.notes.filter(\.correctPitch).count,wrong,report.notes.filter { $0.uncertain || $0.silent }.count))
        }
    }
}
