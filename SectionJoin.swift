import Foundation
import AVFoundation

struct SectionJoinError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct SectionJoinPlan {
    let clips: [Clip]
    var duration: Double { clips.reduce(0) { $0 + $1.duration } }
    var title: String {
        let first = String(clips.first!.title.prefix(while: { $0.isNumber }))
        let last = String(clips.last!.title.prefix(while: { $0.isNumber }))
        if !first.isEmpty && !last.isEmpty { return "\(first)–\(last) · Joined sections" }
        return "Joined: \(clips.first!.title) → \(clips.last!.title)"
    }
    init(sections: [Clip], first: Int, last: Int) throws {
        guard sections.indices.contains(first), sections.indices.contains(last), last > first else {
            throw SectionJoinError(message: "Choose an ending section after the starting section.")
        }
        let range = Array(sections[first...last])
        guard Set(range.map(\.song)).count == 1, Set(range.map(\.path)).count == range.count else {
            throw SectionJoinError(message: "Choose different sections from the same song.")
        }
        guard range.allSatisfy({ $0.duration.isFinite && $0.duration > 0 }), range.reduce(0, { $0 + $1.duration }) <= 1200 else {
            throw SectionJoinError(message: "Choose a passage up to 20 minutes long.")
        }
        clips = range
    }
    static func sections(in clips: [Clip], song: String) -> [Clip] {
        clips.filter { $0.song == song && $0.joinedFrom == nil }
    }
}

/// One media file means the existing buffered player can loop the entire passage
/// without stopping to load each section. No input file or per-clip setting is edited.
final class SectionJoinExporter {
    private var task: Task<Void, Never>?
    private var session: AVAssetExportSession?
    private(set) var busy = false
    func cancel() { task?.cancel(); session?.cancelExport() }

    func export(_ plan: SectionJoinPlan, to destination: URL, completion: @escaping (Result<Double, Error>) -> Void) {
        guard !busy else { completion(.failure(SectionJoinError(message: "A join is already running."))); return }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            completion(.failure(SectionJoinError(message: "Choose a new filename. Existing files are never replaced."))); return
        }
        busy = true
        task = Task { @MainActor in
            let temporary = destination.deletingLastPathComponent().appendingPathComponent(".GLoop-join-\(UUID().uuidString).mp4")
            defer { try? FileManager.default.removeItem(at: temporary); self.session = nil; self.task = nil; self.busy = false }
            do {
                let composition = AVMutableComposition()
                guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
                      let audio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                    throw SectionJoinError(message: "Could not prepare the joined video.")
                }
                var cursor = CMTime.zero
                var geometry: CGSize?
                var transform: CGAffineTransform?
                for clip in plan.clips {
                    try Task.checkCancellation()
                    guard FileManager.default.fileExists(atPath: clip.path) else {
                        throw SectionJoinError(message: "“\(clip.title)” is missing. Put it back at its saved location before joining.")
                    }
                    let asset = AVURLAsset(url: URL(fileURLWithPath: clip.path))
                    guard let v = try await asset.loadTracks(withMediaType: .video).first,
                          let a = try await asset.loadTracks(withMediaType: .audio).first else {
                        throw SectionJoinError(message: "“\(clip.title)” needs both video and audio. Convert it to MP4 first.")
                    }
                    let size = try await v.load(.naturalSize), orientation = try await v.load(.preferredTransform)
                    if let geometry, let transform, geometry != size || transform != orientation {
                        throw SectionJoinError(message: "These sections have different video sizes or orientations. Join sections from the same source video.")
                    }
                    geometry = size; transform = orientation; video.preferredTransform = orientation
                    // Use the shared playable range, excluding container/AAC padding.
                    let range = CMTimeRangeGetIntersection(try await v.load(.timeRange), otherRange: try await a.load(.timeRange))
                    guard range.duration.seconds.isFinite, range.duration.seconds > 0,
                          cursor.seconds + range.duration.seconds <= 1200 else {
                        throw SectionJoinError(message: "The selected video ranges must be playable and total no more than 20 minutes.")
                    }
                    try video.insertTimeRange(range, of: v, at: cursor)
                    try audio.insertTimeRange(range, of: a, at: cursor)
                    cursor = cursor + range.duration
                }
                try Task.checkCancellation()
                guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality), export.supportedFileTypes.contains(.mp4) else {
                    throw SectionJoinError(message: "These videos cannot be joined as MP4. Convert them to MP4 first.")
                }
                self.session = export
                export.outputURL = temporary; export.outputFileType = .mp4; export.shouldOptimizeForNetworkUse = true
                await export.export()
                try Task.checkCancellation()
                guard export.status == .completed else { throw export.error ?? SectionJoinError(message: "Joining failed. Check the files and available disk space, then try again.") }
                try FileManager.default.moveItem(at: temporary, to: destination)
                completion(.success(cursor.seconds))
            } catch { completion(.failure(error)) }
        }
    }
}
