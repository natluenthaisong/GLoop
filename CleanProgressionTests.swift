import Foundation

func cleanProgressionTests() throws {
    var progress = CleanProgression()
    let start = Date(timeIntervalSince1970: 100)
    progress.reset(at: start)
    var settings = ClipSettings(speed: 0.75, a: 1, b: 3, cleanProgression: true)
    func loop(_ n: Int, speed: Double = 0.75) -> PracticeLoop {
        PracticeLoop(date: start.addingTimeInterval(Double(n)),a: 1,b: 3,lowSpeed: speed,highSpeed: speed,clean: true)
    }
    let first = loop(1)
    progress.credit(first,settings: settings,end: 3)
    progress.credit(first,settings: settings,end: 3)
    precondition(progress.count == 1, "Repeated C must not earn duplicate credit")
    var wrong = loop(2); wrong.highSpeed = 0.8
    progress.credit(wrong,settings: settings,end: 3)
    wrong = loop(2); wrong.a = 0
    progress.credit(wrong,settings: settings,end: 3)
    wrong = loop(2); wrong.clean = false
    progress.credit(wrong,settings: settings,end: 3)
    progress.credit(loop(-1),settings: settings,end: 3)
    precondition(progress.count == 1, "Mixed speeds, other ranges and old or unmarked loops must not count")
    for n in 2...4 { progress.credit(loop(n),settings: settings,end: 3) }
    precondition(progress.takeIncrease(settings: settings) == nil && progress.count == 4)
    let fifth = loop(5)
    progress.credit(fifth,settings: settings,end: 3)
    precondition(progress.pending && settings.speed == 0.75, "Fifth mark queues, never changes rate immediately")
    progress.undo(fifth.id)
    precondition(!progress.pending && progress.count == 4 && progress.takeIncrease(settings: settings) == nil)
    progress.credit(fifth,settings: settings,end: 3)
    settings.speed = progress.takeIncrease(settings: settings)!
    precondition(settings.speed == 0.76 && progress.count == 0)
    progress.undo(first.id)
    precondition(settings.speed == 0.76, "Undo does not change a speed already applied")
    progress.reset(at: start); settings.speed = 0.99
    for n in 1...5 { progress.credit(loop(n,speed: 0.99),settings: settings,end: 3) }
    precondition(progress.takeIncrease(settings: settings) == 1)
    progress.reset(at: start); settings.speed = 1
    for n in 1...5 { progress.credit(loop(n,speed: 1),settings: settings,end: 3) }
    precondition(progress.count == 0 && progress.takeIncrease(settings: settings) == nil)
    settings.speed = 0.75; settings.looping = false
    progress.credit(first,settings: settings,end: 3); precondition(progress.count == 0)
    settings.looping = true; settings.cleanProgression = false
    progress.credit(first,settings: settings,end: 3); precondition(progress.count == 0)
    let old = try JSONDecoder().decode(ClipSettings.self,from: Data(#"{"speed":0.75,"a":0,"looping":true,"target":30,"autoIncrease":true}"#.utf8))
    precondition(old.cleanProgression != true && old.nextLoopSpeed == 0.8)
    settings.cleanProgression = true; settings.autoIncrease = true
    precondition(settings.normalized().autoIncrease == false && settings.nextLoopSpeed == settings.speed)
    let restored = try JSONDecoder().decode(ClipSettings.self,from: JSONEncoder().encode(settings))
    precondition(restored.cleanProgression == true)
    progress.reset(at: start); progress.credit(first,settings: settings,end: 3)
    progress.reset(at: start.addingTimeInterval(10)); progress.credit(first,settings: settings,end: 3)
    precondition(progress.count == 0)
    print("PASS: five distinct clean plays, queued +1%, undo, context reset, speed cap, legacy settings and mode persistence")
}
