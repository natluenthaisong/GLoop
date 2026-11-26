import AppKit
import AVFoundation

enum TakeExport {
    static func run(take: GuitarTake, root: URL, to destination: URL, video: Bool, includeReference: Bool, gain: Double, start: Double, end: Double) async throws {
        guard start.isFinite, end.isFinite, start>=0, end<=take.duration+0.01, end-start>=0.1, gain.isFinite, (0.1...8).contains(gain) else { throw TakeError(message: "Choose a valid export range and guitar level.") }
        guard !FileManager.default.fileExists(atPath: destination.path) else { throw TakeError(message: "A file already exists at that location. Choose a different export name.") }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("GLoop-export-"+UUID().uuidString,isDirectory: true)
        try FileManager.default.createDirectory(at: work,withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let folder = take.folder(in: root)
        let raw = try TakePCM.read(folder.appendingPathComponent("raw.caf"))
        let guitar = TakePCM.crop(raw,start: take.rawStart+take.alignmentMS/1000+start,duration: end-start)
        let reference = includeReference ? TakePCM.crop(try TakePCM.read(folder.appendingPathComponent("reference.wav")),start: start,duration: end-start) : nil
        let mixed = TakePCM.mix(guitar,reference: reference,gain: gain)
        let audio = work.appendingPathComponent("audio.wav"); try TakePCM.write(mixed,to: audio)
        try Task.checkCancellation()
        let asset: AVAsset, preset: String, type: AVFileType
        if video {
            let silent = work.appendingPathComponent("cover.mp4")
            try await cover(pcm: mixed,take: take,to: silent)
            let composition = AVMutableComposition(), source = AVURLAsset(url: silent), sound = AVURLAsset(url: audio)
            guard let v = try await source.loadTracks(withMediaType: .video).first, let a = try await sound.loadTracks(withMediaType: .audio).first,
                  let vt = composition.addMutableTrack(withMediaType: .video,preferredTrackID: kCMPersistentTrackID_Invalid), let at = composition.addMutableTrack(withMediaType: .audio,preferredTrackID: kCMPersistentTrackID_Invalid) else { throw TakeError(message: "Could not prepare the sharing video.") }
            let range = CMTimeRange(start: .zero,duration: CMTime(seconds: end-start,preferredTimescale: 48000))
            try vt.insertTimeRange(range,of: v,at: .zero); try at.insertTimeRange(range,of: a,at: .zero)
            asset = composition; preset = AVAssetExportPresetHighestQuality; type = .mp4
        } else { asset = AVURLAsset(url: audio); preset = AVAssetExportPresetAppleM4A; type = .m4a }
        let output = work.appendingPathComponent(video ? "share.mp4" : "share.m4a")
        guard let export = AVAssetExportSession(asset: asset,presetName: preset) else { throw TakeError(message: "This Mac could not create the export.") }
        export.outputURL = output; export.outputFileType = type; export.shouldOptimizeForNetworkUse = true; export.metadata = []
        await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void,Never>) in export.exportAsynchronously { continuation.resume() } }
        },onCancel: { export.cancelExport() })
        try Task.checkCancellation()
        guard export.status == .completed else { throw export.error ?? TakeError(message: "Export did not finish. Your recording is still saved.") }
        // Copy to a sibling first, then rename: incomplete exports never appear as finished files.
        let staging = destination.deletingLastPathComponent().appendingPathComponent(".gloop-"+UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: staging) }
        try FileManager.default.copyItem(at: output,to: staging)
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: staging,to: destination)
    }
    static func cover(pcm: AVAudioPCMBuffer,take: GuitarTake,to url: URL) async throws {
        let size = 720, writer = try AVAssetWriter(outputURL: url,fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video,outputSettings: [AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:size,AVVideoHeightKey:size])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32ARGB,kCVPixelBufferWidthKey as String:size,kCVPixelBufferHeightKey as String:size])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? TakeError(message: "Could not start video export.") }
        writer.startSession(atSourceTime: .zero)
        var pixel: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault,size,size,kCVPixelFormatType_32ARGB,[kCVPixelBufferCGImageCompatibilityKey:true,kCVPixelBufferCGBitmapContextCompatibilityKey:true] as CFDictionary,&pixel)==kCVReturnSuccess, let pixel else { writer.cancelWriting(); throw TakeError(message: "Could not create the export image.") }
        CVPixelBufferLockBaseAddress(pixel,[])
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(pixel),width: size,height: size,bitsPerComponent: 8,bytesPerRow: CVPixelBufferGetBytesPerRow(pixel),space: CGColorSpaceCreateDeviceRGB(),bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) else { CVPixelBufferUnlockBaseAddress(pixel,[]); writer.cancelWriting(); throw TakeError(message: "Could not draw the export image.") }
        context.setFillColor(CGColor(gray: 0.10,alpha: 1)); context.fill(CGRect(x: 0,y: 0,width: size,height: size))
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: context,flipped: false)
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byWordWrapping
        ("Guitar practice" as NSString).draw(in: NSRect(x: 48,y: 578,width: 624,height: 50),withAttributes: [.font:NSFont.systemFont(ofSize: 34,weight: .medium),.foregroundColor:NSColor.white])
        (take.title as NSString).draw(in: NSRect(x: 48,y: 478,width: 624,height: 92),withAttributes: [.font:NSFont.systemFont(ofSize: 25),.foregroundColor:NSColor(white: 0.85,alpha: 1),.paragraphStyle:paragraph])
        (String(format: "%.0f%% speed · %@",take.speed*100,take.date.formatted(date: .abbreviated,time: .omitted)) as NSString).draw(at: NSPoint(x: 48,y: 120),withAttributes: [.font:NSFont.systemFont(ofSize: 20),.foregroundColor:NSColor(white: 0.75,alpha: 1)])
        ("Recorded with GLoop" as NSString).draw(at: NSPoint(x: 48,y: 75),withAttributes: [.font:NSFont.systemFont(ofSize: 18),.foregroundColor:NSColor(white: 0.7,alpha: 1)])
        NSGraphicsContext.restoreGraphicsState()
        context.setStrokeColor(CGColor(red: 0.66,green: 0.78,blue: 0.94,alpha: 1)); context.setLineWidth(2)
        for x in 0..<300 {
            let lo = x*Int(pcm.frameLength)/300, hi = min(Int(pcm.frameLength),max(lo+1,(x+1)*Int(pcm.frameLength)/300))
            var peak: Float = 0
            for i in lo..<hi { peak = max(peak,abs(pcm.floatChannelData![0][i]),abs(pcm.floatChannelData![1][i])) }
            let h = max(1,Double(peak)*130)
            context.move(to: CGPoint(x: Double(60+x*2),y: 335-h)); context.addLine(to: CGPoint(x: Double(60+x*2),y: 335+h))
        }
        context.strokePath(); CVPixelBufferUnlockBaseAddress(pixel,[])
        let duration = Double(pcm.frameLength)/TakePCM.rate, frames = Int(ceil(duration*30))
        do {
            for frame in 0..<frames {
                try Task.checkCancellation()
                while !input.isReadyForMoreMediaData {
                    try Task.checkCancellation()
                    guard writer.status == .writing else { throw writer.error ?? TakeError(message: "Video export stopped.") }
                    try await Task.sleep(nanoseconds: 2_000_000)
                }
                guard adaptor.append(pixel,withPresentationTime: CMTime(value: Int64(frame),timescale: 30)) else { throw writer.error ?? TakeError(message: "Could not write the sharing video.") }
            }
            input.markAsFinished(); writer.endSession(atSourceTime: CMTime(seconds: duration,preferredTimescale: 48000))
            await withCheckedContinuation { (continuation: CheckedContinuation<Void,Never>) in writer.finishWriting { continuation.resume() } }
            guard writer.status == .completed else { throw writer.error ?? TakeError(message: "Video export did not finish.") }
        } catch { writer.cancelWriting(); throw error }
    }
}
