import Foundation

struct Clip: Codable, Equatable {
    var title: String
    var song: String
    var path: String
    var duration: Double
    var joinedFrom: [String]? = nil
}
struct ClipSettings: Codable {
    var speed: Double = 0.75
    var a: Double = 0
    var b: Double? = nil
    var looping: Bool = true
    static let repeatTargets = [0, 5, 10, 30, 50]
    static let defaultTarget = 30
    var target: Int = ClipSettings.defaultTarget
    var autoIncrease: Bool? = nil
    var speedStep: Int? = nil
    var cleanProgression: Bool? = nil
    var metronomeEnabled: Bool? = nil
    var clickVolume: Double? = nil
    var beatAnchor: Double? = nil
    var increasePoints: Int { speedStep == 1 ? 1 : 5 }
    var bpm: Double? = nil
    var bpmNote: String? = nil
    var pitchSemitones: Int? = nil
    var pitchShift: Int { min(12,max(-12,pitchSemitones ?? 0)) }
    var nextLoopSpeed: Double { cleanProgression != true && autoIncrease == true && speed < 1 ? min(1, (speed * 100 + Double(increasePoints)).rounded() / 100) : speed }
}
struct SavedState: Codable {
    var settings: [String: ClipSettings] = [:]
    var imports: [Clip] = []
    var lastPath: String? = nil
    var volume: Int32 = 55
    var hiddenPaths: [String]? = nil
}
extension ClipSettings {
    func normalized(duration: Double = 0) -> ClipSettings {
        var copy = self
        copy.pitchSemitones = pitchSemitones.map { min(12,max(-12,$0)) }
        copy.speed = speed.isFinite ? min(1.25, max(0.25, speed)) : 0.75
        copy.a = a.isFinite ? min(86400, max(0, a)) : 0
        let limit = duration.isFinite && duration > 0 ? min(duration, 86400) : 86400
        if !MarkerEdit.valid(start: copy.a, end: limit) { copy.a = 0 }
        if let b {
            let end = min(b, limit)
            copy.b = b.isFinite && b <= 86400 && MarkerEdit.valid(start: copy.a, end: end) ? end : nil
        }
        if copy.cleanProgression == true { copy.autoIncrease = false }
        copy.target = Self.repeatTargets.contains(target) ? target : Self.defaultTarget
        copy.speedStep = speedStep == 1 ? 1 : 5
        if let bpm, !bpm.isFinite || !(20...400).contains(bpm) { copy.bpm = nil; copy.metronomeEnabled = false }
        if let clickVolume { copy.clickVolume = clickVolume.isFinite ? min(1, max(0, clickVolume)) : 0.3 }
        if let beatAnchor, !beatAnchor.isFinite || beatAnchor < 0 || beatAnchor > 86400 { copy.beatAnchor = nil }
        return copy
    }
}
extension Array where Element == Clip {
    mutating func relocate(from old: String, to new: String, duration: Double?) {
        for i in indices {
            if self[i].path == old {
                self[i].path = new
                if let duration, duration.isFinite, duration > 0 { self[i].duration = duration }
            }
            if let sources = self[i].joinedFrom { self[i].joinedFrom = sources.map { $0 == old ? new : $0 } }
        }
    }
}
extension SavedState {
    /// A video was found at a new location. Its library entry, its settings and anything else that names
    /// the old location follow it, so the section keeps its loop, speed, tempo and pitch.
    mutating func relocate(from old: String, to new: String, duration: Double? = nil) {
        guard old != new else { return }
        imports.relocate(from: old, to: new, duration: duration)
        // The located section's own settings win over anything remembered for the new location.
        if let moved = settings.removeValue(forKey: old) { settings[new] = moved }
        if lastPath == old { lastPath = new }
        hiddenPaths?.removeAll { $0 == new }
    }
}
enum StateStore {
    static func load(_ url: URL) throws -> SavedState {
        var state = try JSONDecoder().decode(SavedState.self, from: Data(contentsOf: url))
        state.volume = min(100, max(0, state.volume))
        state.settings = state.settings.mapValues { $0.normalized() }
        var paths = Set<String>()
        state.imports = state.imports.filter { $0.path.hasPrefix("/") && paths.insert($0.path).inserted }.map {
            var clip = $0; if !clip.duration.isFinite || clip.duration < 0 { clip.duration = 0 }; return clip
        }
        return state
    }
    static func save(_ state: SavedState, to url: URL) throws {
        let data = try JSONEncoder().encode(state)
        // Preserve a readable prior version before replacing it atomically.
        if let previous = try? Data(contentsOf: url), (try? JSONDecoder().decode(SavedState.self, from: previous)) != nil {
            try previous.write(to: url.deletingPathExtension().appendingPathExtension("backup.json"), options: .atomic)
        }
        try data.write(to: url, options: .atomic)
    }
    static func selfTest() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("GLoop-state-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("State.json")
        var state = SavedState(); state.settings["clip"] = ClipSettings(speed: 500, a: 999, b: 1000, target: -5, bpm: 1)
        try save(state, to: url)
        let restored = try load(url).settings["clip"]!.normalized(duration: 10)
        precondition(restored.speed == 1.25 && restored.a == 0 && restored.b == 10 && restored.target == 30 && restored.bpm == nil)
        state.volume = 25; try save(state, to: url)
        let previous = try load(folder.appendingPathComponent("State.backup.json"))
        precondition(previous.volume == 55)
        try Data("broken".utf8).write(to: url)
        do { _ = try load(url); preconditionFailure("Corrupt settings accepted") } catch is DecodingError {}
        // A located video keeps everything saved for its section, through a save and a reload.
        var library = SavedState()
        library.imports = [Clip(title: "1 · Intro",song: "Song",path: "/old/intro.mp4",duration: 10),Clip(title: "2 · Verse",song: "Song",path: "/old/verse.mp4",duration: 12),
                           Clip(title: "1–2 · Joined sections",song: "Song",path: "/joined.mp4",duration: 22,joinedFrom: ["/old/intro.mp4","/old/verse.mp4"])]
        library.settings["/old/intro.mp4"] = ClipSettings(speed: 0.6,a: 1,b: 4,bpm: 120,pitchSemitones: -1)
        library.settings["/old/verse.mp4"] = ClipSettings(speed: 0.9)
        library.settings["/new/intro.mp4"] = ClipSettings(speed: 1)
        library.lastPath = "/old/intro.mp4"; library.hiddenPaths = ["/new/intro.mp4","/other.mp4"]
        library.relocate(from: "/old/intro.mp4",to: "/new/intro.mp4",duration: 10.02)
        try save(library,to: url)
        let moved = try load(url)
        precondition(moved.imports.map(\.path) == ["/new/intro.mp4","/old/verse.mp4","/joined.mp4"] && moved.imports[0].title == "1 · Intro" && moved.imports[0].duration == 10.02,"The library entry follows the video")
        precondition(moved.settings["/old/intro.mp4"] == nil && moved.settings["/new/intro.mp4"]?.speed == 0.6 && moved.settings["/new/intro.mp4"]?.b == 4 && moved.settings["/new/intro.mp4"]?.bpm == 120 && moved.settings["/new/intro.mp4"]?.pitchShift == -1,"The section's settings follow the video")
        precondition(moved.settings["/old/verse.mp4"]?.speed == 0.9 && moved.lastPath == "/new/intro.mp4" && moved.hiddenPaths == ["/other.mp4"] && moved.imports[2].joinedFrom == ["/new/intro.mp4","/old/verse.mp4"],"Other sections are untouched and references are updated")
        var stats = PracticeStatsData()
        stats.sessions = [PracticeSession(clip: library.imports[1],started: Date(),ended: Date()),PracticeSession(clip: Clip(title: "1 · Intro",song: "Song",path: "/old/intro.mp4",duration: 10),started: Date(),ended: Date())]
        precondition(stats.relocate(from: "/old/intro.mp4",to: "/new/intro.mp4") == 1 && stats.sessions.map(\.clip.path) == ["/old/verse.mp4","/new/intro.mp4"],"Practice history stays with the located section")
        var checks = GuidedPracticeData()
        checks.checks = [PracticeCheckResult(target: PracticeTarget(clip: Clip(title: "1 · Intro",song: "Song",path: "/old/intro.mp4",duration: 10),a: 1,b: 4,speed: 0.6,pitch: 0),clean: [true,true,false,true,true])]
        precondition(checks.relocate(from: "/old/intro.mp4",to: "/new/intro.mp4") == 1 && checks.checks[0].target.clip.path == "/new/intro.mp4" && checks.valid,"Five-take results stay with the located section")
        print("PASS: setting normalization, persistence, readable backup, corruption detection, and a located video keeping its settings and history")
    }
}
struct LoopCounter {
    var completed = 0
    var finished = false
    mutating func reset() { completed = 0; finished = false }
    mutating func boundary(looping: Bool, target: Int) -> Bool {
        guard !finished else { return false }
        completed += 1
        if !looping || (target > 0 && completed >= target) { finished = true; return false }
        return true
    }
}
func stamp(_ seconds: Double, precise: Bool = false) -> String {
    let t = max(0, seconds.isFinite ? seconds : 0)
    // Round before splitting minutes and seconds so 59.9998 displays as 1:00.000.
    if precise {
        let ms = Int((t * 1000).rounded())
        return String(format: "%d:%02d.%03d", ms / 60000, (ms / 1000) % 60, ms % 1000)
    }
    return String(format: "%d:%02d", Int(t) / 60, Int(t) % 60)
}
func parseStamp(_ value: String) -> Double? {
    let bits = value.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", omittingEmptySubsequences: false)
    guard (1...3).contains(bits.count) else { return nil }
    var total = 0.0
    for (i, bit) in bits.enumerated() {
        guard let n = Double(bit), n.isFinite, n >= 0, (i == 0 || n < 60) else { return nil }
        total = total * 60 + n
    }
    return total.isFinite ? total : nil
}
func runCoreTests() {
    var c = LoopCounter()
    for i in 1...30 { precondition(c.boundary(looping: true, target: 30) == (i < 30)) }
    precondition(c.completed == 30 && c.finished)
    precondition(!c.boundary(looping: true, target: 30) && c.completed == 30)
    c.reset()
    for _ in 0..<100 { precondition(c.boundary(looping: true, target: 0)) }
    precondition(!c.finished)
    c.reset(); precondition(!c.boundary(looping: false, target: 30))
    precondition(parseStamp("1:02.500") == 62.5)
    precondition(parseStamp("1:99") == nil && parseStamp("nan") == nil && parseStamp("-1") == nil)
    let state = SavedState(settings: ["clip": ClipSettings(speed: 0.65, a: 1.5, b: 5.5, looping: true, target: 10)])
    let copy = try! JSONDecoder().decode(SavedState.self, from: JSONEncoder().encode(state))
    precondition(copy.settings["clip"]?.a == 1.5 && copy.settings["clip"]?.target == 10)
    let legacy = try! JSONDecoder().decode(ClipSettings.self, from: Data(#"{"speed":0.65,"a":1.5,"b":5.5,"looping":true,"target":10}"#.utf8))
    precondition(legacy.speed == 0.65 && legacy.autoIncrease != true && legacy.pitchShift == 0)
    for shift in [-12,-1,0,1,12] {
        var pitched = legacy; pitched.pitchSemitones = shift
        let restored = try! JSONDecoder().decode(ClipSettings.self,from: JSONEncoder().encode(pitched))
        precondition(restored.pitchShift == shift && restored.speed == legacy.speed && restored.a == legacy.a && restored.b == legacy.b)
    }
    var bounded = legacy; bounded.pitchSemitones = 999
    precondition(bounded.normalized().pitchShift == 12)
    bounded.pitchSemitones = -999; precondition(bounded.normalized().pitchShift == -12)
    var ramp = ClipSettings(speed: 0.90, autoIncrease: true)
    precondition(ramp.nextLoopSpeed == 0.95)
    ramp.speed = ramp.nextLoopSpeed; precondition(ramp.nextLoopSpeed == 1)
    ramp.speed = 1; precondition(ramp.nextLoopSpeed == 1)
    ramp.speed = 1.1; precondition(ramp.nextLoopSpeed == 1.1)
    ramp.autoIncrease = false; ramp.speed = 0.75; precondition(ramp.nextLoopSpeed == 0.75)
    ramp.autoIncrease = true; ramp.speedStep = 1; ramp.speed = 0.75
    for expected in [0.76,0.77,0.78,0.79,0.80] { ramp.speed = ramp.nextLoopSpeed; precondition(abs(ramp.speed-expected)<0.0001) }
    ramp.speed = 0.99; precondition(ramp.nextLoopSpeed == 1)
    precondition(legacy.increasePoints == 5 && legacy.metronomeEnabled != true)
    print("PASS: 1% increments, legacy 5% default,  speed progression, cap, disabled mode, legacy settings, pitch persistence/bounds, repeat count, unlimited mode, single play, time parsing, and settings persistence")
}

/// What typing in the A and B fields means. AppKit also commits a field when focus merely leaves it,
/// so text that still shows the current markers must not count as an edit.
enum MarkerEdit: Equatable {
    case invalid
    case unchanged
    /// A nil `b` still means the end of the clip.
    case changed(a: Double, b: Double?)
    static let minimum = 0.15
    static func valid(start: Double, end: Double) -> Bool {
        // Allow floating point subtraction error when the span is exactly 150 ms.
        start.isFinite && end.isFinite && start >= 0 && end - start >= minimum - 1e-10
    }

    static func read(a aText: String, b bText: String, a: Double, b: Double?, duration: Double) -> MarkerEdit {
        guard let newA = parseStamp(aText), let newB = parseStamp(bText), newB <= duration + 0.02 else { return .invalid }
        // Keep sub-millisecond precision on untouched fields, including an implicit clip end.
        let start = abs(newA - a) <= 0.00051 ? a : newA
        let end = abs(newB - (b ?? duration)) <= 0.00051 ? b : min(newB, duration)
        if start == a && end == b { return .unchanged }
        guard valid(start: start, end: end ?? duration) else { return .invalid }
        return .changed(a: start, b: end)
    }

    static func nudged(_ time: Double, by delta: Double, duration: Double) -> Double {
        min(duration, max(0, ((time + delta) * 1000).rounded() / 1000))
    }
    static func selfTest() {
        func shown(_ value: Double) -> String { stamp(value,precise: true) }
        func precondition(_ condition: Bool, _ message: String) { if !condition { fputs("FAIL: \(message)\n",stderr); exit(1) } }
        // A whole clip whose length is not a round millisecond, as decoded audio rarely is.
        precondition(shown(59.9998) == "1:00.000" && parseStamp(shown(3599.9998)) == 3600, "Rounding into the next minute must yield a readable time")
        precondition(parseStamp("1e308:01") == nil, "Time arithmetic must not overflow")
        precondition(read(a: "1", b: "1.150", a: 0, b: nil, duration: 2) == .changed(a: 1, b: 1.15), "Exactly 150 ms is valid")
        precondition(read(a: "1", b: "1.151", a: 0, b: nil, duration: 1.14) == .invalid, "Clamping B must not produce a short loop")
        precondition(nudged(1.1, by: 0.05, duration: 1.1498) == 1.1498, "An arrow key cannot move B past the exact clip end")
        let short = ClipSettings(a: 1, b: 1.15)
        precondition(short.normalized().normalized(duration: 1.15).a == 1 && short.normalized(duration: 1.15).b == 1.15, "Minimum-length loops survive normalization")
        precondition(ClipSettings(a: 1, b: 1.149).normalized().b == nil, "Shorter loops are rejected")
        precondition(ClipSettings.repeatTargets.allSatisfy { ClipSettings(target: $0).normalized().target == $0 }, "All menu targets must persist")
        let duration = 8.091416
        precondition(read(a: shown(0),b: shown(duration),a: 0,b: nil,duration: duration) == .unchanged,"Tabbing through an untouched whole-clip range must change nothing")
        precondition(read(a: shown(1.23456),b: shown(4.56789),a: 1.23456,b: 4.56789,duration: duration) == .unchanged,"Tabbing through an untouched phrase must change nothing")
        precondition(read(a: "0:01.000",b: shown(duration),a: 0,b: nil,duration: duration) == .changed(a: 1,b: nil),"Typing a new A keeps B at the end of the clip")
        precondition(read(a: shown(1.23456),b: "0:06.000",a: 1.23456,b: 4.56789,duration: duration) == .changed(a: 1.23456,b: 6),"Typing a new B keeps the exact A")
        precondition(read(a: shown(0),b: "0:05.000",a: 0,b: nil,duration: duration) == .changed(a: 0,b: 5),"Typing a new B sets the phrase end")
        precondition(read(a: "0:05.000",b: "0:05.100",a: 0,b: nil,duration: duration) == .invalid && read(a: "x",b: "0:02",a: 0,b: nil,duration: duration) == .invalid && read(a: "0:00",b: "0:09",a: 0,b: nil,duration: duration) == .invalid,"Too-short, unreadable and out-of-range entries are rejected")
        print("PASS: unchanged A/B fields are not edits; typed markers, rounding and invalid entries")
    }
}

/// Preferences. With GLOOP_SUPPORT_DIR set, they live in a separate domain named after that folder,
/// so a test run never reads or writes the personal `local.gloop.player` preferences.
let appDefaults: UserDefaults = {
    guard let folder = ProcessInfo.processInfo.environment["GLOOP_SUPPORT_DIR"] else { return .standard }
    let name = "local.gloop.player.test-" + String(URL(fileURLWithPath: folder).standardizedFileURL.path.utf8.reduce(UInt64(5381)) { ($0 << 5) &+ $0 &+ UInt64($1) },radix: 36)
    return UserDefaults(suiteName: name) ?? .standard
}()
