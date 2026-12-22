import Foundation
import AVFoundation
import Accelerate

struct ChartNote: Codable {
    var time: Double
    var duration: Double
    /// 0 is the high E string, 5 is low E.
    var string: Int
    var fret: Int
}
struct NoteChart: Codable {
    var version = 1
    var title: String
    var tuning = [64,59,55,50,45,40]
    var notes: [ChartNote]
    var duration: Double { (notes.last.map { $0.time+$0.duration } ?? 0)+0.5 }
    func validate() throws {
        guard version == 1, !title.isEmpty, title.count<=160, tuning.count==6, tuning.allSatisfy({ (28...88).contains($0) }), (1...256).contains(notes.count), duration<=120 else { throw TakeError(message: "Use a version 1 single-note chart with six tuning pitches and 1–256 notes, up to two minutes.") }
        var end = 0.0
        for n in notes {
            guard n.time.isFinite, n.duration.isFinite, n.time >= end-0.001, n.time >= 0, (0.15...8).contains(n.duration), (0..<6).contains(n.string), (0...24).contains(n.fret) else { throw TakeError(message: "Chart notes must be ordered, non-overlapping, at least 0.15 seconds long, and use string 0–5 and fret 0–24.") }
            end = n.time+n.duration
        }
    }
    static let stringChanges = NoteChart(title: "E minor · string changes",notes: [(5,0),(5,3),(5,5),(4,0),(4,2),(3,0),(3,2),(4,2),(5,5),(5,3),(5,0),(5,0)].enumerated().map { ChartNote(time: 1+Double($0.offset)*0.5,duration: 0.35,string: $0.element.0,fret: $0.element.1) })
    static let picking = NoteChart(title: "Low E · picking pulse",notes: (0..<24).map { ChartNote(time: 1+Double($0)*0.25,duration: 0.17,string: 5,fret: $0%8 == 7 ? 3 : 0) })
    func synthesize(speed: Double, pitch: Int) -> AVAudioPCMBuffer {
        let out = TakePCM.empty(seconds: duration/speed)
        for note in notes {
            let start = Int(note.time/speed*TakePCM.rate), length = Int(note.duration/speed*TakePCM.rate)
            let hz = 440*pow(2,Double(tuning[note.string]+note.fret+pitch-69)/12)
            for i in 0..<length where start+i<Int(out.frameLength) {
                let t = Double(i)/TakePCM.rate
                let envelope = min(1,t/0.006)*min(1,Double(length-i)/400)*exp(-t*3)
                let sample = Float(0.22*envelope*(sin(2 * .pi * hz*t)+0.2*sin(4 * .pi * hz*t)))
                for c in 0..<2 { out.floatChannelData![c][start+i] += sample }
            }
        }
        return out
    }
}

struct ScoredNote {
    var note: ChartNote
    var heardMIDI: Double?
    /// Seconds from the chart time to the matched pick attack. Nil when no attack could be attributed to this note.
    var offset: Double?
    var silent: Bool
    var correctPitch: Bool
    static let window = 0.08
    var onTime: Bool { offset.map { abs($0)<=Self.window } ?? false }
    /// Sound was present but its pitch could not be measured.
    var uncertain: Bool { !silent && heardMIDI == nil }
    var label: String {
        if silent && offset == nil { return "Missed" }
        let timing = offset.map { abs($0)<=Self.window ? "on time" : "\(Int((abs($0)*1000).rounded())) ms \($0>0 ? "late" : "early")" } ?? "no clear attack"
        let pitch = heardMIDI == nil ? "Pitch unclear" : correctPitch ? nil : "Wrong pitch"
        guard let pitch else { return timing.prefix(1).uppercased()+timing.dropFirst() }
        return "\(pitch) · \(timing)"
    }
}

/// What the recording can and cannot support. Timing is graded only from notes whose pick attack was found.
struct TakeReport {
    var notes: [ScoredNote] = []
    var referenceAttacks = 0
    var takeAttacks = 0
    var offsets: [Double] = []
    var peakDB = -120.0
    var clipped = false
    /// Level of the steady background measured before the phrase, when one could be measured.
    var backgroundDB: Double?
    /// How far the playing rises above that background.
    var signalAboveBackgroundDB: Double?
    var backgroundUnmeasured = false
    /// Seconds from the start of the phrase to every detected attack, matched to a note or not.
    var attackTimes: [Double] = []

    var timed: [ScoredNote] { notes.filter { $0.offset != nil } }
    /// Notes with a measured pitch. Missed and unclear notes are counted separately, never as wrong.
    var pitchAssessed: [ScoredNote] { notes.filter { $0.heardMIDI != nil } }
    var missed: [ScoredNote] { notes.filter { $0.silent && $0.offset == nil } }
    /// Fewer attacks than this cannot support a timing grade.
    var timingGradable: Bool { timed.count>=max(min(3,notes.count),(notes.count+1)/2) }
    var medianOffset: Double? { timed.count>=5 ? Self.median(timed.compactMap(\.offset)) : nil }
    /// Median distance of the offsets from their median: how much the timing varies, apart from any constant shift.
    var offsetSpread: Double? {
        guard let medianOffset else { return nil }
        return Self.median(timed.compactMap(\.offset).map { abs($0-medianOffset) })
    }
    /// Played spacing between consecutive notes divided by the chart's spacing. A fixed delay leaves this at 1.
    var spacingRatio: Double? {
        var ratios: [Double] = []
        for (a,b) in zip(notes,notes.dropFirst()) {
            guard let first = a.offset, let second = b.offset else { continue }
            let chart = (b.note.time-a.note.time)/speed
            if chart>0.05 { ratios.append((chart+second-first)/chart) }
        }
        return ratios.count>=6 ? Self.median(ratios) : nil
    }
    var speed = 1.0
    static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted.count%2 == 1 ? sorted[sorted.count/2] : (sorted[sorted.count/2-1]+sorted[sorted.count/2])/2
    }
    var pitchScore: String { pitchAssessed.isEmpty ? "—" : "\(pitchAssessed.filter(\.correctPitch).count) / \(pitchAssessed.count)" }
    var timingScore: String { timingGradable ? "\(timed.filter(\.onTime).count) / \(timed.count)" : "—" }
    private var pitchLine: String {
        if missed.count == notes.count { return "Pitch: nothing was played." }
        let unclear = notes.count-pitchAssessed.count-missed.count
        let missing = missed.isEmpty ? "" : " · \(missed.count) of \(notes.count) notes were not played"
        if pitchAssessed.isEmpty { return "Pitch: not assessable. No note had a measurable pitch."+missing }
        return "Pitch \(pitchScore) correct"+missing+(unclear>0 ? " · \(unclear) of \(notes.count) notes had no clear pitch and are not graded" : "")
    }
    private var timingLine: String {
        if missed.count == notes.count { return attackTimes.isEmpty ? "Timing: nothing was played." : "Timing: not enough evidence to grade. No attack fell near a chart note." }
        guard timingGradable else {
            return "Timing: not enough evidence to grade. A clear pick attack was found for \(timed.count) of \(notes.count) notes."
        }
        let missing = notes.count-timed.count
        return "Timing \(timingScore) on time (±\(Int(ScoredNote.window*1000)) ms)"+(missing>0 ? " · \(missing) of \(notes.count) notes had no clear attack and are not graded" : "")
    }
    private var patternLines: [String] {
        guard timingGradable else { return [] }
        var lines: [String] = []
        if let ratio = spacingRatio, abs(ratio-1)>=0.04 {
            lines.append("The gaps between your attacks are about \(Int((abs(ratio-1)*100).rounded()))% \(ratio<1 ? "shorter" : "longer") than the chart's. Device latency cannot cause that; it delays every note equally.")
        } else if let median = medianOffset, let spread = offsetSpread, abs(median)>=0.03, spread<=0.025 {
            lines.append("Your attacks are consistently about \(Int((abs(median)*1000).rounded())) ms \(median>0 ? "late" : "early"). A constant offset can be audio device latency or consistent playing; this recording cannot tell which. Nothing was shifted. If the device is known to lag, set Alignment and compare again.")
        }
        return lines
    }
    private var backgroundLines: [String] {
        if let background = backgroundDB, let above = signalAboveBackgroundDB {
            // A caution, not a gate: generated hum is removed cleanly at any margin, but the one real
            // recording with a 4 dB margin lost three attacks and two pitches.
            return [String(format: "Steady background (hum or noise) at %.0f dBFS was measured before the phrase and removed for analysis. Playing raised the input level by %.0f dB%@",background,above,above<6 ? ". With so little margin, treat these results as rough; reducing the hum will help more than anything else." : ".")]
        }
        return backgroundUnmeasured ? ["Background noise could not be measured because the input was not steady before the phrase. Hum may affect these results."] : []
    }
    /// The text shown under a saved take.
    func text(interrupted: Bool) -> (summary: String, notes: String) {
        let level = String(format: "\nInput peak %.1f dBFS%@",peakDB,clipped ? " · clipped: lower USB recording level and retry" : peakDB < -35 ? " · quiet: raise the USB recording level or playback gain" : "")
        if interrupted { return ("Interrupted take: replay is available; automatic timing and note scores are disabled."+level,"") }
        return (summary+level,notes.enumerated().map { "\($0.offset+1): \($0.element.label)" }.joined(separator: "   ·   "))
    }
    var summary: String {
        if !notes.isEmpty {
            return ([pitchLine,timingLine]+patternLines+backgroundLines+["Experimental single-note feedback. It does not assess fingering, muting or musical expression."]).joined(separator: "\n")
        }
        guard offsets.count>=3 else { return "Too few clear matching attacks for a timing estimate. Compare the recordings by ear; full-band audio can hide the guitar attacks." }
        let median = Self.median(offsets)
        return "\(offsets.count) possible attack matches · median \(Int(abs(median)*1000)) ms \(median>=0 ? "late" : "early")\nReference has \(referenceAttacks) attacks; your take has \(takeAttacks). This is an estimate, not an accuracy score; drums and other instruments affect the comparison."
    }
}

/// A windowed real-to-complex Fourier transform of one fixed size, backed by Accelerate.
final class TakeTransform {
    let size: Int
    let hann: [Float]
    private let hannSquared: [Float]
    private let forward: vDSP_DFT_Setup
    private let inverse: vDSP_DFT_Setup
    init(size: Int) {
        self.size = size
        hann = (0..<size).map { Float(0.5-0.5*cos(2 * .pi*Double($0)/Double(size))) }
        hannSquared = hann.map { $0*$0 }
        forward = vDSP_DFT_zrop_CreateSetup(nil,vDSP_Length(size),.FORWARD)!
        inverse = vDSP_DFT_zrop_CreateSetup(forward,vDSP_Length(size),.INVERSE)!
    }
    deinit { vDSP_DFT_DestroySetup(inverse); vDSP_DFT_DestroySetup(forward) }
    /// Runs `body` with bins 0...size/2 magnitudes for every frame spaced `hop` samples apart.
    /// Scratch storage is local to each call so shared instances stay thread-safe.
    func forEachMagnitude(_ x: [Float], hop: Int, _ body: (UnsafePointer<Float>) -> Void) {
        guard x.count>=size else { return }
        let half = size/2
        var windowed = [Float](repeating: 0,count: size)
        var inRe = [Float](repeating: 0,count: half), inIm = [Float](repeating: 0,count: half)
        var outRe = [Float](repeating: 0,count: half), outIm = [Float](repeating: 0,count: half)
        var mags = [Float](repeating: 0,count: half+1)
        var halfScale: Float = 0.5
        x.withUnsafeBufferPointer { xBuf in
            guard let xBase = xBuf.baseAddress else { return }
            for start in stride(from: 0,through: x.count-size,by: hop) {
                vDSP_vmul(xBase+start,1,hann,1,&windowed,1,vDSP_Length(size))
                windowed.withUnsafeBytes { raw in
                    let complex = raw.bindMemory(to: DSPComplex.self)
                    inRe.withUnsafeMutableBufferPointer { rBuf in
                        inIm.withUnsafeMutableBufferPointer { iBuf in
                            var split = DSPSplitComplex(realp: rBuf.baseAddress!,imagp: iBuf.baseAddress!)
                            vDSP_ctoz(complex.baseAddress!,2,&split,1,vDSP_Length(half))
                        }
                    }
                }
                vDSP_DFT_Execute(forward,inRe,inIm,&outRe,&outIm)
                // vDSP real-to-complex DFT packs DC in outRe[0], Nyquist in outIm[0], and doubles all bins.
                mags[0] = abs(outRe[0])*0.5
                mags[half] = abs(outIm[0])*0.5
                outRe.withUnsafeMutableBufferPointer { rBuf in
                    outIm.withUnsafeMutableBufferPointer { iBuf in
                        var split = DSPSplitComplex(realp: rBuf.baseAddress!+1,imagp: iBuf.baseAddress!+1)
                        mags.withUnsafeMutableBufferPointer { mBuf in
                            vDSP_zvabs(&split,1,mBuf.baseAddress!+1,1,vDSP_Length(half-1))
                            vDSP_vsmul(mBuf.baseAddress!+1,1,&halfScale,mBuf.baseAddress!+1,1,vDSP_Length(half-1))
                        }
                    }
                }
                mags.withUnsafeBufferPointer { body($0.baseAddress!) }
            }
        }
    }
    /// Magnitudes of bins 0...size/2 for frames spaced `hop` samples apart.
    func magnitudes(_ x: [Float], hop: Int) -> [[Float]] {
        guard x.count>=size else { return [] }
        let bins = size/2+1
        var result: [[Float]] = []
        result.reserveCapacity((x.count-size)/hop+1)
        forEachMagnitude(x,hop: hop) { ptr in
            result.append(Array(UnsafeBufferPointer(start: ptr,count: bins)))
        }
        return result
    }
    /// The steady spectrum of a stretch with nobody playing. Nil when it is too short or not steady,
    /// for example because the player had already started.
    func background(_ preRoll: [Float]) -> [Float]? {
        let frames = magnitudes(preRoll,hop: size/4)
        guard frames.count>=4 else { return nil }
        let energy = frames.map { $0.reduce(0) { $0+$1*$1 } }.sorted()
        guard energy[energy.count*9/10] <= 2.5*max(energy[energy.count/10],1e-12) else { return nil }
        return (0...size/2).map { bin in
            let column = frames.map { $0[bin] }.sorted()
            return column[column.count/2]
        }
    }
    /// Spectral subtraction: remove twice the steady background from every frame and resynthesize.
    func removing(_ background: [Float], from x: [Float]) -> [Float] {
        let hop = size/4
        guard x.count>=size else { return x }
        let half = size/2
        var out = [Float](repeating: 0,count: x.count), weight = [Float](repeating: 0,count: x.count)
        var windowed = [Float](repeating: 0,count: size), synth = [Float](repeating: 0,count: size)
        var inRe = [Float](repeating: 0,count: half), inIm = [Float](repeating: 0,count: half)
        var outRe = [Float](repeating: 0,count: half), outIm = [Float](repeating: 0,count: half)
        // Forward + inverse vDSP_DFT_zrop scales by 2 * size; fold it into the synthesis window.
        let scale = 1.0/Float(2*size)
        let synthWindow = hann.map { $0*scale }
        // In zrop coordinates bins are scaled by 2, so subtracting 2 * background[bin] corresponds to 4 * background[bin].
        let threshold = background.map { 4*$0 }
        x.withUnsafeBufferPointer { xBuf in
            guard let xBase = xBuf.baseAddress else { return }
            out.withUnsafeMutableBufferPointer { outBuf in
                weight.withUnsafeMutableBufferPointer { wBuf in
                    let outBase = outBuf.baseAddress!, wBase = wBuf.baseAddress!
                    for start in stride(from: 0,through: x.count-size,by: hop) {
                        vDSP_vmul(xBase+start,1,hann,1,&windowed,1,vDSP_Length(size))
                        windowed.withUnsafeBytes { raw in
                            let complex = raw.bindMemory(to: DSPComplex.self)
                            inRe.withUnsafeMutableBufferPointer { rBuf in
                                inIm.withUnsafeMutableBufferPointer { iBuf in
                                    var split = DSPSplitComplex(realp: rBuf.baseAddress!,imagp: iBuf.baseAddress!)
                                    vDSP_ctoz(complex.baseAddress!,2,&split,1,vDSP_Length(half))
                                }
                            }
                        }
                        vDSP_DFT_Execute(forward,inRe,inIm,&outRe,&outIm)
                        let dc = abs(outRe[0])
                        outRe[0] *= dc>0 ? max(0,dc-threshold[0])/dc : 0
                        let nyq = abs(outIm[0])
                        outIm[0] *= nyq>0 ? max(0,nyq-threshold[half])/nyq : 0
                        for bin in 1..<half {
                            let re = outRe[bin], im = outIm[bin]
                            let mag = sqrt(re*re+im*im)
                            let keep = mag>0 ? max(0,mag-threshold[bin])/mag : 0
                            outRe[bin] = re*keep; outIm[bin] = im*keep
                        }
                        vDSP_DFT_Execute(inverse,outRe,outIm,&inRe,&inIm)
                        synth.withUnsafeMutableBytes { raw in
                            let complex = raw.bindMemory(to: DSPComplex.self)
                            inRe.withUnsafeMutableBufferPointer { rBuf in
                                inIm.withUnsafeMutableBufferPointer { iBuf in
                                    var split = DSPSplitComplex(realp: rBuf.baseAddress!,imagp: iBuf.baseAddress!)
                                    vDSP_ztoc(&split,1,complex.baseAddress!,2,vDSP_Length(half))
                                }
                            }
                        }
                        vDSP_vma(synth,1,synthWindow,1,outBase+start,1,outBase+start,1,vDSP_Length(size))
                        vDSP_vadd(wBase+start,1,hannSquared,1,wBase+start,1,vDSP_Length(size))
                    }
                }
            }
        }
        for i in 0..<x.count { out[i] = weight[i]>0.05 ? out[i]/weight[i] : 0 }
        return out
    }
}

/// Signal processing at 16 kHz: enough for guitar fundamentals and pick transients.
enum TakeDSP {
    static let rate = 16000.0
    /// 32 ms frames place a pick attack in time.
    static let short = TakeTransform(size: 512)
    /// 128 ms frames separate a low E at 82 Hz from mains hum at 100 Hz.
    static let long = TakeTransform(size: 2048)

    /// Average each group of three 48 kHz frames, a low-pass before the lower rate.
    static func signal(_ pcm: AVAudioPCMBuffer) -> [Float] {
        let count = Int(pcm.frameLength)/3, left = pcm.floatChannelData![0], right = pcm.floatChannelData![1]
        return (0..<count).map { i in
            let j = i*3
            return (left[j]+left[j+1]+left[j+2]+right[j]+right[j+1]+right[j+2])/6
        }
    }
    static func rms(_ x: ArraySlice<Float>) -> Double { x.isEmpty ? 0 : sqrt(x.reduce(0) { $0+Double($1*$1) }/Double(x.count)) }

    struct Attack { var time: Double; var strength: Double }
    static let hop = 80
    static let bands: [Range<Int>] = {
        // Roughly third-octave bands from 190 Hz to 7.5 kHz, at least three bins each.
        var edges = [6], next = 6.0
        while next<240 { next = max(next*1.26,next+3); edges.append(min(240,Int(next.rounded()))) }
        return zip(edges,edges.dropFirst()).map { $0..<$1 }
    }()
    /// Pick attacks: moments when energy rises across frequency bands at once.
    /// A re-picked ringing string barely changes overall loudness, but its bands jump together.
    /// `background` is the steady short-frame spectrum to ignore, when one was measured.
    static func attacks(_ x: [Float], background: [Float]? = nil) -> [Attack] {
        guard x.count>=short.size else { return [] }
        let bandCount = bands.count
        let frameCount = (x.count-short.size)/hop+1
        guard frameCount>16 else { return [] }
        let bg2 = background.map { $0.map { 2*$0 } }
        var energy = [Float](); energy.reserveCapacity(frameCount*bandCount)
        var total = [Double](); total.reserveCapacity(frameCount)
        var loudest: Float = 0
        short.forEachMagnitude(x,hop: hop) { frame in
            var frameSum: Float = 0
            for band in bands {
                var sum: Float = 0
                if let bg2 {
                    for bin in band {
                        let value = frame[bin]-bg2[bin]
                        if value > 0 { sum += value*value }
                    }
                } else {
                    for bin in band {
                        let value = frame[bin]
                        sum += value*value
                    }
                }
                energy.append(sum); frameSum += sum
            }
            if frameSum > loudest { loudest = frameSum }
            total.append(Double(frameSum))
        }
        // Changes more than 40 dB below the loudest moment are leakage and rounding, not playing.
        let bins = Float(bands.last!.upperBound-bands.first!.lowerBound)
        let floors = bands.indices.map { band -> Float in
            let steady = background.map { noise in bands[band].reduce(Float(0)) { $0+noise[$1]*noise[$1] } } ?? 0
            return max(loudest*1e-4*Float(bands[band].count)/bins,steady*0.05,1e-10)
        }
        let lag = 3
        var rise = [Double](repeating: 0,count: frameCount)
        for t in lag..<frameCount {
            var sum = 0.0
            let cur = t*bandCount, prev = (t-lag)*bandCount
            for band in 0..<bandCount {
                let a = energy[cur+band]+floors[band], b = energy[prev+band]+floors[band]
                if a > b { sum += Double(log(a/b)) }
            }
            rise[t] = sum
        }
        let minimum = 0.25*Double(bandCount)
        func mean(_ range: ClosedRange<Int>) -> Double {
            let lower = min(frameCount-1,max(0,range.lowerBound)), upper = min(frameCount-1,max(lower,range.upperBound))
            var sum = 0.0
            for i in lower...upper { sum += total[i] }
            return sum/Double(upper-lower+1)
        }
        var found: [Attack] = []
        for t in lag..<frameCount-1 {
            let near = max(lag,t-4)...min(frameCount-1,t+4)
            guard rise[t]>=minimum, rise[t]>=rise[near].max()! else { continue }
            // A pick leaves the string sounding. The click of a note being damped does not.
            guard mean(t+6...t+14)>=0.5*mean(t-8...t-lag) else { continue }
            let around = Array(rise[max(lag,t-100)...min(frameCount-1,t+100)])
            let median = TakeReport.median(around), deviation = TakeReport.median(around.map { abs($0-median) })*1.4826
            guard rise[t]>=median+4*deviation else { continue }
            // The rise peaks when the attack sits about a third of the way into the newest frame.
            let time = (Double(t*hop)+Double(short.size)*0.34)/rate
            if let last = found.last, time-last.time<0.06 { if rise[t]>last.strength { found[found.count-1] = Attack(time: time,strength: rise[t]) } }
            else { found.append(Attack(time: time,strength: rise[t])) }
        }
        return found
    }
    /// The single delay that lines the most attacks up with the chart, or 0 when no delay clearly beats none.
    /// On an even pulse, a delay of more than half a beat would otherwise be read as the next note played early;
    /// only the ends of the phrase show which it is. The delay decides which note an attack belongs to. It is never subtracted from a score.
    static func commonDelay(times: [Double], attacks: [Double]) -> Double {
        func aligned(_ delay: Double) -> Int {
            var count = 0, j = 0
            for time in times {
                while j<attacks.count && attacks[j]<time+delay-0.03 { j += 1 }
                if j<attacks.count && attacks[j]<=time+delay+0.03 { count += 1; j += 1 }
            }
            return count
        }
        let none = aligned(0)
        var best = 0.0, bestCount = none
        for step in -100...100 where step != 0 {
            let delay = Double(step)*0.005, count = aligned(delay)
            if count>bestCount || (count == bestCount && best != 0 && abs(delay)<abs(best)) { best = delay; bestCount = count }
        }
        // A clear majority gain, or a delay that accounts for every note when no delay leaves one unexplained.
        let clear = bestCount>=none+max(3,times.count/4) && bestCount*2>=times.count
        return clear || (bestCount == times.count && none<times.count && times.count>=4) ? best : 0
    }
    /// Pair chart times with attacks in order, each attack to the nearest note, minimizing total distance.
    /// `delay` moves the centre of each note's catchment without changing the reported offsets.
    static func match(times chart: [Double], attacks: [Double], delay: Double = 0) -> [Int?] {
        let times = chart.map { $0+delay }
        guard !times.isEmpty else { return [] }
        let reach = times.indices.map { i -> Double in
            let before = i>0 ? times[i]-times[i-1] : .infinity, after = i+1<times.count ? times[i+1]-times[i] : .infinity
            return min(0.25,0.5*min(before,after))
        }
        let n = times.count, m = attacks.count, skip = 0.26
        var cost = [[Double]](repeating: [Double](repeating: 0,count: m+1),count: n+1)
        for i in 1...n { cost[i][0] = Double(i)*skip }
        if m>0 {
            for i in 1...n { for j in 1...m {
                var best = min(cost[i-1][j]+skip,cost[i][j-1])
                let distance = abs(attacks[j-1]-times[i-1])
                if distance<=reach[i-1] { best = min(best,cost[i-1][j-1]+distance) }
                cost[i][j] = best
            } }
        }
        var result = [Int?](repeating: nil,count: n), i = n, j = m
        while i>0 {
            if j>0, abs(attacks[j-1]-times[i-1])<=reach[i-1], cost[i][j] == cost[i-1][j-1]+abs(attacks[j-1]-times[i-1]) { result[i-1] = j-1; i -= 1; j -= 1 }
            else if j>0, cost[i][j] == cost[i][j-1] { j -= 1 }
            else { i -= 1 }
        }
        return result
    }
}

enum TakeAnalysis {
    /// YIN-style normalized difference; ambiguous/noisy frames remain ungraded.
    static func pitch(_ samples: [Float], rate: Double) -> Double? {
        guard samples.count>=512 else { return nil }
        let count = samples.count/2, lo = max(2,Int(rate/1100)), hi = min(count-1,Int(rate/65))
        var difference = [Double](repeating: 1,count: hi+1), sum = 0.0
        samples.withUnsafeBufferPointer { ptr in
            guard let base = ptr.baseAddress else { return }
            for lag in 1...hi {
                var distance: Float = 0
                vDSP_distancesq(base,1,base+lag,1,&distance,vDSP_Length(count))
                let d = Double(distance)
                sum += d; difference[lag] = sum>1e-12 ? d*Double(lag)/sum : 1
            }
        }
        // Take the shortest period that explains the frame about as well as the best one.
        // The first dip alone lands on a harmonic when that harmonic is louder than the fundamental.
        let dips = (lo..<hi).filter { difference[$0]<=difference[$0-1] && difference[$0]<difference[$0+1] }
        guard let best = dips.map({ difference[$0] }).min(), best<0.12, let lag = dips.first(where: { difference[$0]<=best+0.03 }) else { return nil }
        let left = difference[lag-1], center = difference[lag], right = difference[lag+1]
        let denominator = left-2*center+right
        let refined = Double(lag)+(abs(denominator)>1e-10 ? 0.5*(left-right)/denominator : 0)
        return 69+12*log2(rate/refined/440)
    }
    /// `pcm` starts where the reference started. `noise` is the input captured just before that.
    static func analyze(_ pcm: AVAudioPCMBuffer, noise: AVAudioPCMBuffer? = nil, reference: AVAudioPCMBuffer, take: GuitarTake) -> TakeReport {
        var report = TakeReport(); report.speed = take.speed
        var peak: Float = 0
        if let channels = pcm.floatChannelData, pcm.frameLength > 0 {
            for c in 0..<min(2,Int(pcm.format.channelCount)) {
                var channelPeak: Float = 0
                vDSP_maxmgv(channels[c],1,&channelPeak,vDSP_Length(pcm.frameLength))
                peak = max(peak,channelPeak)
            }
        }
        report.peakDB = peak>0 ? 20*log10(Double(peak)) : -120; report.clipped = peak>=0.999

        let raw = TakeDSP.signal(pcm), before = noise.map(TakeDSP.signal) ?? []
        var samples = raw, silence = 0.0004, steady: [Float]?
        if TakeDSP.rms(before[...])>0.0004 {
            if let background = TakeDSP.long.background(before), let short = TakeDSP.short.background(before) {
                samples = TakeDSP.long.removing(background,from: raw); steady = short
                // What survives subtraction in the pre-roll is the level below which a note cannot be told from background.
                let residue = TakeDSP.long.removing(background,from: before), edge = min(residue.count/2,TakeDSP.long.size/2)
                silence = max(silence,2*TakeDSP.rms(residue[edge..<residue.count-edge]))
                report.backgroundDB = 20*log10(TakeDSP.rms(before[...]))
            } else { report.backgroundUnmeasured = true }
        }
        let attacks = TakeDSP.attacks(raw,background: steady)
        report.takeAttacks = attacks.count; report.attackTimes = attacks.map(\.time)

        guard let chart = take.chart else {
            let ref = TakeDSP.attacks(TakeDSP.signal(reference)); report.referenceAttacks = ref.count
            let pairs = TakeDSP.match(times: ref.map(\.time),attacks: attacks.map(\.time))
            report.offsets = zip(ref,pairs).compactMap { time,index in index.map { attacks[$0].time-time.time }.flatMap { abs($0)<0.15 ? $0 : nil } }
            return report
        }
        let times = chart.notes.map { $0.time/take.speed }
        let delay = TakeDSP.commonDelay(times: times,attacks: attacks.map(\.time))
        let matched = TakeDSP.match(times: times,attacks: attacks.map(\.time),delay: delay)
        var levels: [Double] = []
        for (index,note) in chart.notes.enumerated() {
            let length = note.duration/take.speed, attack = matched[index].map { attacks[$0].time }
            // Judge the pitch of the note the player actually picked: just after its attack when one was found.
            let from = (attack ?? times[index])+min(0.03,length*0.2)
            let begin = max(0,Int(from*TakeDSP.rate)), end = min(samples.count,begin+1408)
            let frame = begin<end ? Array(samples[begin..<end]) : []
            let silent = TakeDSP.rms(frame[...])<silence
            // The pitch detector covers 65 Hz to 1 kHz. A note outside that is left ungraded, not guessed.
            let expected = chart.tuning[note.string]+note.fret+take.pitch
            let heard = silent || !(36...83).contains(expected) ? nil : pitch(frame,rate: TakeDSP.rate)
            if !silent, begin<end { levels.append(TakeDSP.rms(raw[begin..<end])) }
            report.notes.append(ScoredNote(note: note,heardMIDI: heard,offset: attack.map { $0-times[index] },silent: silent,
                                           correctPitch: heard.map { abs($0-Double(expected))<0.5 } ?? false))
        }
        // Both levels include the background, so this is how far the input rises while playing.
        if let background = report.backgroundDB, !levels.isEmpty { report.signalAboveBackgroundDB = 20*log10(TakeReport.median(levels))-background }
        return report
    }
}
