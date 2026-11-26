import Foundation

/// Session-only credit. Persisting the mode never restores an unearned speed increase.
struct CleanProgression {
    static let goal = 5
    private(set) var credited: Set<UUID> = []
    private var since = Date()
    var count: Int { credited.count }
    var pending: Bool { count == Self.goal }

    mutating func reset(at date: Date = Date()) { credited.removeAll(); since = date }
    mutating func credit(_ loop: PracticeLoop, settings: ClipSettings, end: Double) {
        guard settings.cleanProgression == true, settings.looping, settings.speed < 1,
              loop.clean, loop.date >= since, count < Self.goal,
              abs(loop.a-settings.a) < 0.001, abs(loop.b-end) < 0.001,
              abs(loop.lowSpeed-settings.speed) < 0.0001,
              abs(loop.highSpeed-settings.speed) < 0.0001 else { return }
        credited.insert(loop.id)
    }
    mutating func undo(_ id: UUID) { credited.remove(id) }
    /// Called only as another full loop starts (including Replay after the play limit).
    mutating func takeIncrease(settings: ClipSettings) -> Double? {
        guard pending, settings.cleanProgression == true, settings.looping, settings.speed < 1 else { return nil }
        reset()
        return min(1, (settings.speed*100+1).rounded()/100)
    }
}
