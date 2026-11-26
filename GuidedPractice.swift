import Foundation

struct PracticeTarget: Codable, Equatable {
    var clip: Clip
    var a: Double
    var b: Double
    var speed: Double
    var pitch: Int
    func matches(_ other: PracticeTarget, includeSpeed: Bool = true) -> Bool {
        clip.path == other.clip.path && abs(a-other.a) < 0.001 && abs(b-other.b) < 0.001 && pitch == other.pitch && (!includeSpeed || abs(speed-other.speed) < 0.0001)
    }
    var valid: Bool { a.isFinite && b.isFinite && speed.isFinite && a >= 0 && b > a && (0.25...1.25).contains(speed) && (-12...12).contains(pitch) }
}
struct GuidedSession: Codable {
    var id = UUID()
    var started = Date()
    var ended: Date?
    var minutes: Int
    var focus: String
    var stage = 0
    var seconds = [0.0,0.0,0.0,0.0]
    var goals: [Double] { (minutes == 10 ? [1.0,3,3,3] : [2.0,6,6,6]).map { $0*60 } }
    var total: Double { seconds.reduce(0,+) }
    var remaining: Double { max(0,goals[stage]-seconds[stage]) }
    var valid: Bool { [10,20].contains(minutes) && (0..<4).contains(stage) && seconds.count == 4 && seconds.enumerated().allSatisfy { $0.element.isFinite && $0.element >= 0 && $0.element <= goals[$0.offset]+0.001 } }
}
struct PracticeCheckResult: Codable {
    var id = UUID()
    var date = Date()
    var target: PracticeTarget
    var clean: [Bool]
    var cleanCount: Int { clean.filter { $0 }.count }
}
/// A result is earned only by rating five distinct, fully completed, fixed-speed takes.
struct PracticeCheck {
    var target: PracticeTarget
    var started = Date()
    private(set) var pending: PracticeLoop?
    private(set) var ratings: [Bool] = []
    private var seen = Set<UUID>()
    var complete: Bool { ratings.count == 5 }
    mutating func receive(_ loop: PracticeLoop) -> Bool {
        guard !complete, pending == nil, loop.date >= started, !seen.contains(loop.id),
              abs(loop.a-target.a) < 0.001, abs(loop.b-target.b) < 0.001,
              abs(loop.lowSpeed-target.speed) < 0.0001, abs(loop.highSpeed-target.speed) < 0.0001 else { return false }
        seen.insert(loop.id); pending = loop; return true
    }
    mutating func rate(clean: Bool) -> Bool {
        guard pending != nil, !complete else { return false }
        ratings.append(clean); pending = nil; return true
    }
    var result: PracticeCheckResult? { complete ? PracticeCheckResult(target: target,clean: ratings) : nil }
}
struct GuidedPracticeData: Codable {
    var version = 1
    var sessions: [GuidedSession] = []
    var checks: [PracticeCheckResult] = []
    func comparison(for target: PracticeTarget) -> [PracticeCheckResult] {
        let matching = checks.filter { $0.target.matches(target) }
        guard let first = matching.first else { return [] }
        return [first] + matching.suffix(3).filter { $0.id != first.id }
    }
    var valid: Bool { version == 1 && sessions.allSatisfy(\.valid) && checks.allSatisfy { $0.target.valid && $0.clean.count == 5 } }
    /// Five-take results are compared by video location; they follow a video that was located again.
    mutating func relocate(from old: String, to new: String) -> Int {
        var count = 0
        for i in checks.indices where checks[i].target.clip.path == old { checks[i].target.clip.path = new; count += 1 }
        return count
    }
}
final class GuidedPractice {
    static let stages = ["Warm up", "Focus on one phrase", "Connect sections", "Play the song"]
    static let guidance = [
        "Play comfortably and settle into the pulse.",
        "Loop one difficult change. Listen for your chosen focus, then take a short hand break.",
        "Include the notes before and after the change. Join adjacent sections for a longer passage.",
        "Play something you enjoy at a comfortable speed. Keep the groove going."
    ]
    var data = GuidedPracticeData()
    var running = false
    var changed = false
    var activeIndex: Int? { data.sessions.lastIndex { $0.ended == nil } }
    var current: GuidedSession? { activeIndex.map { data.sessions[$0] } }
    func start(minutes: Int, focus: String) {
        guard activeIndex == nil else { return }
        data.sessions.append(GuidedSession(minutes: minutes == 10 ? 10 : 20,focus: focus)); running = true; changed = true
    }
    func record(seconds: Double) {
        guard running, seconds.isFinite, seconds > 0, seconds <= 2.1, let i = activeIndex else { return }
        let stage = data.sessions[i].stage
        data.sessions[i].seconds[stage] = min(data.sessions[i].goals[stage],data.sessions[i].seconds[stage]+seconds)
        if data.sessions[i].remaining <= 0 { running = false }
        changed = true
    }
    func next() {
        guard let i = activeIndex else { return }
        if data.sessions[i].stage == 3 { finish() }
        else { data.sessions[i].stage += 1; running = false; changed = true }
    }
    func finish() { if let i = activeIndex { data.sessions[i].ended = Date(); changed = true }; running = false }
}

/// Separate from legacy library/settings/stats. Unknown or unreadable data is never overwritten.
final class GuidedPracticeStore {
    let url: URL?
    var notice: String?
    var blocked = false
    init(url: URL?) { self.url = url }
    func load() -> GuidedPracticeData {
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return GuidedPracticeData() }
        do {
            let data = try JSONDecoder().decode(GuidedPracticeData.self,from: Data(contentsOf: url))
            guard data.valid else { throw NSError(domain: "GLoop Practice",code: 1,userInfo: [NSLocalizedDescriptionKey:"Unsupported or invalid practice-session data."]) }
            return data
        } catch { blocked = true; notice = "Practice-session history could not be read. The original is unchanged; new session results cannot be saved. " + error.localizedDescription; return GuidedPracticeData() }
    }
    @discardableResult func save(_ data: GuidedPracticeData) -> Bool {
        guard let url else { return true }
        guard !blocked, data.valid else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),withIntermediateDirectories: true)
            if let previous = try? Data(contentsOf: url) { try previous.write(to: url.appendingPathExtension("backup"),options: .atomic) }
            try JSONEncoder().encode(data).write(to: url,options: .atomic); notice = nil; return true
        } catch { notice = "Practice-session results could not be saved. " + error.localizedDescription; return false }
    }
}
