import CryptoKit
import SwiftUI
import AirlockCore

/// The call notes in the open panel (K), from the ask to the notes ready.
/// Each row is the real `MeetingNotesBanner` over a previewing model, which
/// starts no audio, timer or detector and writes nothing.
///
/// Dates are made inside each row's draw, so a clock or a countdown reads
/// the same however long the gallery took to reach it.
@MainActor
enum GalleryCallNotesPanel {
    static let area = "Call notes"
    /// Free's limit in minutes: the states around it are drawn relative to it.
    private static var limit: Int { PlanLimits.freeNotesListenMinutes }
    /// `minutes` from Free's limit (before it when negative), in seconds.
    private static func fromLimit(_ minutes: Int) -> TimeInterval {
        PlanLimits.freeNotesListen + Double(minutes) * 60
    }

    static var states: [GalleryState] {
        [
            GalleryState("K13", area, "Panel: notes offered for the call, written on this Mac") {
                banner(.offering(meet()), event: weekly)
            },
            GalleryState("K13a", area, "Panel: notes offered, Pro, written online") {
                banner(.offering(meet()), event: weekly, notesPlace: .online)
            },
            GalleryState("K13b", area, "Panel: notes offered, Apple Intelligence switched off") {
                banner(.offering(meet()), event: weekly, notesPlace: .needsAppleIntelligence)
            },
            GalleryState("K13c", area, "Panel: notes offered, Free on a Mac that can't write notes") {
                banner(.offering(meet()), event: weekly, notesPlace: .transcriptOnly(.upgrade), locks: true)
            },
            GalleryState("K13k", area, "Panel: notes offered, your own Claude key saved") {
                banner(.offering(meet()), event: weekly, notesPlace: .ownKey)
            },
            GalleryState("K14", area, "Panel: \"Always\" counting down to the notes") {
                banner(.startingSoon(meet(), startsAt: Date().addingTimeInterval(MeetingNotesFlow.countdown)),
                       event: weekly)
            },
            GalleryState("K15", area, "Panel: taking notes, the first minute (heads-up)") {
                let call = meet(since: 25)
                return banner(.recording(call, since: call.startedAt),
                              record: record(of: call, event: weekly, said: opening))
            },
            GalleryState("K15c", area, "Panel: notes started by \"Always\", the heads-up says how to turn it off") {
                let call = meet(since: 25)
                return banner(.recording(call, since: call.startedAt),
                              record: record(of: call, event: weekly, said: opening))
                    .defaultAppStorage(GalleryMeetings.settings("every-call", [MeetingNotesModel.autoStartKey: true]))
            },
            GalleryState("K15a", area, "Panel: notes start, both sides heard") {
                let call = meet(since: 6)
                return banner(.recording(call, since: call.startedAt),
                              record: record(of: call, event: weekly, said: opening),
                              startCheck: check(mic: true, theirs: true))
            },
            GalleryState("K15b", area, "Panel: notes start, the other side refused") {
                let call = meet(since: 50)
                return banner(.recording(call, since: call.startedAt),
                              record: record(of: call, event: weekly, said: opening),
                              startCheck: check(mic: true, theirs: false, refused: true))
            },
            GalleryState("K16", area, "Panel: taking notes, two jots") {
                let call = faceTime(since: 754)
                return banner(.recording(call, since: call.startedAt),
                              record: record(of: call, event: withAna, said: launchTalk,
                                             jots: ["Pricing copy by Thursday", "Ask about the pictures"]))
            },
            GalleryState("K17", area, "Panel: notes paused") {
                let call = faceTime(since: 412)
                return banner(.recording(call, since: call.startedAt), pausedSince: Date().addingTimeInterval(-38),
                              record: record(of: call, event: withAna, said: launchTalk, jots: ["Pricing copy by Thursday"]))
            },
            GalleryState("K18", area, "Panel: call over, writing the notes") {
                banner(.writing(faceTime(since: 840)), event: withAna)
            },
            GalleryState("K18a", area, "Panel: the notes stopped, and what to do") {
                banner(.failed(CallLive.Stopped.noSpeechModel))
            },
            GalleryState("K19", area, "Panel: notes ready, five to-dos") {
                let call = meet(since: 1_860)
                return banner(.ready(folder: "/var/empty/weekly", call: call),
                              record: record(of: call, event: weekly, said: opening), notes: weeklyNotes)
            },
            // The online service didn't answer, and the Mac can't write
            // notes: the transcript is kept and the notes come later.
            GalleryState("K96", area, "Panel: call saved, notes later") {
                let call = meet(since: 1_860)
                var record = record(of: call, event: weekly, said: opening)
                record.notesWriter = .noNotes(.failed, at: Date(),
                                              notBefore: Date().addingTimeInterval(CloudNotesRedo.retryWaits[0]))
                return banner(.ready(folder: "/var/empty/weekly", call: call), record: record)
            },
            // Free: the transcript and a title, no notes.
            GalleryState("K96b", area, "Panel: Free, transcript saved, notes are on Pro") {
                let call = meet(since: 1_860)
                var record = record(of: call, event: nil, said: opening + launchTalk)
                record.topic = "Marketing budget and offsite dates"
                record.notesWriter = .mac(at: Date(), why: .plan, plan: .free)
                return banner(.ready(folder: "/var/empty/weekly", call: call), record: record)
            },
            // Pro with "Write notes online" switched off: their own
            // setting, so the line says that and offers no plan.
            GalleryState("K96c", area, "Panel: transcript saved, Write notes online switched off") {
                let call = meet(since: 1_860)
                var record = record(of: call, event: nil, said: opening + launchTalk)
                record.topic = "Marketing budget and offsite dates"
                record.notesWriter = .mac(at: Date(), why: .setting, plan: PlanSnapshot(plan: .pro, isPaid: true))
                return banner(.ready(folder: "/var/empty/weekly", call: call), record: record)
            },
            // Pro: the online notes service couldn't write them, and
            // nothing waits. Never a bare tick.
            GalleryState("K96d", area, "Panel: Pro, transcript saved, the notes couldn't be written online") {
                let call = meet(since: 1_860)
                var record = record(of: call, event: nil, said: opening + launchTalk)
                record.topic = "Marketing budget and offsite dates"
                record.notesWriter = .mac(at: Date(), why: .serviceDown, plan: PlanSnapshot(plan: .pro, isPaid: true))
                return banner(.ready(folder: "/var/empty/weekly", call: call), record: record)
            },
            GalleryState("K22", area, "Panel: notes ready, too little said") {
                let call = faceTime(since: 70)
                return banner(.ready(folder: "/var/empty/short", call: call),
                              record: record(of: call, event: nil, said: []),
                              notes: MeetingNotes(summary: MeetingNotes.tooLittle))
            },
            // The fullest the ready panel gets: five to-dos and the line under them.
            GalleryState("K29", area, "Panel: notes ready, minutes with no notes") {
                let call = meet(since: 2_700)
                var notes = weeklyNotes
                notes.unwritten = [.init(start: 1_930, end: 2_645)]
                return banner(.ready(folder: "/var/empty/weekly", call: call),
                              record: record(of: call, event: weekly, said: opening), notes: notes)
            },
            GalleryState("K34", area, "Panel: notes of a meeting in the room, the first minute (heads-up)") {
                let call = room(since: 40)
                return banner(.recording(call, since: call.startedAt),
                              record: record(of: call, event: nil, said: roomOpening))
            },
            GalleryState("K35", area, "Panel: notes of a meeting in the room, past the first minute") {
                let call = room(since: 1_240)
                return banner(.recording(call, since: call.startedAt),
                              record: record(of: call, event: nil, said: roomTalk))
            },
            GalleryState("K36a", area, "Panel: a call under 5 minutes ended, not kept, with Keep this call") {
                banner(.idle, shortCall: .init(call: room(since: 240), endedAt: Date()))
            },
            GalleryState("K36", area, "Panel: room notes stopped when the Mac went to sleep, writing") {
                banner(.writing(room(since: 1_500)), endedBySleep: true)
            },
            GalleryState("K37", area, "Panel: room notes ready after the Mac went to sleep") {
                let call = room(since: 1_500)
                return banner(.ready(folder: "/var/empty/room", call: call), endedBySleep: true,
                              record: record(of: call, event: nil, said: roomTalk), notes: roomNotes)
            },
            // Said once a month, under the notes the Mac wrote instead. No
            // Upgrade button while `CloudNotesAllowance.offersUpgrade` is off.
            GalleryState("K51", area, "Panel: notes ready, this month's online notes used, no Upgrade yet") {
                let call = meet(since: 1_860)
                let until = Calendar.current.dateInterval(of: .month, for: Date())?.end ?? Date()
                return banner(.ready(folder: "/var/empty/weekly", call: call),
                              record: record(of: call, event: weekly, said: opening), notes: weeklyNotes,
                              allowanceUntil: until)
            },
            // Free's notes listen for `limit` minutes: a purple line in the
            // last five, then a quiet one once they stopped. The call goes on.
            GalleryState("K91", area, "Panel: Free, \(limit - 4) min in, notes stop at \(limit) min") {
                let call = faceTime(since: fromLimit(-4))
                return banner(.recording(call, since: call.startedAt),
                              record: record(of: call, event: withAna, said: launchTalk,
                                             jots: ["Pricing copy by Thursday"]),
                              listening: NotesListening(startedOn: PlanSnapshot(plan: .free, isPaid: false),
                                                        call: call, at: RunningTime.now() - fromLimit(-4)))
            },
            GalleryState("K92", area, "Panel: Free, notes stopped at \(limit) min, writing") {
                banner(.writing(faceTime(since: fromLimit(1))), stoppedAtLimit: true, event: withAna,
                       notesPlace: .transcriptOnly(.upgrade))
            },
            GalleryState("K93", area, "Panel: Free, notes ready after stopping at \(limit) min") {
                let call = meet(since: fromLimit(11))
                return banner(.ready(folder: "/var/empty/weekly", call: call), stoppedAtLimit: true,
                              record: record(of: call, event: weekly, said: opening), notes: weeklyNotes)
            },
            // With the server's key to seal to, Free goes on listening past
            // its limit and holds the rest for Pro (`LockedPart`).
            GalleryState("K99", area, "Panel: Free, \(limit - 4) min in, the rest will be kept") {
                let call = faceTime(since: fromLimit(-4))
                return banner(.recording(call, since: call.startedAt),
                              record: record(of: call, event: withAna, said: launchTalk,
                                             jots: ["Pricing copy by Thursday"]),
                              listening: NotesListening(startedOn: PlanSnapshot(plan: .free, isPaid: false),
                                                        call: call, at: RunningTime.now() - fromLimit(-4)),
                              locks: true)
            },
            GalleryState("K99a", area, "Panel: Free, \(limit + 4) min in, still listening") {
                let call = faceTime(since: fromLimit(4))
                return banner(.recording(call, since: call.startedAt), locked: true,
                              record: record(of: call, event: withAna, said: launchTalk,
                                             jots: ["Pricing copy by Thursday"]),
                              locks: true)
            },
            GalleryState("K99b", area, "Panel: Free, locked past \(limit) min, writing") {
                banner(.writing(faceTime(since: fromLimit(12))), locked: true, event: withAna,
                       notesPlace: .transcriptOnly(.upgrade), locks: true)
            },
            GalleryState("K99c", area, "Panel: Free, notes ready, the last 11 minutes kept") {
                let call = meet(since: fromLimit(11))
                return banner(.ready(folder: "/var/empty/weekly", call: call), locked: true,
                              record: lockedRecord(of: call, event: weekly, said: opening, past: 11 * 60),
                              notes: weeklyNotes, locks: true)
            },
            // A call that goes on without notes says why for as long as it
            // is on (`MeetingNotesFlow.notesOff`).
            // The transcript isn't reaching the disk: said while it lasts,
            // with how much isn't kept yet.
            GalleryState("K107a", area, "Panel: taking notes, the transcript can't be saved") {
                let call = meet(since: 1_860)
                return banner(.recording(call, since: call.startedAt),
                              record: record(of: call, event: weekly, said: opening + launchTalk),
                              saving: CallNotesSaving(failingSince: Date().addingTimeInterval(-40), savedLines: 2))
            },
            GalleryState("K100", area, "Panel: Free, this call follows one that used its \(limit) min, no notes") {
                banner(.idle, notesOff: .init(call: faceTime(since: 240), reason: .usedUp, since: Date()))
            },
            GalleryState("K100a", area, "Panel: Free, notes stopped at \(limit) min, the call goes on") {
                banner(.idle, notesOff: .init(call: faceTime(since: fromLimit(14)), reason: .limit, since: Date()))
            },
            GalleryState("K101", area, "Panel: notes ready, stopped because nobody spoke, Start again") {
                let call = meet(since: 2_700)
                return banner(.ready(folder: "/var/empty/weekly", call: call),
                              record: record(of: call, event: weekly, said: opening), notes: weeklyNotes,
                              notesOff: .init(call: call, reason: .silence, since: Date()))
            },
            GalleryState("K101a", area, "Panel: writing, the call app let go of the microphone, Start again") {
                let call = meet(since: 2_700)
                return banner(.writing(call), event: weekly,
                              notesOff: .init(call: call, reason: .appLetGo, since: Date()))
            },
            GalleryState("K102", area, "Panel: Free, the rest couldn't be kept at \(limit) min, writing") {
                let call = faceTime(since: fromLimit(1))
                return banner(.writing(call), stoppedAtLimit: true, event: withAna,
                              notesOff: .init(call: call, reason: .sealFailed, since: Date()))
            },
        ]
    }

    // MARK: - Drawing

    private static func banner(_ phase: MeetingNotesFlow.Phase, pausedSince: Date? = nil,
                               endedBySleep: Bool = false, stoppedAtLimit: Bool = false,
                               locked: Bool = false,
                               record: MeetingRecord? = nil, notes: MeetingNotes? = nil,
                               event: MeetingEvent? = nil,
                               allowanceUntil: Date? = nil, listening: NotesListening? = nil,
                               notesPlace: NotesPlace = .mac, locks: Bool = false,
                               startCheck: CallStartCheck? = nil,
                               shortCall: MeetingNotesFlow.ShortCall? = nil,
                               notesOff: MeetingNotesFlow.NotesOff? = nil,
                               saving: CallNotesSaving = CallNotesSaving()) -> some View {
        let flow = MeetingNotesFlow(previewing: phase, pausedSince: pausedSince, endedBySleep: endedBySleep,
                                    listening: listening, stoppedAtLimit: stoppedAtLimit, locked: locked,
                                    shortCall: shortCall, notesOff: notesOff)
        let model = MeetingNotesModel(previewing: flow, record: record, notes: notes, event: event,
                                      allowanceUntil: allowanceUntil, locks: locks, startCheck: startCheck,
                                      saving: saving)
        model.previewNotesPlace = notesPlace
        return MeetingNotesBanner(meetings: model)
    }

    /// The start check after one look.
    private static func check(mic: Bool, theirs: Bool, refused: Bool = false) -> CallStartCheck {
        var check = CallStartCheck()
        check.update(micHeard: mic, micRefused: false, theirsHeard: theirs, theirsNotAllowed: refused,
                     lastCallRefused: false, now: Date())
        return check
    }

    /// The card while notes are taken of the weekly sync on Meet, 19 minutes
    /// in, for the Calls tab's rows to draw above the tab as the panel does.
    static func takingNotesOfWeekly(paused: Bool) -> some View {
        let call = meet(since: 19 * 60)
        return banner(.recording(call, since: call.startedAt),
                      pausedSince: paused ? Date().addingTimeInterval(-38) : nil,
                      record: record(of: call, event: weekly, said: opening), event: weekly)
    }

    // MARK: - Made-up calls

    /// A Google Meet tab in Chrome, `since` seconds in.
    private static func meet(since seconds: TimeInterval = 0) -> OngoingCall {
        OngoingCall(bundleID: "com.google.Chrome", appName: "Google Chrome",
                    startedAt: Date().addingTimeInterval(-seconds), site: .googleMeet)
    }

    /// A FaceTime call, `since` seconds in.
    private static func faceTime(since seconds: TimeInterval) -> OngoingCall {
        OngoingCall(bundleID: "com.apple.FaceTime", appName: "FaceTime",
                    startedAt: Date().addingTimeInterval(-seconds))
    }

    /// Notes taken by hand of a meeting in the room, `since` seconds in.
    private static func room(since seconds: TimeInterval) -> OngoingCall {
        .inPerson(at: Date().addingTimeInterval(-seconds))
    }

    private static var weekly: MeetingEvent {
        MeetingEvent(title: "Weekly product sync", start: Date(), attendees: ["Ana", "Marc", "Lucía"])
    }

    /// One other person on the invite, so "Them" reads as her name.
    private static var withAna: MeetingEvent {
        MeetingEvent(title: "", start: Date(), attendees: ["Ana"])
    }

    private static func record(of call: OngoingCall, event: MeetingEvent?, said: [MeetingSegment],
                               jots: [String] = [], ended: Bool = false) -> MeetingRecord {
        var record = MeetingRecord(bundleID: call.bundleID, appName: call.appName, site: call.site,
                                   startedAt: call.startedAt, endedAt: ended ? Date() : nil,
                                   languages: ["en-GB"], event: event)
        said.forEach { record.add($0) }
        for (index, text) in jots.enumerated() {
            record.jot(text, at: 120 + Double(index) * 90)
        }
        return record
    }

    /// A finished call locked at Free's limit and heard `past` seconds more,
    /// sealed to a key made up for the drawing.
    static func lockedRecord(of call: OngoingCall, event: MeetingEvent?, said: [MeetingSegment],
                             past: TimeInterval) -> MeetingRecord {
        var record = record(of: call, event: event, said: said)
        let from = PlanLimits.freeNotesListen
        if let sealer = try? CallLock.Sealer(publicKey: Curve25519.KeyAgreement.PrivateKey().publicKey,
                                             machine: nil, keptUntil: CallLock.keptUntil(startedAt: call.startedAt),
                                             from: from) {
            record.locked = sealer.part
            record.add(MeetingSegment(speaker: .them, start: from + 20, end: from + 26,
                                      text: "Made up, and sealed."), sealing: sealer)
        }
        record.endedAt = call.startedAt.addingTimeInterval(from + past)
        return record
    }

    private static let opening: [MeetingSegment] = [
        MeetingSegment(speaker: .them, start: 3, end: 8, text: "Hi all, can everyone hear me?"),
        MeetingSegment(speaker: .me, start: 9, end: 12, text: "Loud and clear."),
    ]

    private static let launchTalk: [MeetingSegment] = [
        MeetingSegment(speaker: .them, start: 300, end: 309,
                       text: "So the twentieth still holds if the pricing page is done by Friday."),
        MeetingSegment(speaker: .me, start: 310, end: 315,
                       text: "Ana, can you have the copy by Thursday?"),
        MeetingSegment(speaker: .them, start: 316, end: 324,
                       text: "Yes, the copy is fine. The pictures are the slow part, they need another round."),
        MeetingSegment(speaker: .me, start: 325, end: 331,
                       text: "Then let's keep the old pictures and swap them after launch."),
        MeetingSegment(speaker: .them, start: 332, end: 336, text: "Fine by me. I'll tell the others."),
    ]

    /// The room's first words, before the voice model has numbered anyone.
    private static let roomOpening: [MeetingSegment] = [
        MeetingSegment(speaker: .them, start: 6, end: 11, text: "Shall we start? Everyone's here."),
        MeetingSegment(speaker: .them, start: 14, end: 22,
                       text: "Yes. First thing is the shop opening hours for December."),
    ]

    /// Three voices in the room, numbered in the order they first spoke.
    private static let roomTalk: [MeetingSegment] = [
        MeetingSegment(speaker: .them, start: 1_150, end: 1_158,
                       text: "So we open on Sundays from the first of December.", person: 1),
        MeetingSegment(speaker: .them, start: 1_160, end: 1_167,
                       text: "Then we need one more person on the weekend rota.", person: 2),
        MeetingSegment(speaker: .them, start: 1_169, end: 1_176,
                       text: "I can ask Laura. She asked for more hours last month.", person: 3),
        MeetingSegment(speaker: .them, start: 1_178, end: 1_183,
                       text: "Good. Let's have the rota done by Friday.", person: 1),
    ]

    private static var roomNotes: MeetingNotes {
        MeetingNotes(
            summary: "The shop opens on Sundays from the first of December. One more person is needed on the weekend rota, and Laura may take the extra hours.",
            todos: [
                .init(text: "Ask Laura about the weekend hours", owner: "Person 3", sources: [3], at: 1_169),
                .init(text: "Finish the December rota by Friday", owner: "Person 1", sources: [4], at: 1_178),
            ],
            decisions: [.init(text: "Open on Sundays from the first of December.", sources: [1], at: 1_150)])
    }

    private static var weeklyNotes: MeetingNotes {
        MeetingNotes(
            summary: "The launch stays on the twentieth, as long as the pricing page is finished by Friday. Ana has the copy by Thursday; the new pictures wait until after launch. Marc raised the support inbox, which nobody owns yet.",
            todos: [
                .init(text: "Pricing page copy by Thursday", owner: "Ana", sources: [3], at: 316),
                .init(text: "Tell the others the launch date holds", owner: "Marc", sources: [5], at: 332),
                .init(text: "Swap in the new pictures after launch", sources: [4], at: 325),
                .init(text: "Find an owner for the support inbox", owner: "Lucía", sources: [6], at: 400),
                .init(text: "Book the launch retro", sources: [7], at: 520),
            ],
            decisions: [.init(text: "Launch stays on the twentieth.", sources: [1], at: 300)])
    }
}
