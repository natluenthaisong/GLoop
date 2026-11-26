import Foundation

/// Where the recorder is. Exactly one phase holds at a time, and each names what is being waited for.
enum TakePhase: Equatable {
    case idle
    /// macOS is asking whether GLoop may use the microphone.
    case askingPermission
    case renderingReference
    /// The capture session is starting; no audio has arrived yet.
    case openingInput(String)
    /// Audio is arriving and the reference is scheduled to start.
    case countIn
    case recording
    case saving
    case analyzing
    case exporting

    var isWorking: Bool { self != .idle }
    /// The input is open and audio is being written.
    var isCapturing: Bool { self == .countIn || self == .recording }
    /// Stop cancels these without leaving a take.
    var isPreparing: Bool {
        switch self { case .askingPermission, .renderingReference, .openingInput: return true; default: return false }
    }
    enum InputLoss { case ignore, discard, savePartial }
    /// What losing the input means in each phase: it was unplugged, it failed, or it sent nothing for two seconds.
    var onInputLoss: InputLoss {
        switch self {
        // Nothing of the phrase has been played yet, so there is no take to keep.
        case .openingInput, .countIn: return .discard
        case .recording: return .savePartial
        default: return .ignore
        }
    }
    /// Seconds a phase may last before it is reported as stuck. Nil where the length is the user's choice or the phase reports its own failures.
    var deadline: Double? {
        switch self {
        case .renderingReference: return 30
        case .openingInput: return 8
        case .saving: return 15
        default: return nil
        }
    }
    var status: String? {
        switch self {
        case .idle, .recording, .analyzing: return nil
        case .askingPermission: return "Waiting for microphone permission. Answer the macOS prompt; it can open behind this window."
        case .renderingReference: return "Preparing the practice reference…"
        case .openingInput(let name): return "Opening \(name)… waiting for its first audio."
        case .countIn: return "Get ready… recording starts with the reference in one second."
        case .saving: return "Saving your take…"
        case .exporting: return "Exporting… Stop cancels the export and keeps your take."
        }
    }
    /// What to tell the player when a phase outlives its deadline.
    var stuckMessage: String? {
        switch self {
        case .renderingReference: return "The practice reference took too long to prepare. Nothing was recorded. Try again; if it repeats, reopen the video."
        case .openingInput(let name): return "\(name) did not start sending audio. Nothing was recorded. Check that it is connected and not in use by another app, then try again."
        case .saving: return "The input did not confirm it stopped. The take was saved as interrupted; its audio is in the Takes folder. Reconnect the input before recording again."
        default: return nil
        }
    }
}

/// Retries a clip's audio decode while macOS has not yet let the app read the file.
/// A first read from a protected folder can wait on a permission prompt far longer than the decode itself takes.
enum ClipAudioLoad {
    struct TimedOut: LocalizedError {
        var errorDescription: String? { "This file could not be read in time. If macOS asks for access to its folder, choose Allow, then try again." }
    }
    static let attempts = 4
    /// Returns nil when `isCurrent` turns false: the result belongs to a clip nobody is waiting for.
    static func run<T>(attempts: Int = attempts, isCurrent: () -> Bool, waiting: (Int) -> Void, decode: () throws -> T) -> Result<T,Error>? {
        var attempt = 1
        while true {
            guard isCurrent() else { return nil }
            do { let value = try decode(); return isCurrent() ? .success(value) : nil }
            catch is TimedOut {
                guard attempt<attempts else { return isCurrent() ? .failure(TimedOut()) : nil }
                attempt += 1; waiting(attempt)
            } catch { return isCurrent() ? .failure(error) : nil }
        }
    }
    static func selfTest() {
        func require(_ condition: Bool, _ message: String) { if !condition { fputs("FAIL: \(message)\n",stderr); exit(1) } }
        struct Other: Error {}
        var calls = 0, waits: [Int] = []
        var result = run(isCurrent: { true },waiting: { waits.append($0) }) { () throws -> Int in calls += 1; if calls<3 { throw TimedOut() }; return 7 }
        require((try? result?.get()) == 7 && calls == 3 && waits == [2,3],"Two timeouts then success must load on the third attempt")
        calls = 0; waits = []
        result = run(isCurrent: { true },waiting: { waits.append($0) }) { () throws -> Int in calls += 1; throw TimedOut() }
        if case .failure(let error)? = result { require(error is TimedOut && calls == attempts && waits == [2,3,4],"Repeated timeouts must stop after \(attempts) attempts") } else { require(false,"Repeated timeouts must end in a failure") }
        calls = 0
        result = run(isCurrent: { true },waiting: { _ in }) { () throws -> Int in calls += 1; throw Other() }
        if case .failure(let error)? = result { require(error is Other && calls == 1,"An unreadable file must fail at once, without retries") } else { require(false,"A decode error must be reported") }
        calls = 0
        var current = true
        result = run(isCurrent: { current },waiting: { _ in current = false }) { () throws -> Int in calls += 1; throw TimedOut() }
        require(result == nil && calls == 1,"Switching clips during a wait must cancel the retry and report nothing")
        calls = 0; current = true
        result = run(isCurrent: { current },waiting: { _ in }) { () throws -> Int in calls += 1; current = false; return 1 }
        require(result == nil,"A decode that finishes after the clip changed must be dropped")
        let generation = Generation(), first = generation.next(), second = generation.next()
        require(!generation.matches(first) && generation.matches(second),"Only the newest load request is current")

        var seen = Set<String>()
        for phase in [TakePhase.idle,.askingPermission,.renderingReference,.openingInput("USB"),.countIn,.recording,.saving,.analyzing,.exporting] {
            require(phase.isWorking == (phase != .idle),"Every phase except idle is work")
            require(!(phase.isPreparing && phase.isCapturing),"A phase cannot be both preparing and capturing")
            require((phase.deadline == nil) == (phase.stuckMessage == nil),"A phase with a deadline must say what went wrong when it passes")
            if let status = phase.status { require(seen.insert(status).inserted,"Each phase needs its own status text") }
        }
        require(TakePhase.askingPermission.status?.contains("microphone") == true && TakePhase.openingInput("Spark 40 USB").status?.contains("Spark 40 USB") == true,"Waiting phases name what they wait for")
        require(TakePhase.askingPermission.deadline == nil && TakePhase.recording.deadline == nil,"The permission prompt and the recording itself have no deadline")
        require(TakePhase.recording.onInputLoss == .savePartial,"An input lost while playing keeps what was played")
        require(TakePhase.countIn.onInputLoss == .discard && TakePhase.openingInput("Spark 40 USB").onInputLoss == .discard,"An input lost before the phrase starts leaves no take")
        for phase in [TakePhase.idle,.askingPermission,.renderingReference,.saving,.analyzing,.exporting] { require(phase.onInputLoss == .ignore,"\(phase) has no open input to lose") }
        print("PASS: decode retry on timeout, immediate failure on unreadable files, stale-result drop on clip change, request generations, recorder phases, deadlines and input loss")
    }
}
