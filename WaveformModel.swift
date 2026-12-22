import Foundation
import AVFoundation
import Accelerate

/// A bounded peak envelope, reduced across channels without cancelling opposite phases.
struct WaveformEnvelope {
    let peaks: [Float]
    let duration: Double
    let binDuration: Double
    init(_ pcm: AVAudioPCMBuffer) {
        let frames = Int(pcm.frameLength)
        duration = Double(frames)/pcm.format.sampleRate
        let stride = max(1,(frames+16383)/16384)
        binDuration = Double(stride)/pcm.format.sampleRate
        guard frames > 0, let channels = pcm.floatChannelData else { peaks = []; return }
        var values = [Float](); values.reserveCapacity((frames+stride-1)/stride)
        for start in Swift.stride(from: 0,to: frames,by: stride) {
            let count = min(stride,frames-start)
            var peak: Float = 0
            for c in 0..<Int(pcm.format.channelCount) {
                var value: Float = 0
                vDSP_maxmgv(channels[c]+start,1,&value,vDSP_Length(count))
                if value.isFinite { peak = max(peak,value) }
            }
            values.append(peak)
        }
        peaks = values
    }
}

struct WaveformScale {
    var duration: Double = 0
    var lower: Double = 0
    var upper: Double = 0
    var span: Double { max(0.000001,upper-lower) }
    func time(at fraction: Double) -> Double { lower+min(1,max(0,fraction.isFinite ? fraction : 0))*span }
    func fraction(at time: Double) -> Double { (time-lower)/span }
    mutating func fit() { lower = 0; upper = max(0,duration) }
    mutating func zoom(a: Double,b: Double) {
        let padding = max(0.08,(b-a)*0.2)
        lower = max(0,a-padding); upper = min(duration,b+padding)
    }
    static func selection(_ from: Double,_ to: Double,duration: Double) -> (Double,Double)? {
        guard from.isFinite, to.isFinite, duration.isFinite, duration >= MarkerEdit.minimum else { return nil }
        let a = max(0,min(duration,min(from,to))), b = max(0,min(duration,max(from,to)))
        return MarkerEdit.valid(start: a, end: b) ? (a,b) : nil
    }
}
