import Foundation
import AVFoundation

/// PCM is queued before playback. A repeat never stops or seeks the audio node.
final class GaplessAudio {
    struct PreparedPhrase {
        let source: AVAudioPCMBuffer
        let lo: Int, hi: Int
        let pcm: AVAudioPCMBuffer
    }
    let engine = AVAudioEngine()
    let node = AVAudioPlayerNode()
    let stretch = AVAudioUnitTimePitch()
    let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
    var buffer: AVAudioPCMBuffer? { didSet { phraseCache = nil } }
    private var phraseCache: PreparedPhrase?
    private var held: [AVAudioPCMBuffer] = []
    private var start = 0.0, end = 0.0, firstStart = 0.0, firstLength = 0.0
    private var limit = 0
    private var cachedTime = 0.0
    private var heardTime = 0.0
    private var outputObserver: NSObjectProtocol?
    /// Runs on the main thread after macOS stopped the engine because the output device changed
    /// (headphones unplugged, another default output). Audio queued on the node is discarded with it.
    var onOutputChange: (() -> Void)?
    /// Whether playback was asked for; unlike `isPlaying` this survives the engine stopping underneath.
    private(set) var wantsPlayback = false
    var configured = false
    var ready: Bool { buffer != nil }
    var isPlaying: Bool { node.isPlaying }
    var duration: Double { Double(buffer?.frameLength ?? 0)/format.sampleRate }
    var rate: Double { get { Double(stretch.rate) } set { stretch.rate = Float(newValue) } }
    /// AVAudioUnitTimePitch expresses pitch in cents (100 cents = one semitone).
    var pitchSemitones: Int {
        get { Int((stretch.pitch / 100).rounded()) }
        set { stretch.pitch = Float(min(12,max(-12,newValue))) * 100 }
    }
    var volume: Float { get { node.volume } set { node.volume = newValue } }
    init() {
        engine.attach(node); engine.attach(stretch)
        engine.connect(node,to: stretch,format: format)
        engine.connect(stretch,to: engine.mainMixerNode,format: format)
        stretch.overlap = 8
        outputObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,object: engine,queue: .main) { [weak self] _ in self?.onOutputChange?() }
    }
    deinit { if let outputObserver { NotificationCenter.default.removeObserver(outputObserver) } }
    func clear() { node.stop(); pitchSemitones = 0; buffer = nil; held = []; configured = false; cachedTime = 0; heardTime = 0; wantsPlayback = false }
    func shutdown() { clear(); engine.stop() }
    static func prepare(_ source: AVAudioPCMBuffer, a: Double, b: Double) -> PreparedPhrase {
        let lo = max(0,min(Int(a*48000),Int(source.frameLength)-1))
        let hi = min(Int(source.frameLength),max(lo+1,Int((b*48000).rounded())))
        return PreparedPhrase(source: source,lo: lo,hi: hi,pcm: slice(source,from: lo,to: hi,soften: true))
    }
    func install(_ prepared: PreparedPhrase) {
        buffer = prepared.source
        phraseCache = prepared
    }
    var consumed: Double {
        // An engine that has not rendered yet can hand back a time with no valid fields; asking the
        // node to convert it raises an Objective-C exception that Swift cannot catch.
        if let t = node.lastRenderTime, t.isSampleTimeValid || t.isHostTimeValid, let p = node.playerTime(forNodeTime: t) {
            cachedTime = max(cachedTime,Double(p.sampleTime)/p.sampleRate)
        }
        return cachedTime
    }
    /// The time-pitch unit reads ahead of what it has played: the node is consumed 60–100 ms of
    /// source audio before that audio is heard, more at higher speeds and with the render block
    /// size (`selfTest` measures it). This is the part that is always present; taking it off
    /// `consumed` keeps the playhead, loop count, metronome and video from running ahead of the sound.
    static func readAhead(rate: Double) -> Double { 0.045+0.03*min(1.25,max(0.25,rate)) }
    /// After the last repeat the node feeds silence, and that silence is what pushes the repeat's tail
    /// out of the unit. The play limit is reported once this much of it has been consumed (the tail
    /// measured 80–88 ms of source time at 25–100%), so pausing there no longer cuts the ending.
    static let drain = 0.11
    /// Seconds of source audio heard since `configure`. A paused node feeds the unit silence,
    /// which plays out what had been read, so nothing is held back while paused.
    var heard: Double {
        let t = consumed
        heardTime = max(heardTime,node.isPlaying ? t-Self.readAhead(rate: rate) : t)
        return heardTime
    }
    var completed: Int {
        let t = heard
        guard configured, t >= firstLength, end > start else { return 0 }
        let n = 1 + Int((t-firstLength)/(end-start))
        guard limit > 0, n >= limit else { return n }
        return cachedTime >= firstLength+Double(limit-1)*(end-start)+Self.drain ? limit : limit-1
    }
    var position: Double {
        guard configured else { return firstStart }
        let t = heard
        if limit > 0 && t >= firstLength+Double(limit-1)*(end-start) { return end }
        if t < firstLength { return firstStart+t }
        return start+(t-firstLength).truncatingRemainder(dividingBy: end-start)
    }
    func configure(a: Double,b: Double,position: Double,plays: Int) {
        node.stop(); stretch.auAudioUnit.reset(); cachedTime = 0; heardTime = 0; held = []; configured = false; wantsPlayback = false
        guard let buffer else { return }
        let lo = max(0,min(Int(a*48000),Int(buffer.frameLength)-1))
        let hi = min(Int(buffer.frameLength),max(lo+1,Int((b*48000).rounded())))
        let pos = min(hi-1,max(lo,Int(position*48000)))
        start = Double(lo)/48000; end = Double(hi)/48000; firstStart = Double(pos)/48000
        firstLength = Double(hi-pos)/48000; limit = plays
        let phrase: AVAudioPCMBuffer
        if let cached = phraseCache, cached.lo == lo && cached.hi == hi { phrase = cached.pcm }
        else {
            // Drop the old phrase before allocating its replacement.
            phraseCache = nil
            phrase = Self.slice(buffer,from: lo,to: hi,soften: true)
            phraseCache = PreparedPhrase(source: buffer,lo: lo,hi: hi,pcm: phrase)
        }
        let first = Self.firstBuffers(source: buffer, phrase: phrase, lo: lo, pos: pos, hi: hi)
        held = first + [phrase]
        for part in first { node.scheduleBuffer(part,at: nil,options: []) }
        if plays == 0 { node.scheduleBuffer(phrase,at: nil,options: .loops) }
        else if plays > 1 { for _ in 1..<plays { node.scheduleBuffer(phrase,at: nil,options: []) } }
        configured = true
    }
    /// The position is on B, where only a frame is left to play (for example after the play limit was reached).
    var atPhraseEnd: Bool { configured && firstLength <= 0.025 }
    func play() throws { if !engine.isRunning { try engine.start() }; node.play(); wantsPlayback = true }
    func pause() { _ = heard; node.pause(); wantsPlayback = false }
    /// Keep the prepared phrase alive for the duration of the scheduled view.
    static func view(_ source: AVAudioPCMBuffer, from: Int, to: Int) -> AVAudioPCMBuffer {
        let list = AudioBufferList.allocate(maximumBuffers: Int(source.format.channelCount))
        defer { free(list.unsafeMutablePointer) }
        for channel in 0..<list.count {
            list[channel] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32((to-from) * MemoryLayout<Float>.size), mData: source.floatChannelData![channel] + from)
        }
        let view = AVAudioPCMBuffer(pcmFormat: source.format, bufferListNoCopy: list.unsafePointer, deallocator: { [source] _ in withExtendedLifetime(source) {} })!
        view.frameLength = AVAudioFrameCount(to-from)
        return view
    }
    static func firstBuffers(source: AVAudioPCMBuffer, phrase: AVAudioPCMBuffer, lo: Int, pos: Int, hi: Int) -> [AVAudioPCMBuffer] {
        if pos == lo { return [phrase] }
        let count = hi-pos
        // Small tails need different ramp lengths; copying them is inexpensive.
        if count < 128 { return [slice(source,from: pos,to: hi,soften: true)] }
        let leading = slice(source,from: pos,to: pos+32,soften: false)
        for channel in 0..<Int(source.format.channelCount) {
            for i in 0..<32 { leading.floatChannelData![channel][i] *= Float(i+1)/32 }
        }
        // The cached phrase already has its end ramp. Only the new 32-frame
        // onset is copied; the remaining minutes are a retained, read-only view.
        return [leading, view(phrase,from: pos-lo+32,to: hi-lo)]
    }
    static func slice(_ source: AVAudioPCMBuffer,from: Int,to: Int,soften: Bool) -> AVAudioPCMBuffer {
        let n = to-from
        let output = AVAudioPCMBuffer(pcmFormat: source.format,frameCapacity: AVAudioFrameCount(n))!
        output.frameLength = AVAudioFrameCount(n)
        for c in 0..<Int(source.format.channelCount) {
            output.floatChannelData![c].update(from: source.floatChannelData![c]+from,count: n)
            // Sub-millisecond edge ramps avoid a waveform discontinuity without adding time.
            if soften {
                let edge = min(32,n/4)
                for i in 0..<edge {
                    let gain = Float(i+1)/Float(edge)
                    output.floatChannelData![c][i] *= gain
                    output.floatChannelData![c][n-1-i] *= gain
                }
            }
        }
        return output
    }
    static func decode(_ path: String) throws -> AVAudioPCMBuffer {
        try NativeAudio.decode(path, sampleRate: 48000, channels: 2, limit: 1200)
    }
    static func selfTest() throws {
        // A split onset + retained view must be sample-identical to the old
        // copied partial phrase, including overlapping/very short edge ramps.
        let source = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!, frameCapacity: 1000)!
        source.frameLength = 1000
        for c in 0..<2 { for i in 0..<1000 { source.floatChannelData![c][i] = Float(i+1) / Float(1000+c) } }
        for lo in [0,37] {
            let hi = 950, phrase = slice(source,from: lo,to: hi,soften: true)
            for pos in [lo,lo+1,lo+31,hi-128,hi-127,hi-32,hi-1] {
                let expected = slice(source,from: pos,to: hi,soften: true)
                let parts = firstBuffers(source: source,phrase: phrase,lo: lo,pos: pos,hi: hi)
                for c in 0..<2 {
                    let actual = parts.flatMap { Array(UnsafeBufferPointer(start: $0.floatChannelData![c],count: Int($0.frameLength))) }
                    precondition(actual == Array(UnsafeBufferPointer(start: expected.floatChannelData![c],count: Int(expected.frameLength))), "Partial phrase changed samples")
                }
            }
        }
        let cached = GaplessAudio(); cached.buffer = source
        cached.configure(a: 0,b: 0.02,position: 0,plays: 5)
        let firstPhrase = cached.phraseCache!.pcm
        cached.configure(a: 0,b: 0.02,position: 0.01,plays: 30)
        precondition(cached.phraseCache!.pcm === firstPhrase, "Unchanged loop must reuse its phrase")
        cached.configure(a: 0,b: 0.015,position: 0,plays: 5)
        precondition(cached.phraseCache!.pcm !== firstPhrase, "Changed loop must invalidate its phrase")
        cached.buffer = source; precondition(cached.phraseCache == nil)
        let prepared = prepare(source,a: 0,b: 0.02)
        cached.install(prepared); cached.configure(a: 0,b: 0.02,position: 0,plays: 5)
        precondition(cached.phraseCache!.pcm === prepared.pcm, "Prepared phrase must survive installation")
        cached.clear(); precondition(cached.phraseCache == nil)
        weak var backing: AVAudioPCMBuffer?
        let retained = autoreleasepool { () -> AVAudioPCMBuffer in
            let temporary = slice(source,from: 10,to: 500,soften: false)
            backing = temporary
            return view(temporary,from: 20,to: 200)
        }
        precondition(backing != nil && retained.floatChannelData![0][0] == source.floatChannelData![0][30], "Scheduled view must retain its backing samples")
        for rate in [1.0,0.75] {
            let audio = GaplessAudio()
            let source = AVAudioPCMBuffer(pcmFormat: audio.format,frameCapacity: 24000)!
            source.frameLength = 24000
            for c in 0..<2 { for i in 0..<24000 { source.floatChannelData![c][i] = Float(0.4*sin(2*Double.pi*440*Double(i)/48000)) } }
            audio.buffer = source; audio.rate = rate
            audio.configure(a: 0,b: 0.5,position: 0,plays: 5)
            try audio.engine.enableManualRenderingMode(.offline,format: audio.format,maximumFrameCount: 256)
            try audio.play()
            let out = AVAudioPCMBuffer(pcmFormat: audio.format,frameCapacity: 256)!
            var samples = [Float]()
            let count = Int(3.0/rate*48000)
            while samples.count < count {
                let result = try audio.engine.renderOffline(min(256,AVAudioFrameCount(count-samples.count)),to: out)
                guard result == .success else { throw BPMError.message("Offline smooth-loop render failed") }
                samples += Array(UnsafeBufferPointer(start: out.floatChannelData![0],count: Int(out.frameLength)))
            }
            // Check every 5 ms window across all four joins, allowing startup/ending latency.
            for boundary in 1...4 {
                let center = Int(Double(boundary)*0.5/rate*48000)
                for offset in stride(from: -2400,through: 2400,by: 120) {
                    let rms = sqrt(samples[(center+offset)..<(center+offset+240)].reduce(0.0) { $0+Double($1*$1) }/240)
                    precondition(rms > 0.05,"Silence at join \(boundary), rate \(rate)")
                }
            }
            precondition(audio.completed == 5,"Wrong finite repeat count")
            audio.pause(); precondition(!audio.isPlaying)
            audio.configure(a: 0.1,b: 0.4,position: 0.2,plays: 0)
            precondition(abs(audio.position-0.2)<0.0001 && audio.completed == 0)
            try audio.play()
            var rendered = 0
            while rendered < 96000 {
                let result = try audio.engine.renderOffline(256,to: out)
                precondition(result == .success)
                rendered += Int(out.frameLength)
            }
            precondition(audio.completed >= 4 && audio.position >= 0.1 && audio.position < 0.4)
            audio.configure(a: 0.1,b: 0.4,position: 0.2,plays: 5)
            try audio.play()
            var tail = [Float]()
            while tail.count < Int(1.6/rate*48000) {
                let result = try audio.engine.renderOffline(256,to: out)
                precondition(result == .success)
                tail += Array(UnsafeBufferPointer(start: out.floatChannelData![0],count: Int(out.frameLength)))
            }
            precondition(audio.completed == 5 && abs(audio.position-0.4) < 0.0001)
            for boundary in 0...3 {
                let center = Int((0.2+Double(boundary)*0.3)/rate*48000)
                for offset in stride(from: -960,through: 960,by: 120) {
                    let rms = sqrt(tail[(center+offset)..<(center+offset+240)].reduce(0.0) { $0+Double($1*$1) }/240)
                    precondition(rms > 0.05, "Silence after a partial first phrase")
                }
            }
            audio.shutdown()
        }
        try clockTest()
        print("PASS smooth audio: retained-view samples/lifetime, cache invalidation, full/partial continuous repeats at 100%/75%, finite count, pause, seek and unlimited setup; position within 15 ms of the sound at 25–125%, last repeat played out, start from the phrase end, and recovery after the output device changes")
    }
    /// The reported position against what is actually rendered, at the block size of a 48 kHz device.
    static func clockTest() throws {
        func make(_ audio: GaplessAudio, seconds: Double, _ sample: (Int) -> Float) {
            let n = Int(seconds*48000), source = AVAudioPCMBuffer(pcmFormat: audio.format,frameCapacity: AVAudioFrameCount(n))!
            source.frameLength = AVAudioFrameCount(n)
            for c in 0..<2 { for i in 0..<n { source.floatChannelData![c][i] = sample(i) } }
            audio.buffer = source
        }
        func tone(_ i: Int) -> Float { Float(0.4*sin(2*Double.pi*440*Double(i)/48000)) }
        func peak(_ buffer: AVAudioPCMBuffer) -> Float { (0..<Int(buffer.frameLength)).reduce(Float(0)) { max($0,abs(buffer.floatChannelData![0][$1])) } }
        let out = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!,frameCapacity: 512)!
        for rate in [0.25,0.5,0.75,0.76,1.0,1.25] {
            // A 2 ms burst at 1 s and 3 s: where does `position` say we are when each one is heard?
            let audio = GaplessAudio(), bursts = [1.0,3.0]
            make(audio,seconds: 4) { i in bursts.contains { (Int($0*48000)..<Int($0*48000)+96).contains(i) } ? Float(0.8*sin(2*Double.pi*2000*Double(i)/48000)) : 0 }
            audio.rate = rate; audio.configure(a: 0,b: 4,position: 0,plays: 1)
            try audio.engine.enableManualRenderingMode(.offline,format: audio.format,maximumFrameCount: 512)
            try audio.play()
            var samples: [Float] = [], reported = [0.0], raw = [0.0]
            while samples.count < Int(3.6/rate*48000) {
                guard try audio.engine.renderOffline(512,to: out) == .success else { throw BPMError.message("Offline clock render failed") }
                samples += Array(UnsafeBufferPointer(start: out.floatChannelData![0],count: Int(out.frameLength)))
                reported.append(audio.position); raw.append(audio.consumed)
            }
            for burst in bursts {
                let lo = Int((burst-0.3)/rate*48000), hi = min(samples.count,Int((burst+0.6)/rate*48000))
                var weight = 0.0, moment = 0.0
                for i in lo..<hi { let e = Double(samples[i]*samples[i]); weight += e; moment += e*Double(i) }
                let center = moment/max(weight,1e-12), block = Int(center)/512, part = center/512-Double(block)
                let shown = reported[block]+(reported[block+1]-reported[block])*part, consumed = raw[block]+(raw[block+1]-raw[block])*part
                precondition(consumed-burst-0.001 > 0.05,"The read-ahead this test measures is gone at rate \(rate); revisit readAhead")
                precondition(abs(shown-burst-0.001) < 0.015,"Position is \(Int(((shown-burst)*1000).rounded())) ms from the sound at rate \(rate)")
            }
            audio.shutdown()
        }
        for rate in [0.25,0.75,1.0] {
            // The play limit may only be reported once the last repeat has left the time-pitch unit.
            let audio = GaplessAudio(); make(audio,seconds: 0.5,tone)
            audio.rate = rate; audio.configure(a: 0,b: 0.5,position: 0,plays: 2)
            try audio.engine.enableManualRenderingMode(.offline,format: audio.format,maximumFrameCount: 512)
            try audio.play()
            var rendered = 0
            while audio.completed < 2 {
                guard try audio.engine.renderOffline(512,to: out) == .success else { throw BPMError.message("Offline tail render failed") }
                rendered += 512; precondition(Double(rendered)/48000 < 1.0/rate+0.6,"The play limit was reported too late at rate \(rate)")
            }
            audio.pause()
            var left: Float = 0
            for _ in 0..<60 { _ = try audio.engine.renderOffline(512,to: out); left = max(left,peak(out)) }
            precondition(left < 0.01,"The last repeat was cut short at rate \(rate)")
            audio.shutdown()
        }
        do {
            // After the last play the app may be asked to play again from the phrase end; one frame is all that is left there.
            let audio = GaplessAudio(); make(audio,seconds: 1,tone)
            audio.configure(a: 0.2,b: 0.7,position: 0.7,plays: 5)
            precondition(audio.atPhraseEnd,"A position on B must be reported as the phrase end")
            audio.configure(a: 0.2,b: 0.7,position: 0.45,plays: 5)
            precondition(!audio.atPhraseEnd)
        }
        do {
            // macOS stops the engine when the output device changes. Queue the loop again from where it was heard.
            let audio = GaplessAudio(); make(audio,seconds: 2,tone)
            audio.configure(a: 0,b: 2,position: 0,plays: 0)
            try audio.engine.enableManualRenderingMode(.offline,format: audio.format,maximumFrameCount: 512)
            try audio.play()
            for _ in 0..<47 { _ = try audio.engine.renderOffline(512,to: out) }
            let before = audio.position
            audio.engine.stop()
            precondition(audio.wantsPlayback,"Playback intent must survive the engine stopping")
            var handled = false
            audio.onOutputChange = { [unowned audio] in
                handled = true
                let resume = audio.wantsPlayback
                audio.configure(a: 0,b: 2,position: audio.position,plays: 0)
                if resume { try? audio.play() }
            }
            NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange,object: audio.engine)
            precondition(handled && audio.wantsPlayback,"The output change was not handled")
            var loud: Float = 0
            for _ in 0..<47 { _ = try audio.engine.renderOffline(512,to: out); loud = max(loud,peak(out)) }
            precondition(loud > 0.2,"Playback stayed silent after the output device changed")
            precondition(abs(audio.position-before-0.5) < 0.03,"Playback did not continue from where it was heard")
            audio.onOutputChange = nil; audio.shutdown()
        }
    }
}
