import Foundation

@MainActor enum SectionJoinTests {
    static func run(_ files: [String], output: URL) async throws {
        let clips = files.enumerated().map { Clip(title: "Section \($0.offset + 1)", song: "Fixture", path: $0.element, duration: 1) }
        let plan = try SectionJoinPlan(sections: clips, first: 0, last: clips.count - 1)
        precondition(plan.clips.map(\.path) == files)
        for (a, b) in [(0, 0), (1, 0), (-1, 1), (0, clips.count)] {
            do { _ = try SectionJoinPlan(sections: clips, first: a, last: b); preconditionFailure("Invalid range accepted") } catch {}
        }
        var mixed = clips; mixed[1].song = "Different"
        do { _ = try SectionJoinPlan(sections: mixed, first: 0, last: 1); preconditionFailure("Mixed songs accepted") } catch {}
        var joined = clips[0]; joined.joinedFrom = files
        precondition(SectionJoinPlan.joinableSongs(in: clips + [joined, mixed[1]]) == ["Fixture": clips])
        let legacy = Data(#"{"title":"Old clip","song":"Old song","path":"/clip.mp4","duration":1}"#.utf8)
        let oldClip = try JSONDecoder().decode(Clip.self, from: legacy)
        precondition(oldClip.joinedFrom == nil)
        let restored = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(joined))
        precondition(restored.joinedFrom == files)
        let sourceBytes = try files.map { try Data(contentsOf: URL(fileURLWithPath: $0)) }
        func runExport(_ p: SectionJoinPlan, _ url: URL) async -> Result<Double, Error> {
            let exporter = SectionJoinExporter()
            return await withCheckedContinuation { continuation in
                exporter.export(p, to: url) { result in continuation.resume(returning: result) }
            }
        }
        let duration = try await runExport(plan, output).get()
        precondition(abs(duration - Double(files.count)) < 0.15)
        if case .success = await runExport(plan, output) { preconditionFailure("Overwrote existing output") }
        var missing = clips; missing[1].path = output.path + ".missing"
        let bad = try SectionJoinPlan(sections: missing, first: 0, last: missing.count - 1)
        let failedURL = output.appendingPathExtension("failed.mp4")
        if case .success = await runExport(bad, failedURL) { preconditionFailure("Missing input accepted") }
        precondition(!FileManager.default.fileExists(atPath: failedURL.path))
        let cancelURL = output.appendingPathExtension("cancelled.mp4")
        let exporter = SectionJoinExporter()
        let cancelled: Result<Double, Error> = await withCheckedContinuation { continuation in
            exporter.export(plan, to: cancelURL) { continuation.resume(returning: $0) }; exporter.cancel()
        }
        if case .success = cancelled { preconditionFailure("Cancelled join completed") }
        precondition(!FileManager.default.fileExists(atPath: cancelURL.path))
        for (file, bytes) in zip(files, sourceBytes) { let actual = try Data(contentsOf: URL(fileURLWithPath: file)); precondition(actual == bytes) }
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: output.deletingLastPathComponent().path)
        precondition(!leftovers.contains(where: { $0.hasPrefix(".GLoop-join-") }))
        print("PASS: range selection, ordering, legacy persistence, native join, overwrite protection, missing input, cancellation, cleanup and unchanged sources")
    }
}
