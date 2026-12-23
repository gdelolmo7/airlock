import Foundation

/// When notes are offered, taken, stopped and handed over. Pure, so every
/// path through a call can be tested without a call.
///
/// The rules, as the owner chose them (2026-10-08):
/// - **Asked on every call**, with one tap in the notch, unless the owner has
///   said "Always" once, after which notes start on their own after a short
///   countdown (`countdown`). Tapping the countdown skips it: not now, for
///   this call, but the offer stays.
/// - **The ask never opens the island.** It is waiting in the panel, and the
///   call pill says "Notes?" for `askWiden`, then settles to a dot, but only
///   a gate or a question may expand the island by itself (the expansion
///   contract), and this is neither.
/// - **Notes can be paused.** What is said meanwhile is not written down, and
///   a pause is not silence: the notes never stop on their own for it.
/// - **A call that drops and comes straight back is the same meeting.** A
///   browser that lets go of the microphone while muted ends the call as far
///   as the detector can tell; the notes carry on into the same folder
///   rather than asking again and splitting one meeting in two.
/// - **Notes stop only when the call really ends**: the call app has let go
///   of the microphone for `micHold`, or quit `quitHold` ago, or nobody has
///   said anything for `silenceLimit`, or the Mac is going to sleep. Never
///   on a guess while people are still talking: a headset switch makes the
///   call app drop the microphone for a moment, and losing the rest of the
///   meeting to that is the worst mistake notes can make.
/// - **A call shorter than `shortestKept` is not kept** when it ends on its
///   own: no notes, no transcript, no "Writing notes…". A voice message in
///   a chat app holds the microphone and plays sound just as a call does,
///   and the detector cannot tell them apart. **It is never dropped
///   silently**: `shortCall` says so in the notch for as long as what was
///   saved is still there, with "Keep it" (a tester's call with her father
///   went without a word, and read as a fault). Notes stopped by hand are
///   written however short: somebody asked for them.
/// - **A meeting in the room is taken by hand** ("Take notes", with no call
///   on): the Mac's own microphone, until "Stop", the Mac sleeping, or
///   `silenceLimit` of nothing heard. No call comes and goes under it, so
///   the call detector's starts and ends pass it by, and it is always kept,
///   however short: somebody asked for it.
/// - **An app playing sound is taken by hand the same way** ("Take notes"
///   during a webinar you only listen to): its sound straight from the app,
///   so headphones make no difference, and your microphone for your side.
///   The app never takes the microphone, so nothing follows it: the notes
///   end on "Stop", the app quitting, the Mac sleeping or `silenceLimit` of
///   nothing heard, and are kept however short, as notes in the room are.
/// - **On a plan that caps them, notes stop listening at the cap** (Free,
///   `PlanLimits.notesListenFor`), the call itself
///   untouched, and what was heard is written. Stopping and starting again
///   carries on the same count (`NotesListening`), so no restart, dropped
///   call or "Take notes" in the room buys more; a call whose notes are used
///   up is not offered notes at all, **and says so** (`notesOff`): the pill
///   and the panel carry the reason for as long as that call is on.
/// - **Notes that end while the call goes on say why**, and stay said for
///   the rest of the call (`notesOff`): the plan's limit, nobody speaking
///   for `silenceLimit`, or the call app having let go of the microphone
///   for `talkingLimit`. The last two can be started again in one press
///   (`Event.takeNotesAgain`).
///
/// **No clock in here, and none that pauses.** Every time arrives as a date
/// from the model, and the waits are compared on its ticks. A date keeps
/// counting while the Mac sleeps; a duration timer (`DispatchTime`, a
/// suspending clock) does not, and would wake up believing a minute had
/// passed when an hour had. The one exception is the cap, which counts the
/// Mac's running time (`RunningTime`), handed in with every event, because a
/// date can be set back.
public struct MeetingNotesFlow: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case idle
        /// A call is on and nobody has said yes or no.
        case offering(OngoingCall)
        /// "Always" is on and the notes start at `startsAt` unless skipped.
        case startingSoon(OngoingCall, startsAt: Date)
        /// Listening. `since` is when the notes started, not the call: the
        /// latest start, so notes carried on after the call dropped start
        /// again here (`firstStarted` is the first).
        case recording(OngoingCall, since: Date)
        /// The call is over (or notes were stopped) and the summary is being
        /// written.
        case writing(OngoingCall)
        /// Notes are saved. `folder` is the folder's name.
        case ready(folder: String, call: OngoingCall)
        /// Something went wrong; said once, in plain words.
        case failed(String)
    }

    public enum Event: Equatable, Sendable {
        case callStarted(OngoingCall, at: Date)
        /// The call detector's end. `at` is the moment the call app let go of
        /// the microphone, not the moment the detector gave up waiting.
        case callEnded(at: Date)
        /// "Take notes", or the countdown running out.
        case accept(at: Date)
        /// "Always": take notes now, and on every call from now on.
        case acceptAlways(at: Date)
        /// "Not now", or the countdown skipped.
        case decline
        /// "Take notes" with no call: a meeting in the room, heard through
        /// the Mac's microphone.
        case takeNotesInPerson(at: Date)
        /// "Take notes" with no call while an app plays sound (a webinar
        /// you only listen to): notes of that app, by hand.
        case takeNotesOfApp(OngoingCall, at: Date)
        /// "Stop" while recording.
        case stop
        /// "Pause" and "Resume" while recording.
        case pause(at: Date)
        case resume(at: Date)
        case saved(folder: String)
        case failed(String)
        /// The ready or failed line was closed, or has been up long enough.
        /// Also takes down the word about a short call (`shortCall`).
        case dismiss
        /// "Keep it" on the word about a short call.
        case keepShortCall
        /// "Start again" on notes that stopped while the call goes on
        /// (`notesOff`).
        case takeNotesAgain(at: Date)
        /// The rest of the call could not be sealed after `Effect.lockNotes`:
        /// nothing past the limit can be kept, so the notes stop there, and
        /// nothing goes on saying the rest is kept.
        case lockFailed(at: Date)
        /// An app quit. Only the call's own app counts.
        case appQuit(bundleID: String, at: Date)
        /// The Mac is about to sleep.
        case sleep(at: Date)
        /// The model's look, about once a second while notes are taken: the
        /// only way time passes in here.
        case tick(Tick)
    }

    /// What the model sees on each look.
    public struct Tick: Equatable, Sendable {
        public var now: Date
        /// Whether the call's app holds the microphone right now. Looked at
        /// only while the call seems over (`isWaitingForCallBack`); nil when
        /// not looked at.
        public var callOnMic: Bool?
        /// The last time anyone on the call said something, either side.
        /// What you say while muted does not count: that is not the call.
        public var lastSpeech: Date?
        /// The last time the other side said something.
        public var theirLastSpeech: Date?

        public init(now: Date, callOnMic: Bool? = nil, lastSpeech: Date? = nil,
                    theirLastSpeech: Date? = nil) {
            self.now = now
            self.callOnMic = callOnMic
            self.lastSpeech = lastSpeech
            self.theirLastSpeech = theirLastSpeech
        }
    }

    public enum Effect: Equatable, Sendable {
        /// Begin listening. `continuing` means append to the last call's
        /// folder rather than starting a new one.
        case startNotes(OngoingCall, continuing: Bool)
        /// Stop listening and write the notes.
        case finishNotes
        /// Go on listening, but seal what is heard from now on: the plan's
        /// limit is reached and the part past it is kept for a paid plan
        /// (`LockedPart`). The notes are written from the part before it.
        case lockNotes
        /// Stop listening and keep nothing: the call ended before
        /// `shortestKept`. What was saved goes once `sameMeetingWindow` has
        /// passed, not at once, so a call that comes straight back carries on
        /// into it like any other.
        case dropNotes
        /// "Keep it" on a call that was just dropped for being short: keep
        /// what was saved after all, and write it up like any other call.
        case keepNotes
        /// Remember "Always".
        case rememberAlways
        /// Stop writing down what is heard, and start again. The listening
        /// itself carries on, so a resume loses no words to a restart.
        case pauseNotes
        case resumeNotes
    }

    /// How long "Always" waits before the notes start: long enough to read
    /// "Notes in 3" and tap it away, short enough that the start of the call
    /// is not lost.
    public static let countdown: TimeInterval = 3
    /// How long the ask says "Notes?" in the compact island before it settles
    /// to a dot. A call's first seconds are when the question is wanted; after
    /// that, a word sitting beside the call is noise.
    public static let askWiden: TimeInterval = 10
    /// How soon a call from the same app must come back to count as the same
    /// meeting.
    public static let sameMeetingWindow: TimeInterval = 120
    /// How long the call app must have let go of the microphone before the
    /// notes stop, counted from the moment it let go. The detector has
    /// already waited out its own `CallDetector.grace` by the time it says so;
    /// this is the confirmation on top, long enough for a headset switch.
    public static let micHold: TimeInterval = 5
    /// How long after the call app quits the notes stop, unless it is back on
    /// the microphone by then: enough for an app that crashed to be reopened
    /// and rejoin.
    public static let quitHold: TimeInterval = 10
    /// Notes never stop on their own before they have run this long: an end
    /// that comes earlier is held to this mark and applies then, if the call
    /// is still gone. A call that wobbles as it connects is not a call that
    /// ended.
    public static let shortestNotes: TimeInterval = 30
    /// Nobody on either side has said anything for this long: the call was
    /// left open, and the notes stop.
    public static let silenceLimit: TimeInterval = 15 * 60
    /// The other side spoke this recently: the call is still going whatever
    /// the microphone says, so the stop waits. A browser can let go of the
    /// microphone while you are muted and listening.
    public static let stillTalking: TimeInterval = 5
    /// How long the other side's talking may hold a stop off once the call
    /// app has let go. A browser also plays whatever another tab plays, and
    /// a video after the call must not keep the notes going forever.
    public static let talkingLimit: TimeInterval = 15 * 60
    /// Notes that end on their own before they have run this long are not
    /// kept (the owner's call, 2026-10-08, after a WhatsApp voice message
    /// was saved as a call). Counted from when notes on the call first
    /// started, so a call that dropped and came back counts as one.
    public static let shortestKept: TimeInterval = 5 * 60

    /// `shortestKept`, or another length for a test about something else.
    private let keepsFrom: TimeInterval

    public private(set) var phase: Phase = .idle {
        didSet {
            // The word about a short call is for when nothing else is going
            // on: a new ask, new notes or a keep all take its place.
            if phase != .idle { shortCall = nil }
            // Notes on offer or being taken again: nothing is off any more.
            switch phase {
            case .recording, .offering, .startingSoon: notesOff = nil
            default: break
            }
            switch phase {
            case .recording:
                endedBySleep = false
                stoppedAtLimit = false
                locked = false
                return
            case .writing, .ready:
                break
            default:
                endedBySleep = false
                stoppedAtLimit = false
                locked = false
            }
            // A pause belongs to the notes it paused: whatever ends them, the
            // next notes start unpaused.
            pausedSince = nil
            resumedAt = nil
            firstStarted = nil
        }
    }
    /// A call that just ended on its own before `shortestKept` and was not
    /// kept. Set only while idle, and for as long as what was saved can
    /// still be kept (`sameMeetingWindow`): the model takes it down with
    /// `.dismiss` then, since no time passes in here without a tick.
    public private(set) var shortCall: ShortCall?

    public struct ShortCall: Equatable, Sendable {
        public var call: OngoingCall
        public var endedAt: Date

        public init(call: OngoingCall, endedAt: Date) {
            self.call = call
            self.endedAt = endedAt
        }

        /// Until when "Keep it" can still keep it.
        public var keepableUntil: Date { endedAt.addingTimeInterval(MeetingNotesFlow.sameMeetingWindow) }
    }

    /// Notes aren't being taken of a call that is still on, and why: said on
    /// the call pill and in the panel until that call ends, or notes start
    /// or are offered again. Never nil-ed by the notes being written or
    /// closed, since the call goes on without them.
    public private(set) var notesOff: NotesOff?

    public struct NotesOff: Equatable, Sendable {
        public enum Reason: Equatable, Sendable {
            /// The call follows on from one that used the plan's listening
            /// time (`NotesListening.carriesOnFor`): nothing was started.
            case usedUp
            /// The plan's limit stopped the notes, with nothing to seal the
            /// rest with.
            case limit
            /// The plan's limit was reached and sealing the rest failed
            /// (`Event.lockFailed`): the notes stopped, the rest not kept.
            case sealFailed
            /// Nobody said anything for `silenceLimit`.
            case silence
            /// The call app let go of the microphone and the other side went
            /// on for `talkingLimit`.
            case appLetGo

            /// Whether "Start again" can start them: not when the plan's
            /// listening time is what ran out.
            public var canStartAgain: Bool { self == .silence || self == .appLetGo }
        }

        public var call: OngoingCall
        public var reason: Reason
        /// When it began to be true, for the pill's word.
        public var since: Date

        public init(call: OngoingCall, reason: Reason, since: Date) {
            self.call = call
            self.reason = reason
            self.since = since
        }

        /// Whether the call detector still has the call, so that its end
        /// takes this down. Notes by hand have no call, and a call app that
        /// let go of the microphone is over as far as the detector knows:
        /// those are closed by hand instead (`Event.dismiss`).
        public var lastsUntilTheCallEnds: Bool { !call.isByHand && reason != .appLetGo }
    }

    /// The notes being written, or ready, were stopped by the Mac going to
    /// sleep rather than by anyone: the lid closed on a meeting in the
    /// room, say. The ready line says so, or the notes would seem to have
    /// stopped by themselves.
    public private(set) var endedBySleep = false
    /// The notes being written, or ready, stopped because they had listened
    /// as long as the plan lets them.
    public private(set) var stoppedAtLimit = false
    /// The notes being taken, written or ready went past the plan's limit
    /// and the rest is sealed (`Effect.lockNotes`): heard, and not readable
    /// until a paid plan opens it.
    public private(set) var locked = false
    /// How long notes have listened, on a plan that caps it; kept between
    /// notes, so a restart carries on the count. Nil until notes first start
    /// with a running time handed in.
    public private(set) var listening: NotesListening?
    /// When the notes were paused; nil while they are written down.
    public private(set) var pausedSince: Date?
    /// When notes on this call FIRST started: `since` for notes started
    /// fresh, the first start's for notes carried on into the same folder
    /// after the call dropped or the Mac slept (`sameMeetingWindow`). A
    /// pause leaves it alone. The heads-up counts from it, so carrying on
    /// never offers it again to people who were already told. Nil unless
    /// notes are being taken.
    public private(set) var firstStarted: Date?
    /// The last resume, so the silence that ends a forgotten call is counted
    /// from it: a long pause is not a long silence.
    private var resumedAt: Date?
    /// When the current offer started asking, for `askWiden`; nil when it
    /// settled without asking (the countdown was skipped).
    private var askedAt: Date?
    /// The last call notes were taken on, and when it ended — for
    /// `sameMeetingWindow`.
    private var lastNotes: LastNotes?
    /// Set while notes are being taken and the call seems over, until it is
    /// confirmed (the notes stop) or the call is back (forgotten).
    private var ending: Ending?

    private struct LastNotes: Equatable, Sendable {
        var bundleID: String
        var endedAt: Date
        /// Their `firstStarted`, handed on if the same call carries on.
        var firstStarted: Date?
        /// They were locked: the same call carries on locked.
        var locked = false
    }

    private struct Ending: Equatable, Sendable {
        /// When the call app let go of the microphone; nil while it holds it
        /// again but the detector has not yet said the call is back.
        var micLetGo: Date?
        /// When the call app quit; nil unless it did.
        var quitAt: Date?
    }

    /// `keepingFrom` is for tests: the shortest notes kept.
    public init(keepingFrom shortest: TimeInterval = MeetingNotesFlow.shortestKept) {
        keepsFrom = shortest
    }

    /// A flow standing in one phase, for drawing it (the state gallery):
    /// nothing has been asked, no call has ended, and nothing follows from
    /// it until an event arrives. `pausedSince` counts only while recording,
    /// the one phase that can be paused.
    public init(previewing phase: Phase, pausedSince: Date? = nil, endedBySleep: Bool = false,
                listening: NotesListening? = nil, stoppedAtLimit: Bool = false, locked: Bool = false,
                shortCall: ShortCall? = nil, notesOff: NotesOff? = nil) {
        keepsFrom = Self.shortestKept
        self.phase = phase
        if phase == .idle { self.shortCall = shortCall }
        switch phase {
        case .idle, .writing, .ready, .failed: self.notesOff = notesOff
        default: break
        }
        if case let .recording(_, since) = phase {
            self.pausedSince = pausedSince
            firstStarted = since
        }
        self.endedBySleep = endedBySleep
        self.listening = listening
        self.stoppedAtLimit = stoppedAtLimit
        self.locked = locked
    }

    /// The call seems over and the notes are waiting to be sure. The model
    /// looks at the microphone itself meanwhile (`Tick.callOnMic`), which is
    /// sooner than the detector can say a call is back.
    public var isWaitingForCallBack: Bool { ending != nil }

    /// The count kept from before a quit, taken back at launch. Ignored once
    /// notes have started here. Its call is taken as over when it was kept:
    /// the detector starts afresh and would never say it ended, so notes
    /// carry the count on only within `NotesListening.carriesOnAfterRelaunch`
    /// of the quit, never into a call in the same app days later.
    ///
    /// `resumesLocked`: the call the app quit during went past the plan's
    /// limit and its sealed part is still on the Mac, unfinished. If that
    /// call is still on when the detector first finds it, its notes carry
    /// on locked, into the same folder, rather than saying the 60 minutes
    /// are used (a crash or an update past minute 60 lost the rest of the
    /// call until 2026-12-21).
    public mutating func restore(_ kept: NotesListening, resumesLocked: Bool = false) {
        guard listening == nil else { return }
        var count = kept
        count.takenBackAfterRelaunch()
        listening = count
        self.resumesLocked = resumesLocked
    }

    /// Set by `restore`: a locked call from before the quit can carry on.
    private var resumesLocked = false

    /// What the cap is counted with: the Mac's running time (`RunningTime`)
    /// and the plan, as they are at this event.
    private struct Reading {
        let running: TimeInterval
        let plan: PlanSnapshot
    }

    /// `enabled` is the hidden switch; `autoStart` is "Always". `running` is
    /// the Mac's running time now and `plan` the plan now; without both,
    /// nothing is counted and notes listen for as long as the call lasts.
    /// `locks` is whether the plan's limit can lock the rest of the call
    /// rather than stop listening: only with the server's key to seal it to.
    public mutating func apply(_ event: Event, enabled: Bool, autoStart: Bool,
                               running: TimeInterval? = nil, plan: PlanSnapshot? = nil,
                               locks: Bool = false) -> [Effect] {
        let reading = running.flatMap { running in plan.map { Reading(running: running, plan: $0) } }
        let wasListening = isListening
        let effects = step(event, enabled: enabled, autoStart: autoStart, reading: reading, locks: locks)
        if let reading {
            if wasListening, !isListening { listening?.close(at: reading.running) }
            if !wasListening, isListening { listening?.open(at: reading.running) }
        }
        return effects
    }

    /// Notes on a call (not in the room) are being taken.
    private var isRecordingACall: Bool {
        if case let .recording(call, _) = phase { return !call.isInPerson }
        return false
    }

    /// Recording and not paused: what the cap counts.
    private var isListening: Bool {
        guard case .recording = phase else { return false }
        return pausedSince == nil
    }

    /// Whether notes on `call` may start now, and if so, the count they add
    /// to: the one before if they carry it on, a new one otherwise.
    private mutating func mayListen(to call: OngoingCall, _ reading: Reading?) -> Bool {
        guard let reading else { return true }
        if var count = listening, count.carriesOn(into: call, at: reading.running) {
            guard !count.isSpent(at: reading.running, plan: reading.plan) else { return false }
            count.close(at: reading.running)
            count.carryOn(into: call, at: reading.running)
            listening = count
        } else {
            listening = NotesListening(startedOn: reading.plan, call: call, at: reading.running)
        }
        return true
    }

    /// Whether notes on `call` would carry on a count that is used up.
    private func isSpent(for call: OngoingCall, _ reading: Reading?) -> Bool {
        guard let reading, let count = listening else { return false }
        return count.carriesOn(into: call, at: reading.running)
            && count.isSpent(at: reading.running, plan: reading.plan)
    }

    private mutating func step(_ event: Event, enabled: Bool, autoStart: Bool, reading: Reading?,
                               locks: Bool) -> [Effect] {
        switch event {
        case let .callStarted(call, at):
            guard enabled else { return [] }
            // Another app's call: whatever was said about the last one's
            // notes is no longer about the call that is on.
            if let off = notesOff, off.call.bundleID != call.bundleID { notesOff = nil }
            var finished: [Effect] = []
            if case let .recording(current, _) = phase {
                // A call joined from the room is heard by the same
                // microphone: the notes in person carry on, and say it all.
                // Notes taken by hand of an app go on as they were too, even
                // when it takes the microphone: you are asking a question.
                if current.isByHand { return [] }
                // The same call, back before the notes stopped: nothing changes.
                if current.bundleID == call.bundleID {
                    ending = nil
                    return []
                }
                // The detector follows one call at a time, so another app's
                // call means this one is over.
                finished = finishAutomatically(current, endedAt: ending?.micLetGo ?? at, reading)
            }
            // Locked notes on the same call, back soon: they carry on locked,
            // used-up count and all.
            if locks, let last = lastNotes, last.locked, last.bundleID == call.bundleID,
               at.timeIntervalSince(last.endedAt) <= Self.sameMeetingWindow {
                if let reading, var count = listening, count.carriesOn(into: call, at: reading.running) {
                    count.close(at: reading.running)
                    count.carryOn(into: call, at: reading.running)
                    listening = count
                }
                phase = .recording(call, since: at)
                locked = true
                firstStarted = last.firstStarted ?? at
                return finished + [.startNotes(call, continuing: true)]
            }
            // The call the app quit during, past its limit, still on: it
            // carries on locked into its folder, as if the app had never
            // gone. Counted as long, so it is never dropped as a short call.
            if locks, resumesLocked, let reading, listening?.relaunched == true, isSpent(for: call, reading),
               var count = listening {
                resumesLocked = false
                let listened = count.listened(at: reading.running)
                count.close(at: reading.running)
                count.carryOn(into: call, at: reading.running)
                listening = count
                phase = .recording(call, since: at)
                locked = true
                firstStarted = at.addingTimeInterval(-listened)
                return finished + [.startNotes(call, continuing: true)]
            }
            // Its notes are used up: no offer, and nothing starts. Said for
            // as long as the call is on, never left to be wondered at.
            if isSpent(for: call, reading) {
                switch phase {
                case .offering, .startingSoon: phase = .idle
                default: break
                }
                // The same call, on: "Take notes" during it carries on its
                // count however long it lasts.
                if let reading { listening?.callIsBack(call, at: reading.running) }
                sayUsedUp(call, at: at)
                return finished
            }
            if let last = lastNotes, last.bundleID == call.bundleID,
               at.timeIntervalSince(last.endedAt) <= Self.sameMeetingWindow,
               mayListen(to: call, reading) {
                phase = .recording(call, since: at)
                firstStarted = last.firstStarted ?? at
                return finished + [.startNotes(call, continuing: true)]
            }
            if autoStart {
                // The same call said twice keeps its countdown.
                if case let .startingSoon(current, _) = phase, current.bundleID == call.bundleID {
                    return finished
                }
                phase = .startingSoon(call, startsAt: at.addingTimeInterval(Self.countdown))
                return finished
            }
            phase = .offering(call)
            askedAt = at
            return finished

        case let .callEnded(at):
            // The count's call is over. Notes on it wait for the looks to
            // confirm the end first (`finishAutomatically`).
            if let reading, !isRecordingACall { listening?.callIsOver(at: reading.running) }
            // The call is over: nothing is left to say about its notes
            // being off.
            if notesOff?.lastsUntilTheCallEnds == true { notesOff = nil }
            switch phase {
            case .offering, .startingSoon:
                phase = .idle
                return []
            case let .recording(call, _):
                // Not the notes' call: notes by hand have none to end.
                if call.isByHand { return [] }
                // Not yet: the ticks decide once the wait is over.
                var waiting = ending ?? Ending()
                waiting.micLetGo = waiting.micLetGo ?? at
                ending = waiting
                return []
            default:
                return []
            }

        case let .accept(at), let .acceptAlways(at):
            let always: [Effect] = {
                if case .acceptAlways = event { return [.rememberAlways] }
                return []
            }()
            switch phase {
            case let .offering(call), let .startingSoon(call, _):
                guard mayListen(to: call, reading) else {
                    phase = .idle
                    sayUsedUp(call, at: at)
                    return always
                }
                phase = .recording(call, since: at)
                firstStarted = at
                return always + [.startNotes(call, continuing: false)]
            default:
                return always
            }

        case .decline:
            switch phase {
            case .offering:
                phase = .idle
            case let .startingSoon(call, _):
                // Skipped: not now, but the offer stays, settled, for a
                // change of mind later in the call.
                phase = .offering(call)
                askedAt = nil
            default:
                break
            }
            return []

        case let .takeNotesInPerson(at):
            return takeNotesByHand(of: .inPerson(at: at), at: at, enabled: enabled, reading)

        case let .takeNotesOfApp(app, at):
            var call = app
            call.byHand = true
            return takeNotesByHand(of: call, at: at, enabled: enabled, reading)

        case .stop:
            guard case let .recording(call, _) = phase else { return [] }
            // Stopped by hand: a call that drops and returns afterwards is
            // asked about again, not quietly resumed.
            lastNotes = nil
            ending = nil
            phase = .writing(call)
            return [.finishNotes]

        case let .pause(at):
            guard case .recording = phase, pausedSince == nil else { return [] }
            pausedSince = at
            return [.pauseNotes]

        case let .resume(at):
            guard case .recording = phase, pausedSince != nil else { return [] }
            pausedSince = nil
            resumedAt = at
            return [.resumeNotes]

        case let .saved(folder):
            // A new call may already be on; its ask outranks old news.
            if case let .writing(call) = phase { phase = .ready(folder: folder, call: call) }
            return []

        case let .failed(reason):
            switch phase {
            case .recording, .writing:
                phase = .failed(reason)
                lastNotes = nil
                ending = nil
            default:
                break
            }
            return []

        case .dismiss:
            switch phase {
            case .ready, .failed: phase = .idle
            case .idle: shortCall = nil
            default: break
            }
            // With no call for the detector to end, closing it is what
            // takes the reason down.
            if notesOff?.lastsUntilTheCallEnds == false { notesOff = nil }
            return []

        case let .takeNotesAgain(at):
            return takeNotesAgain(at: at, enabled: enabled, autoStart: autoStart, reading, locks: locks)

        case let .lockFailed(at):
            guard case let .recording(call, _) = phase, locked else { return [] }
            // As at the limit with nothing to seal with, and said as what
            // it is: the person was told the rest would be kept.
            ending = nil
            lastNotes = nil
            phase = .writing(call)
            locked = false
            stoppedAtLimit = true
            notesOff = NotesOff(call: call, reason: .sealFailed, since: at)
            return [.finishNotes]

        case .keepShortCall:
            guard case .idle = phase, let short = shortCall else { return [] }
            // Kept by hand, like a stop by hand: if the call comes back it
            // is asked about again, not carried on into notes being written.
            lastNotes = nil
            phase = .writing(short.call)
            return [.keepNotes]

        case let .appQuit(bundleID, at):
            if notesOff?.call.bundleID == bundleID { notesOff = nil }
            if case let .startingSoon(call, _) = phase, call.bundleID == bundleID {
                phase = .idle
                return []
            }
            guard case let .recording(call, _) = phase, call.bundleID == bundleID else { return [] }
            // Nothing follows the microphone for notes by hand: the app gone,
            // they are over.
            if call.isByHand { return finishAutomatically(call, endedAt: at, reading) }
            // A quit app has let go of the microphone too, whether or not the
            // detector has said so yet.
            var waiting = ending ?? Ending()
            waiting.micLetGo = waiting.micLetGo ?? at
            waiting.quitAt = at
            ending = waiting
            return []

        case let .sleep(at):
            // Asleep, nothing can be heard: what was heard is written now.
            // Not held to `shortestNotes`, because nothing is left to wait on.
            if case .startingSoon = phase {
                phase = .idle
                return []
            }
            guard case let .recording(call, _) = phase else { return [] }
            let effects = finishAutomatically(call, endedAt: at, reading)
            if case .writing = phase { endedBySleep = true }
            return effects

        case let .tick(tick):
            guard case let .recording(call, since) = phase else { return [] }
            return look(tick, call: call, since: since, reading, locks: locks)
        }
    }

    /// One look while recording: is the call back, over, gone quiet, or has
    /// it been listened to for as long as the plan lets it?
    private mutating func look(_ tick: Tick, call: OngoingCall, since: Date, _ reading: Reading?,
                               locks: Bool) -> [Effect] {
        let now = tick.now
        if var waiting = ending, let onMic = tick.callOnMic {
            if onMic {
                // Back on the microphone: the end is off. Kept as "waiting"
                // until the detector agrees, because it is the detector that
                // would say when it ends again, and it believes it has.
                waiting.micLetGo = nil
                waiting.quitAt = nil
            } else if waiting.micLetGo == nil {
                waiting.micLetGo = now
            }
            ending = waiting
        }

        if let waiting = ending, let letGo = waiting.micLetGo {
            var stopAt = waiting.quitAt.map { $0.addingTimeInterval(Self.quitHold) }
                ?? letGo.addingTimeInterval(Self.micHold)
            stopAt = max(stopAt, since.addingTimeInterval(Self.shortestNotes))
            let theyAreTalking = tick.theirLastSpeech.map {
                now.timeIntervalSince($0) < Self.stillTalking
            } ?? false
            let talkingMayHold = now.timeIntervalSince(letGo) < Self.talkingLimit
            if now >= stopAt, !(theyAreTalking && talkingMayHold) {
                let effects = finishAutomatically(call, endedAt: letGo, reading)
                // The other side is still talking: the call goes on, and
                // the notes ending is news, with its reason.
                if theyAreTalking, case .writing = phase {
                    notesOff = NotesOff(call: call, reason: .appLetGo, since: now)
                }
                return effects
            }
        }

        // Listened as long as the plan lets it: the rest is locked, once, and
        // the notes go on being taken as before, ended the same ways.
        if locks, !locked, let reading, let count = listening,
           count.isSpent(at: reading.running, plan: reading.plan) {
            locked = true
            return [.lockNotes]
        }
        // Or, with nothing to lock it with, the listening stops and what
        // was heard is written. The call goes on, so it stays the count's
        // call, and nothing carries these notes on by itself.
        if !locked, let reading, let count = listening, count.isSpent(at: reading.running, plan: reading.plan) {
            ending = nil
            lastNotes = nil
            phase = .writing(call)
            stoppedAtLimit = true
            notesOff = NotesOff(call: call, reason: .limit, since: now)
            return [.finishNotes]
        }

        // Paused, nothing is meant to be heard, so quiet proves nothing.
        guard pausedSince == nil else { return [] }
        let lastHeard = max(since, resumedAt ?? since, tick.lastSpeech ?? since)
        if now.timeIntervalSince(lastHeard) >= Self.silenceLimit {
            let effects = finishAutomatically(call, endedAt: now, reading)
            // The call app may well still hold the microphone: said, so the
            // rest of the call is not taken to be in the notes.
            if case .writing = phase { notesOff = NotesOff(call: call, reason: .silence, since: now) }
            return effects
        }
        return []
    }

    /// Notes on `call` would carry on a count that is used up: said, from
    /// the first time it was true of this call.
    private mutating func sayUsedUp(_ call: OngoingCall, at: Date) {
        if let off = notesOff, !off.reason.canStartAgain, off.call.bundleID == call.bundleID {
            // Asked for again: the pill says its word again. Notes the
            // limit stopped on this very call keep saying that.
            notesOff?.since = at
            return
        }
        notesOff = NotesOff(call: call, reason: .usedUp, since: at)
    }

    /// "Start again" on notes that stopped while the call goes on: the same
    /// notes carried on when they stopped within `sameMeetingWindow`, new
    /// ones otherwise, in one press either way. Where the call app let go
    /// of the microphone the detector has no call to follow, so the notes
    /// are taken by hand of that app, until "Stop" (`Event.takeNotesOfApp`).
    private mutating func takeNotesAgain(at: Date, enabled: Bool, autoStart: Bool, _ reading: Reading?,
                                         locks: Bool) -> [Effect] {
        guard enabled, let off = notesOff, off.reason.canStartAgain else { return [] }
        switch phase {
        case .idle, .writing, .ready, .failed: break
        default: return []
        }
        if off.call.isInPerson { return takeNotesByHand(of: .inPerson(at: at), at: at, enabled: enabled, reading) }
        var call = off.call
        if off.reason == .appLetGo { call.byHand = true }
        // "Soon" counts from when the notes stopped, which is when the
        // person was told, not from when the call app let go.
        if var last = lastNotes, last.bundleID == call.bundleID {
            last.endedAt = max(last.endedAt, off.since)
            lastNotes = last
        }
        // The call starting is what carries notes on, locked ones included,
        // or finds them used up; with no notes to carry on it asks, and
        // the press is the answer.
        var effects = step(.callStarted(call, at: at), enabled: enabled, autoStart: false, reading: reading,
                           locks: locks)
        if case .offering = phase {
            effects += step(.accept(at: at), enabled: enabled, autoStart: false, reading: reading, locks: locks)
        }
        return effects
    }

    /// "Take notes" with no call on: in the room, or of an app playing sound.
    private mutating func takeNotesByHand(of call: OngoingCall, at: Date, enabled: Bool,
                                          _ reading: Reading?) -> [Effect] {
        guard enabled else { return [] }
        switch phase {
        case .idle, .ready, .failed:
            guard mayListen(to: call, reading) else {
                // Pressed, and nothing can start: it says why. A call still
                // on keeps its own word, said again.
                if let off = notesOff, !off.reason.canStartAgain {
                    sayUsedUp(off.call, at: at)
                } else {
                    notesOff = NotesOff(call: call, reason: .usedUp, since: at)
                }
                return []
            }
            // A new meeting: whatever call came before is not carried on.
            lastNotes = nil
            ending = nil
            phase = .recording(call, since: at)
            firstStarted = at
            return [.startNotes(call, continuing: false)]
        default:
            // A call is on, or notes are already taken or being written:
            // the button says so (`handButton`) and does that instead.
            return []
        }
    }

    /// The notes stop on their own. A call from the same app soon after is
    /// still the same meeting (`sameMeetingWindow`), unlike a stop by hand,
    /// and that holds for one too short to keep: it can still grow.
    ///
    /// Notes taken by hand are the exception on both counts: they were asked
    /// for, so they are kept however short, and no call can carry them on.
    private mutating func finishAutomatically(_ call: OngoingCall, endedAt: Date, _ reading: Reading?) -> [Effect] {
        if let reading, !call.isInPerson { listening?.callIsOver(at: reading.running) }
        if call.isByHand {
            ending = nil
            phase = .writing(call)
            return [.finishNotes]
        }
        lastNotes = LastNotes(bundleID: call.bundleID, endedAt: endedAt, firstStarted: firstStarted, locked: locked)
        ending = nil
        if let first = firstStarted, endedAt.timeIntervalSince(first) < keepsFrom {
            phase = .idle
            shortCall = ShortCall(call: call, endedAt: endedAt)
            return [.dropNotes]
        }
        phase = .writing(call)
        return [.finishNotes]
    }

    /// What the one "Take notes" button does right now, wherever it is drawn
    /// (the Calls tab, the menu bar).
    public var handButton: HandButton {
        switch phase {
        case .idle, .ready, .failed: return .takeNotes
        case .offering, .startingSoon: return .takeNotesOfCall
        case .recording: return .stop
        case .writing: return .busy
        }
    }

    public enum HandButton: Equatable, Sendable {
        /// Start notes by hand: of the app playing sound, if one is
        /// (`Event.takeNotesOfApp`), else in person (`Event.takeNotesInPerson`).
        case takeNotes
        /// A call is on and its notes are not taken yet: start those
        /// (`Event.accept`), not a meeting in the room beside it.
        case takeNotesOfCall
        /// Notes are being taken, of a call or in person: stop them.
        case stop
        /// The last notes are still being written; nothing to start yet.
        case busy
    }

    /// Whether the notch is showing how the notes in `folder` came out. Not
    /// when a new call was already on as they were saved: its ask outranks
    /// old news, so the Mac says it instead (`CallNotesPanel.outcomeNotice`).
    public func showsOutcome(of folder: String) -> Bool {
        if case let .ready(name, _) = phase { return name == folder }
        return false
    }

    /// The call pill's mark at `now`. `muted` is the call app's own mute
    /// button, which the model watches; a pause outranks it, because a pause
    /// is the notes' own state and the one to undo first.
    public func pillMark(now: Date, muted: Bool) -> PillMark {
        switch phase {
        case .offering:
            guard let askedAt else { return .offer }
            let elapsed = now.timeIntervalSince(askedAt)
            return elapsed >= 0 && elapsed < Self.askWiden ? .ask : .offer
        case let .startingSoon(_, startsAt):
            return .startingSoon(startsAt)
        case .recording:
            if pausedSince != nil { return .paused }
            return muted ? .muted : .recording
        case .idle, .writing, .ready, .failed:
            // The call goes on without notes: a lasting mark says so.
            return notesOff?.lastsUntilTheCallEnds == true ? .off : .none
        }
    }

    /// What the call pill and the notes card say about the plan's limit, if
    /// anything: a heads-up in the last `LimitWord.headsUp` before the notes
    /// stop, then that they stopped, for as long as those notes are on show.
    /// Nil on a plan with no limit, so only Free ever sees either.
    /// `locks` as `apply` has it: the heads-up then says the rest is kept.
    public func limitWord(running: TimeInterval, plan: PlanSnapshot, locks: Bool = false) -> LimitWord? {
        if locked {
            // Pro bought past the limit: the rest opens once the call is
            // over (`CallUnlockService` never opens a call still heard).
            if case .recording = phase { return CallUnlock.opens(on: plan) ? .opensAfterCall : .stillListening }
            return .kept
        }
        if stoppedAtLimit { return .stopped }
        guard case .recording = phase, let left = listening?.left(at: running, plan: plan) else { return nil }
        guard left > 0 && left <= LimitWord.headsUp else { return nil }
        return locks ? .locksSoon : .stopsSoon
    }

    /// Whole minutes the notes may still listen on a plan that caps them,
    /// rounded up, for "56 min left on Free" beside the panel's timer from
    /// the start of the call, so the limit is a fact and not a surprise at
    /// minute 55. Nil on a plan with no cap, once locked or stopped, and
    /// when nothing is being taken.
    public func minutesLeft(running: TimeInterval, plan: PlanSnapshot) -> Int? {
        guard case .recording = phase, !locked, !stoppedAtLimit,
              let left = listening?.left(at: running, plan: plan) else { return nil }
        return max(0, Int((left / 60).rounded(.up)))
    }

    /// Beside the panel's timer: "56 min left on Free".
    public static func minutesLeftWord(_ minutes: Int) -> String {
        String(localized: "\(minutes) min left on Free")
    }

    /// Free's notes stop at `PlanLimits.freeNotesListen`; the call goes on.
    public enum LimitWord: Equatable, Sendable {
        /// Within `headsUp` of the limit.
        case stopsSoon
        /// The limit stopped them.
        case stopped
        /// Within `headsUp` of the limit, when the rest will be locked.
        case locksSoon
        /// Past the limit, locked: still heard.
        case stillListening
        /// Locked notes, written or ready. The ready card says how much is
        /// kept, and until when, from the call (`LockedCallWords.ready`);
        /// this is the line without it. Never "Notes ready": it is said
        /// while the call's end is still being saved, on a plan that
        /// writes no notes.
        case kept
        /// Past the limit, locked, and Pro bought since: still sealed, and
        /// opened as soon as the call ends.
        case opensAfterCall

        /// Whether "See Pro" goes with it: before the limit, buying Pro
        /// covers the whole call, and past it, Pro opens the rest. Not once
        /// Pro is bought.
        public var offersPro: Bool { self != .opensAfterCall }

        /// Under the heads-up, beside "See Pro": minute 55 to 60 is the one
        /// moment buying Pro loses nothing (`NotesListening` lifts the cap
        /// at once).
        public static let upgradeNow = String(localized: "Get Pro now and this whole call is covered.")

        /// How long before the limit the heads-up starts.
        public static let headsUp: TimeInterval = 5 * 60
        /// How long the closed notch says it. The open card says it for as
        /// long as it is true; the closed notch sits over the menu bar, so a
        /// wider pill is allowed for this long only (`CompactSlot`'s ladder).
        public static let pillFor: TimeInterval = 30

        /// In the call pill, in place of the call's timer. Free keeps a
        /// transcript, so its limit is the transcript's: "notes" is what
        /// Pro writes, and is never said of what Free has.
        public var pillWord: String {
            switch self {
            case .stopsSoon: String(localized: "Transcript stops at \(PlanLimits.freeNotesListenMinutes) min")
            // Nothing stops: the rest is heard and kept, so it never says so.
            case .locksSoon: String(localized: "\(PlanLimits.freeNotesListenMinutes) min transcript, rest kept")
            case .stopped: String(localized: "Notes stopped")
            case .stillListening: String(localized: "Still listening")
            case .kept: String(localized: "\(PlanLimits.freeNotesListenMinutes) min saved, rest kept")
            case .opensAfterCall: String(localized: "On Pro now")
            }
        }

        /// On the notes card in the open notch.
        public var line: String {
            switch self {
            case .stopsSoon:
                String(localized: "The transcript stops at \(PlanLimits.freeNotesListenMinutes) minutes on Free. The call itself goes on.")
            case .stopped:
                String(localized: "The first \(PlanLimits.freeNotesListenMinutes) minutes are in the transcript. Pro takes the whole call, with notes.")
            case .locksSoon:
                String(localized: "Free's transcript covers the first \(PlanLimits.freeNotesListenMinutes) minutes. After that Airlock goes on listening and holds the rest \(LockedCallWords.keptDays) days, for Pro.")
            case .stillListening:
                String(localized: "The transcript covers the first \(PlanLimits.freeNotesListenMinutes) minutes. The rest is kept \(LockedCallWords.keptDays) days, for Pro.")
            case .kept:
                String(localized: "The transcript covers the first \(PlanLimits.freeNotesListenMinutes) minutes. The rest is kept \(LockedCallWords.keptDays) days, for Pro.")
            case .opensAfterCall:
                String(localized: "You're on Pro now. The rest of this call opens when it ends.")
            }
        }
    }

    public enum PillMark: Equatable, Sendable {
        case none
        /// "Notes?", the call's first `askWiden`.
        case ask
        /// The offer, settled: a dot to tap.
        case offer
        /// "Notes in 3", counting down to the date.
        case startingSoon(Date)
        case recording
        /// Notes are taken but the call app's mute is on: your side is not
        /// on the call.
        case muted
        case paused
        /// Notes aren't being taken of the call that is on (`notesOff`).
        case off
        /// Past the plan's limit, the rest heard and sealed
        /// (`CallPillNotice.mark`).
        case sealed
        /// Something is not reaching the notes, or not being saved
        /// (`CallPillNotice.mark`).
        case problem
    }
}
