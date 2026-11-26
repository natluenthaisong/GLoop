import Foundation

func guidedPracticeTests() throws {
    let routine = GuidedPractice()
    routine.start(minutes: 20,focus: "Shuffle feel & muting")
    routine.record(seconds: 1); routine.running = false; routine.record(seconds: 1)
    precondition(routine.current?.total == 1)
    routine.running = true
    for _ in 0..<150 { routine.record(seconds: 1) }
    precondition(routine.current?.total == 120 && !routine.running && routine.current?.stage == 0)
    routine.next(); precondition(routine.current?.stage == 1 && !routine.running)
    routine.running = true; routine.record(seconds: .nan); routine.record(seconds: 10)
    precondition(routine.current?.total == 120)
    routine.record(seconds: 1); routine.finish()
    precondition(routine.current == nil && routine.data.sessions[0].total == 121)
    routine.start(minutes: 10,focus: "Timing")
    precondition(routine.current?.goals == [60,180,180,180])
    let clip = Clip(title: "Test",song: "Test",path: "/fixture.mp4",duration: 5)
    let target = PracticeTarget(clip: clip,a: 1,b: 3,speed: 0.65,pitch: 0)
    let date = Date(timeIntervalSince1970: 100)
    var check = PracticeCheck(target: target,started: date)
    func loop(_ n: Int) -> PracticeLoop { PracticeLoop(date: date.addingTimeInterval(Double(n)),a: 1,b: 3,lowSpeed: 0.65,highSpeed: 0.65) }
    precondition(!check.rate(clean: true))
    precondition(!check.receive(loop(-1)))
    var wrong = loop(1); wrong.highSpeed = 0.7
    precondition(!check.receive(wrong))
    wrong = loop(1); wrong.a = 0
    precondition(!check.receive(wrong))
    let first = loop(1)
    precondition(check.receive(first) && !check.receive(loop(2)))
    precondition(check.rate(clean: true) && !check.rate(clean: true) && !check.receive(first))
    for n in 2...5 { precondition(check.receive(loop(n))); precondition(check.rate(clean: n != 3)) }
    precondition(check.result?.cleanCount == 4 && check.complete && !check.receive(loop(6)))
    var other = target; other.speed = 0.66
    precondition(!target.matches(other) && target.matches(other,includeSpeed: false))
    other = target; other.pitch = 1; precondition(!target.matches(other,includeSpeed: false))
    other = target; other.b = 4; precondition(!target.matches(other,includeSpeed: false))
    routine.data.checks.append(check.result!)
    var history = GuidedPracticeData()
    for _ in 0..<5 { history.checks.append(PracticeCheckResult(target: target,clean: [true,true,false,true,true])) }
    let comparisons = history.comparison(for: target)
    precondition(comparisons.count == 4 && comparisons.first?.id == history.checks.first?.id && comparisons.last?.id == history.checks.last?.id)
    let stat = PracticeStats(); stat.select(clip); stat.prepare(a: 1,b: 3,position: 1,speed: 0.65)
    _ = stat.sample(wall: 0,media: 1,running: true,speed: 0.65)
    _ = stat.sample(wall: 1,media: 1.65,running: true,speed: 0.65)
    _ = stat.sample(wall: 2,media: 2.3,running: true,speed: 0.65)
    _ = stat.sample(wall: 3,media: 2.95,running: true,speed: 0.65)
    _ = stat.sample(wall: 3.08,media: 3,running: true,speed: 0.65)
    stat.boundary(speed: 0.65)
    precondition(stat.latestLoop != nil)
    stat.markCheckRating(true)
    precondition(stat.latestLoop?.clean == true && !stat.canUndoClean && !stat.undoCleanMark() && !stat.markClean(false))
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("GLoop-guided-"+UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("GuidedPractice.json")
    let store = GuidedPracticeStore(url: url)
    precondition(store.save(routine.data))
    let loaded = store.load(); precondition(loaded.sessions.count == 2 && loaded.checks[0].cleanCount == 4)
    let restarted = GuidedPractice(); restarted.data = loaded
    precondition(!restarted.running && restarted.current?.minutes == 10)
    precondition(store.save(routine.data) && FileManager.default.fileExists(atPath: url.appendingPathExtension("backup").path))
    let bad = Data("unreadable history".utf8); try bad.write(to: url)
    let blocked = GuidedPracticeStore(url: url); _ = blocked.load()
    precondition(blocked.blocked && !blocked.save(routine.data))
    let preserved = try Data(contentsOf: url); precondition(preserved == bad)
    print("PASS: playback-only routine time, pause, stage caps, early finish, resume, five distinct rated takes, speed/pitch/range comparison, persistence and unreadable-data protection")
}
