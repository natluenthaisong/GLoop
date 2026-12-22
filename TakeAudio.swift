import Foundation
import AVFoundation
import Accelerate
import CoreMedia

struct TakeError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct GuitarTake: Codable {
    var version = 1
    var id = UUID()
    var date = Date()
    var title: String
    var sourcePath: String?
    var a: Double, b: Double, speed: Double
    var pitch: Int
    var inputName: String
    var duration: Double
    /// Seconds in raw.caf at which the scheduled reference starts, before user correction.
    var rawStart: Double
    /// Positive values move a late recording earlier for listening and analysis.
    var alignmentMS = 0.0
    var interrupted = false
    var chart: NoteChart?
    func folder(in root: URL) -> URL { root.appendingPathComponent(id.uuidString,isDirectory: true) }
    func save(in root: URL) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        try encoder.encode(self).write(to: folder(in: root).appendingPathComponent("take.json"),options: .atomic)
        try? FileManager.default.removeItem(at: folder(in: root).appendingPathComponent(Self.partialName))
    }
    /// Details written when the phrase starts and removed once the take is saved. If GLoop is closed in
    /// between (a crash, a force-quit), they let the captured audio be listed instead of being orphaned.
    static let partialName = "take.partial.json"
    func savePartial(in root: URL) throws {
        try JSONEncoder().encode(self).write(to: folder(in: root).appendingPathComponent(Self.partialName),options: .atomic)
    }
    /// Lists recordings that were cut off by GLoop closing as interrupted takes, as long as what was
    /// captured reaches into the phrase. Audio files are only read. Returns how many were recovered.
    static func recoverInterrupted(in root: URL) -> Int {
        var recovered = 0
        for folder in (try? FileManager.default.contentsOfDirectory(at: root,includingPropertiesForKeys: nil)) ?? [] {
            let partial = folder.appendingPathComponent(partialName), raw = folder.appendingPathComponent("raw.caf")
            guard !FileManager.default.fileExists(atPath: folder.appendingPathComponent("take.json").path),
                  FileManager.default.fileExists(atPath: folder.appendingPathComponent("reference.wav").path),
                  let data = try? Data(contentsOf: partial), var take = try? JSONDecoder().decode(Self.self,from: data),
                  take.version == 1, folder.lastPathComponent == take.id.uuidString, take.rawStart.isFinite,
                  let file = try? AVAudioFile(forReading: raw), file.fileFormat.sampleRate > 0 else { continue }
            let captured = Double(file.length)/file.fileFormat.sampleRate-take.rawStart
            guard captured >= 0.05 else { continue }
            take.duration = min(take.duration,captured); take.interrupted = true
            if (try? take.save(in: root)) != nil { recovered += 1 }
        }
        return recovered
    }
    static func load(in root: URL) -> [GuitarTake] {
        ((try? FileManager.default.contentsOfDirectory(at: root,includingPropertiesForKeys: nil)) ?? []).compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("take.json")), let take = try? JSONDecoder().decode(Self.self,from: data), take.version == 1, folder.lastPathComponent == take.id.uuidString,
                  take.duration.isFinite, (0.05...125).contains(take.duration), take.rawStart.isFinite,
                  take.alignmentMS.isFinite, abs(take.alignmentMS) <= 1000, take.speed.isFinite, (0.25...1.25).contains(take.speed), (-12...12).contains(take.pitch), take.rawStart >= -1, take.rawStart <= 10 else { return nil }
            if let chart = take.chart, (try? chart.validate()) == nil { return nil }
            return take
        }.sorted { $0.date > $1.date }
    }
}

enum TakePCM {
    static let rate = 48000.0
    static let format = AVAudioFormat(standardFormatWithSampleRate: rate,channels: 2)!
    /// USB capture can attach a different channel-layout tag or interleave PCM.
    /// Convert the representation without resampling or changing frame timing.
    static func captureBuffer(_ source: AVAudioPCMBuffer, target: AVAudioFormat,
                              converter: inout AVAudioConverter?) throws -> AVAudioPCMBuffer {
        guard source.format.sampleRate == target.sampleRate, source.format.channelCount == target.channelCount else {
            throw TakeError(message: "This input did not provide stereo 48 kHz audio. Set its format in Audio MIDI Setup and try again.")
        }
        if source.format == target { return source }
        if converter?.inputFormat != source.format || converter?.outputFormat != target {
            converter = AVAudioConverter(from: source.format,to: target)
        }
        guard let converter, let result = AVAudioPCMBuffer(pcmFormat: target,frameCapacity: source.frameLength) else {
            throw TakeError(message: "This input's audio format could not be converted for recording.")
        }
        try converter.convert(to: result,from: source)
        guard result.frameLength == source.frameLength else { throw TakeError(message: "The input changed frame count during conversion. Try reconnecting it.") }
        return result
    }
    static func write(_ pcm: AVAudioPCMBuffer, to url: URL) throws {
        var settings = format.settings; settings.removeValue(forKey: AVLinearPCMIsNonInterleaved)
        let file = try AVAudioFile(forWriting: url,settings: settings)
        try file.write(from: pcm)
    }
    /// A take needs at most its lead-in, two minutes and the alignment range. A capture that ran longer
    /// (its stop was delayed) is read up to that point instead of being refused for good.
    static func read(_ url: URL) throws -> AVAudioPCMBuffer { try NativeAudio.decode(url.path,sampleRate: 48000,channels: 2,limit: 140,truncate: true) }
    static func empty(seconds: Double) -> AVAudioPCMBuffer {
        let n = AVAudioFrameCount(max(1,(seconds*rate).rounded()))
        let pcm = AVAudioPCMBuffer(pcmFormat: format,frameCapacity: n)!
        pcm.frameLength = n
        for c in 0..<2 { pcm.floatChannelData![c].initialize(repeating: 0,count: Int(n)) }
        return pcm
    }
    static func crop(_ source: AVAudioPCMBuffer, start: Double, duration: Double) -> AVAudioPCMBuffer {
        let out = empty(seconds: duration), offset = Int((start*rate).rounded())
        let from = max(0,offset), into = max(0,-offset)
        let count = min(Int(source.frameLength)-from,Int(out.frameLength)-into)
        if count > 0 { for c in 0..<2 { out.floatChannelData![c].advanced(by: into).update(from: source.floatChannelData![c]+from,count: count) } }
        return out
    }
    /// Render exactly the selected phrase, speed and pitch to a durable reference.
    static func reference(_ source: AVAudioPCMBuffer, a: Double, b: Double, speed: Double, pitch: Int) throws -> AVAudioPCMBuffer {
        guard a >= 0, b > a, b <= Double(source.frameLength)/rate+0.02, (0.25...1.25).contains(speed), (b-a)/speed <= 120 else { throw TakeError(message: "Choose a phrase up to two minutes long at the selected speed.") }
        let phrase = crop(source,start: a,duration: b-a)
        if abs(speed-1)<0.00001 && pitch == 0 { return phrase }
        let engine = AVAudioEngine(), node = AVAudioPlayerNode(), stretch = AVAudioUnitTimePitch()
        engine.attach(node); engine.attach(stretch); stretch.rate = Float(speed); stretch.pitch = Float(pitch*100)
        engine.connect(node,to: stretch,format: format); engine.connect(stretch,to: engine.mainMixerNode,format: format)
        try engine.enableManualRenderingMode(.offline,format: format,maximumFrameCount: 4096)
        node.scheduleBuffer(phrase); try engine.start(); node.play(); defer { node.stop(); engine.stop() }
        let result = empty(seconds: (b-a)/speed), chunk = AVAudioPCMBuffer(pcmFormat: format,frameCapacity: 4096)!
        var written = 0, stalls = 0
        while written < result.frameLength {
            let n = min(4096,Int(result.frameLength)-written)
            let status = try engine.renderOffline(AVAudioFrameCount(n),to: chunk)
            if status == .success {
                for c in 0..<2 { result.floatChannelData![c].advanced(by: written).update(from: chunk.floatChannelData![c],count: n) }
                written += n; stalls = 0
            } else { stalls += 1; if stalls > 100 { throw TakeError(message: "The practice reference could not be rendered.") } }
        }
        return result
    }
    static func mono(_ pcm: AVAudioPCMBuffer, stride step: Int = 1) -> [Float] {
        Swift.stride(from: 0,to: Int(pcm.frameLength),by: step).map { (pcm.floatChannelData![0][$0]+pcm.floatChannelData![1][$0])*0.5 }
    }
    static func mix(_ guitar: AVAudioPCMBuffer, reference: AVAudioPCMBuffer?, gain: Double = 1) -> AVAudioPCMBuffer {
        let count = Int(guitar.frameLength)
        guard count > 0 else { return empty(seconds: 0) }
        let out = AVAudioPCMBuffer(pcmFormat: format,frameCapacity: guitar.frameLength)!
        out.frameLength = guitar.frameLength
        var g = Float(gain), refGain: Float = 0.45, peak: Float = 0
        let refCount = min(count,Int(reference?.frameLength ?? 0))
        for c in 0..<2 {
            let src = guitar.floatChannelData![c], dst = out.floatChannelData![c]
            vDSP_vsmul(src,1,&g,dst,1,vDSP_Length(count))
            if let reference, refCount > 0 {
                vDSP_vsma(reference.floatChannelData![c],1,&refGain,dst,1,dst,1,vDSP_Length(refCount))
            }
            var channelPeak: Float = 0
            vDSP_maxmgv(dst,1,&channelPeak,vDSP_Length(count))
            peak = max(peak,channelPeak)
        }
        if peak > 0.95 {
            var scale = 0.95/peak
            for c in 0..<2 {
                let dst = out.floatChannelData![c]
                vDSP_vsmul(dst,1,&scale,dst,1,vDSP_Length(count))
            }
        }
        return out
    }
}

/// A saved take loaded for listening and analysis. Reads only; the take folder is never modified.
struct TakeComparison {
    let guitar: AVAudioPCMBuffer
    let reference: AVAudioPCMBuffer
    let report: TakeReport
    static func load(_ take: GuitarTake, root: URL) throws -> TakeComparison {
        let folder = take.folder(in: root)
        let reference = try TakePCM.read(folder.appendingPathComponent("reference.wav")), raw = try TakePCM.read(folder.appendingPathComponent("raw.caf"))
        let start = take.rawStart+take.alignmentMS/1000
        let guitar = TakePCM.crop(raw,start: start,duration: take.duration)
        // The second before the reference starts shows what the input sounds like with nobody playing.
        let lead = min(1,start-0.05)
        let noise = lead>=0.25 ? TakePCM.crop(raw,start: start-0.05-lead,duration: lead) : nil
        return TakeComparison(guitar: guitar,reference: reference,report: TakeAnalysis.analyze(guitar,noise: noise,reference: reference,take: take))
    }
    /// `--analyze-take <folder>`: print the report for one saved take.
    static func printReport(folder: URL) throws {
        let take = try JSONDecoder().decode(GuitarTake.self,from: Data(contentsOf: folder.appendingPathComponent("take.json")))
        guard take.duration.isFinite, (0.05...125).contains(take.duration), take.rawStart.isFinite, take.alignmentMS.isFinite, take.speed.isFinite, (0.25...1.25).contains(take.speed) else { throw TakeError(message: "This take's details are out of range.") }
        try take.chart?.validate()
        let loaded = try load(take,root: folder.deletingLastPathComponent())
        print("\(take.title) · \(Int((take.speed*100).rounded()))% · \(take.inputName)\(take.interrupted ? " · interrupted" : "")")
        print(loaded.report.summary)
        print(String(format: "Input peak %.1f dBFS%@",loaded.report.peakDB,loaded.report.clipped ? " · clipped" : ""))
        for (i,note) in loaded.report.notes.enumerated() { print(String(format: "  %d: %@  (chart %.3f s%@)",i+1,note.label,note.note.time/take.speed,note.heardMIDI.map { String(format: ", heard MIDI %.1f",$0) } ?? "")) }
        print("Attacks at: "+loaded.report.attackTimes.map { String(format: "%.3f",$0) }.joined(separator: " "))
    }
}

/// Capture is device-specific; it never changes the Mac's default microphone.
/// Session setup, file writes and timestamp checks all run on one serial queue.
final class GuitarCapture: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let queue = DispatchQueue(label: "local.gloop.capture",qos: .userInitiated)
    private let session = AVCaptureSession()
    private var file: AVAudioFile?
    private var converter: AVAudioConverter?
    private var firstTime: Double?
    private var nextTime: Double?
    private var recordingError: Error?
    private var started: ((Result<Double,Error>) -> Void)?
    private var meterAt = 0.0
    private var runtimeObserver: NSObjectProtocol?
    var meter: ((Float) -> Void)?
    /// Called on the main thread when capture fails after audio had started arriving: the input was
    /// unplugged, dropped samples, or the session reported an error. Nothing more is written after it.
    var onFailure: ((Error) -> Void)?
    var active = false
    override init() {
        super.init()
        runtimeObserver = NotificationCenter.default.addObserver(forName: .AVCaptureSessionRuntimeError,object: session,queue: nil) { [weak self] note in
            let detail = (note.userInfo?[AVCaptureSessionErrorKey] as? Error)?.localizedDescription
            self?.queue.async { if self?.active == true { self?.fail(TakeError(message: "The audio input stopped" + (detail.map { ": " + $0 } ?? ". Check its connection."))) } }
        }
    }
    deinit { if let runtimeObserver { NotificationCenter.default.removeObserver(runtimeObserver) } }
    static func devices() -> [AVCaptureDevice] {
        let types: [AVCaptureDevice.DeviceType]
        if #available(macOS 14.0, *) { types = [.microphone, .external] }
        else { types = [.builtInMicrophone, .externalUnknown] }
        return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .audio, position: .unspecified).devices
    }
    static var hostNow: Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }
    func start(device: AVCaptureDevice, url: URL, completion: @escaping (Result<Double,Error>) -> Void) {
        queue.async {
            do {
                self.firstTime = nil; self.nextTime = nil; self.recordingError = nil; self.converter = nil; self.started = completion
                let input = try AVCaptureDeviceInput(device: device), output = AVCaptureAudioDataOutput()
                self.session.beginConfiguration()
                for input in self.session.inputs { self.session.removeInput(input) }
                for output in self.session.outputs { self.session.removeOutput(output) }
                guard self.session.canAddInput(input), self.session.canAddOutput(output) else { self.session.commitConfiguration(); throw TakeError(message: "This audio input cannot be opened. Check its connection and try again.") }
                self.session.addInput(input); self.session.addOutput(output)
                output.audioSettings = [AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:48000,AVNumberOfChannelsKey:2,AVLinearPCMBitDepthKey:32,AVLinearPCMIsFloatKey:true,AVLinearPCMIsNonInterleaved:true]
                output.setSampleBufferDelegate(self,queue: self.queue)
                self.session.commitConfiguration()
                var settings = TakePCM.format.settings; settings.removeValue(forKey: AVLinearPCMIsNonInterleaved)
                self.file = try AVAudioFile(forWriting: url,settings: settings)
                self.active = true; self.session.startRunning()
                self.queue.asyncAfter(deadline: .now()+5) {
                    if self.started != nil { self.fail(TakeError(message: "No audio arrived from this input. Check USB and select the input again.")) }
                }
            } catch { self.fail(error) }
        }
    }
    private func fail(_ error: Error) {
        guard recordingError == nil else { return }
        recordingError = error
        if let callback = started { started = nil; DispatchQueue.main.async { callback(.failure(error)) } }
        else { DispatchQueue.main.async { [weak self] in self?.onFailure?(error) } }
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard active, recordingError == nil, let file, let description = CMSampleBufferGetFormatDescription(sampleBuffer) else { return }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        let count = CMSampleBufferGetNumSamples(sampleBuffer)
        guard count > 0, let inputPCM = AVAudioPCMBuffer(pcmFormat: format,frameCapacity: AVAudioFrameCount(count)) else { return }
        inputPCM.frameLength = AVAudioFrameCount(count)
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sampleBuffer,at: 0,frameCount: Int32(count),into: inputPCM.mutableAudioBufferList) == noErr else { fail(TakeError(message: "Could not read audio from the selected device.")); return }
        let pcm: AVAudioPCMBuffer
        do { pcm = try TakePCM.captureBuffer(inputPCM,target: file.processingFormat,converter: &converter) }
        catch { fail(error); return }
        var timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if let clock = session.synchronizationClock { timestamp = CMSyncConvertTime(timestamp,from: clock,to: CMClockGetHostTimeClock()) }
        let time = timestamp.seconds
        guard time.isFinite, abs(time-Self.hostNow)<10 else { fail(TakeError(message: "The input returned an invalid audio clock. Reconnect it before recording.")); return }
        if let nextTime, abs(time-nextTime)>0.04 { fail(TakeError(message: "The audio input dropped samples. The partial recording is kept, but timing cannot be scored. Reconnect USB and try again.")); return }
        nextTime = time+Double(count)/format.sampleRate
        do { try file.write(from: pcm) } catch { fail(error); return }
        if firstTime == nil {
            firstTime = time
            if let callback = started { started = nil; DispatchQueue.main.async { callback(.success(time)) } }
        }
        if time-meterAt>0.1, let channels = pcm.floatChannelData {
            meterAt = time
            var peak: Float = 0
            for c in 0..<Int(format.channelCount) { for i in 0..<count { peak = max(peak,abs(channels[c][i])) } }
            DispatchQueue.main.async { [weak self] in self?.meter?(peak) }
        }
    }
    func stop(completion: @escaping (Result<Double,Error>) -> Void) {
        queue.async {
            self.active = false; self.started = nil; self.session.stopRunning(); self.file = nil
            let result: Result<Double,Error> = self.recordingError.map { .failure($0) } ?? self.firstTime.map { .success($0) } ?? .failure(TakeError(message: "No guitar audio was captured."))
            DispatchQueue.main.async { completion(result) }
        }
    }
}
