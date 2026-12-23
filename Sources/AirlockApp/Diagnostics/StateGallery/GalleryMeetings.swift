import CryptoKit
import SwiftUI
import AirlockCore

/// The call notes window (K), drawn from made-up calls. The page is written
/// by `MeetingFiles.notesPage`, so its layout is the one a real call gets.
///
/// Then the compact island through a call with notes, from the ask to "Notes
/// ready", through `GalleryIsland.compact`: Core resolves both halves, so a
/// row cannot show a slot the ladder would never pick.
@MainActor
enum GalleryMeetings {
    static let area = "Call notes"
    /// Free's limit in minutes: the states around it are drawn relative to it.
    private static var limit: Int { PlanLimits.freeNotesListenMinutes }

    static var states: [GalleryState] {
        [
            GalleryState("K1", area, "Window: a call's notes", ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: calls, tab: .notes))
            },
            GalleryState("K2", area, "Window: the transcript", ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: calls, tab: .transcript))
            },
            GalleryState("K3", area, "Window: notes still being written", ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: [unsummarised] + calls, tab: .notes))
            },
            GalleryState("K4", area, "Window: no calls yet", ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: [], tab: .notes))
            },
            // The light is drawn at full strength and left there: the gallery
            // runs no tasks, so neither the fade nor the scroll happens.
            GalleryState("K20", area, "Window: tapped a line, the transcript shows where it was said",
                         ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: calls, tab: .transcript, spotlightAt: 23))
            },
            GalleryState("K21", area, "Window: one-to-one call, names instead of Them",
                         ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: [checkIn] + calls, tab: .transcript))
            },
            GalleryState("K28", area, "Window: notes with minutes the model couldn't write",
                         ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: [overrun] + calls, tab: .notes))
            },
            GalleryState("K31", area, "Window: notes written from a Spanish listening of a Catalan stretch",
                         ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: [intoCatalan] + calls, tab: .notes))
            },
            // The to-do was written from the Spanish listening and opens the
            // Catalan line said at the same moment.
            GalleryState("K32", area, "Window: \"Catalan from 10:12\", a to-do from the Spanish listening tapped",
                         ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: [intoCatalan] + calls, tab: .transcript, spotlightAt: 624))
            },
            // The search reads names, notes and what was said; the list keeps
            // only what matches, and the first match is shown.
            GalleryState("K39", area, "Window: searching \"budget\"", ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: [intoCatalan] + calls, tab: .notes, search: "budget"))
            },
            // Where in each call the words are: the time and a piece of the
            // line under the call, how many places beside it, and "1 of N
            // in this call" with the arrows ⌘G presses (review CALL-13).
            GalleryState("K39a", area, "Window: searching \"pictures\", opened where it was said",
                         ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: calls, tab: .transcript,
                                        spotlightAt: Self.firstSaid("pictures", in: calls), search: "pictures"))
            },
            // One list with no day headings, each row saying its day
            // (review CALL-12).
            GalleryState("K39b", area, "Window: calls sorted longest first", ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: [intoCatalan, checkIn] + calls, tab: .notes, sort: .longest))
            },
            GalleryState("K40", area, "Window: a search that finds nothing", ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: [intoCatalan] + calls, tab: .notes, search: "giraffe"))
            },
            GalleryState("K41", area, "Window: notes being taken, \"Stop notes\" at the foot of the list",
                         ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: calls, tab: .notes, hand: .stop))
            },
            // A meeting in the room: three voices told apart, nobody named,
            // so nobody is "You" yet.
            GalleryState("K42", area, "Window: a meeting in the room, \"Name people\" beside the tabs",
                         ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: [room()] + calls, tab: .notes))
            },
            GalleryState("K43", area, "Window: \"Who's who\", one voice heard saying its name",
                         ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: [room()] + calls, tab: .notes, naming: true))
            },
            GalleryState("K44", area, "Window: \"Who's who\" opened again, \"That's me\" and Marc already given",
                         ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: [room(named: [MeetingVoiceName(voice: 1, name: "", isYou: true),
                                                                  MeetingVoiceName(voice: 2, name: "Marc")])] + calls,
                                        tab: .notes, naming: true))
            },
            GalleryState("K44b", area, "Window: \"Who's who\" asks once whether to remember voices",
                         ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: [room()] + calls, tab: .notes, naming: true),
                       store: notAskedStore)
            },
            // Remembering: Marc's voice was known surely, so he is named "by
            // voice"; Person 3 sounds a bit like Núria, so it is a question.
            GalleryState("K44c", area, "Window: \"Who's who\" remembering, Marc by voice and \"Sounds like Núria\"",
                         ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: [room(named: [MeetingVoiceName(voice: 2, name: "Marc", guessed: true)])]
                                            + calls,
                                        tab: .notes, naming: true,
                                        soundsLike: [3: .maybe([VoiceBook.Who(name: "Núria")])]),
                       store: rememberingStore)
            },
            GalleryState("K45", area, "Window: the notes once everyone is named", ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: [room(named: everyone)] + calls, tab: .notes))
            },
            GalleryState("K46", area, "Window: the transcript once everyone is named",
                         ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: [room(named: everyone)] + calls, tab: .transcript))
            },
            // The box itself: on screen it hangs off the name that was
            // clicked, in a popover the gallery cannot draw.
            GalleryState("K47", area, "Box: \"Who is Person 3?\" from a name in the transcript",
                         ground: .window, width: 280) {
                let call = room(named: Array(everyone.prefix(2)))
                CallNotesRename(call: call, voice: 3)
                    .environment(CallNotesLibrary(previewing: [call], tab: .transcript))
                    .background(Color(white: 0.16))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(20)
            },

            // A note taken alone: one voice heard, so nothing was numbered.
            // The room is one voice that can be named, or be you.
            GalleryState("K70", area, "Window: a note taken alone, \"Who's who\" offers its one voice",
                         ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: [alone()] + calls, tab: .transcript, naming: true))
            },
            GalleryState("K71", area, "Box: \"Who is Someone?\" from a note taken alone",
                         ground: .window, width: 280) {
                let call = alone()
                CallNotesRename(call: call, voice: MeetingRecord.otherSide)
                    .environment(CallNotesLibrary(previewing: [call], tab: .transcript))
                    .background(Color(white: 0.16))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(20)
            },
            GalleryState("K72", area, "Window: a note taken alone, once \"That's me\" is saved",
                         ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: [alone(named: [MeetingVoiceName(voice: MeetingRecord.otherSide,
                                                                                    name: "", isYou: true)])] + calls,
                                        tab: .transcript))
            },

            // A recording somebody already has, added to the window: "Add a
            // recording…" is under "Take notes" on every state above.
            GalleryState("K48", area, "Window: a recording held over the window, its name and length",
                         ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: calls, tab: .notes,
                                        dropping: .init(fileName: recordingFile, seconds: 40 * 60)))
            },
            GalleryState("K49", area, "Window: a recording being read, a third of the way",
                         ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: [recording] + calls, tab: .notes,
                                        reading: reading(.listening, heard: 14 * 60)))
            },
            GalleryState("K50", area, "Window: a recording read, the notes being written",
                         ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: [recording] + calls, tab: .notes,
                                        reading: reading(.notes, heard: 40 * 60)))
            },
            // With room for words the button says it; down to its icon, the
            // word hangs just below. A call still on has no "Name people".
            GalleryState("K61", area, "Window: Copy pressed mid-call, it says \"Copied\" for a moment",
                         ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: [ongoing(checkIn)] + calls, tab: .transcript, copied: true))
            },
            GalleryState("K62", area, "Window: Copy pressed beside \"Name people\", \"Copied\" below its icon",
                         ground: .window, width: size.width) {
                window(CallNotesLibrary(previewing: calls, tab: .transcript, copied: true))
            },

            // Plans: who wrote the notes, said at their foot, and what each
            // plan offers beside them. Free sees every offer, tagged.
            GalleryState("K80", area, "Window: Free, the first \(limit) minutes, written on the Mac",
                         ground: .window, width: size.width) {
                wholePage(budget(on: .free, .mac(at: budgetEnd, why: .plan, plan: PlanSnapshot(plan: .free, isPaid: false)),
                              stopped: true))
            },
            GalleryState("K80a", area, "Window: Free, heard past \(limit) minutes, the last 12 kept for Pro",
                         ground: .window, width: size.width) {
                wholePage(budget(on: .free, .mac(at: budgetEnd, why: .plan, plan: PlanSnapshot(plan: .free, isPaid: false)),
                              stopped: true, locked: .kept))
            },
            GalleryState("K80b", area, "Window: Free, the transcript ends with 12 more minutes waiting",
                         ground: .window, width: size.width) {
                wholePage(budget(on: .free, .mac(at: budgetEnd, why: .plan, plan: PlanSnapshot(plan: .free, isPaid: false)),
                              stopped: true, locked: .kept, tab: .transcript, onlyFrom: 25 * 60))
            },
            GalleryState("K80c", area, "Window: Free, a week on, the kept minutes removed",
                         ground: .window, width: size.width) {
                wholePage(budget(on: .free, .mac(at: budgetEnd, why: .plan, plan: PlanSnapshot(plan: .free, isPaid: false)),
                              stopped: true, locked: .removed))
            },
            // On a paid plan the kept minutes open by themselves; when they
            // haven't, the page says why, never "Pro opens them".
            GalleryState("K80d", area, "Window: Pro, the kept minutes not open yet, the server couldn't be reached",
                         ground: .window, width: size.width) {
                wholePage(budget(on: .pro, .mac(at: budgetEnd, why: .plan, plan: PlanSnapshot(plan: .free, isPaid: false)),
                              stopped: true, locked: .kept, problem: .unreachable))
            },
            GalleryState("K80e", area, "Window: Pro, the transcript ends with minutes that can't be opened on this Mac",
                         ground: .window, width: size.width) {
                wholePage(budget(on: .pro, .mac(at: budgetEnd, why: .plan, plan: PlanSnapshot(plan: .free, isPaid: false)),
                              stopped: true, locked: .kept, tab: .transcript, onlyFrom: 25 * 60, problem: .cantOpen))
            },
            GalleryState("K82", area, "Window: Pro, written online", ground: .window, width: size.width) {
                wholePage(budget(on: .pro, .online(model: "openai/gpt-6.1-sol", at: budgetEnd,
                                                plan: PlanSnapshot(plan: .pro, isPaid: true))))
            },
            GalleryState("K83", area, "Window: Pro, this month's online notes used up, the Mac wrote these",
                         ground: .window, width: size.width) {
                wholePage(budget(on: .pro, .mac(at: budgetEnd, why: .allowanceUsed,
                                              plan: PlanSnapshot(plan: .pro, isPaid: true),
                                              backOn: monthAhead),
                              online: .init(exists: true, settingOn: true, blocked: true)))
            },
            GalleryState("K84", area, "Window: Pro, the online service didn't answer, the Mac wrote these",
                         ground: .window, width: size.width) {
                wholePage(budget(on: .pro, .mac(at: budgetEnd, why: .serviceDown,
                                             plan: PlanSnapshot(plan: .pro, isPaid: true))))
            },
            // Share (release F, row F1): what leaves the window, made by the
            // same code Share runs. The menu itself is macOS's and is not drawn.
            GalleryState("K120", area, "Shared as PDF: Pro, notes and to-dos (page 1)",
                         ground: .window, width: 680) {
                sharedPDF(budget(on: .pro, .online(model: "openai/gpt-6.1-sol", at: budgetEnd,
                                                   plan: PlanSnapshot(plan: .pro, isPaid: true))),
                          transcript: false)
            },
            GalleryState("K121", area, "Shared as PDF: Free past \(limit) minutes, the Pro line and the transcript (page 1)",
                         ground: .window, width: 680) {
                sharedPDF(budget(on: .free, .mac(at: budgetEnd, why: .plan, plan: PlanSnapshot(plan: .free, isPaid: false)),
                                 stopped: true, written: false, locked: .kept),
                          transcript: true)
            },
            GalleryState("K122", area, "Copy for Slack: Pro, the text that goes on the clipboard",
                         ground: .window, width: 680) {
                sharedText(budget(on: .pro, .online(model: "openai/gpt-6.1-sol", at: budgetEnd,
                                                    plan: PlanSnapshot(plan: .pro, isPaid: true))),
                           transcript: false, as: .slack)
            },
            GalleryState("K123", area, "Copy for Slack: Free, the Pro line and the start of the transcript",
                         ground: .window, width: 680) {
                sharedText(budget(on: .free, .mac(at: budgetEnd, why: .plan, plan: PlanSnapshot(plan: .free, isPaid: false)),
                                  written: false, titleOnly: "Marketing budget and offsite dates"),
                           transcript: true, as: .slack)
            },
            GalleryState("K124", area, "Save as Markdown: Pro with its transcript (the file's start)",
                         ground: .window, width: 680) {
                sharedText(budget(on: .pro, .online(model: "openai/gpt-6.1-sol", at: budgetEnd,
                                                    plan: PlanSnapshot(plan: .pro, isPaid: true))),
                           transcript: true, as: .markdown)
            },
            GalleryState("K125", area, "Email: Pro, the body of the new message",
                         ground: .window, width: 680) {
                sharedText(budget(on: .pro, .online(model: "openai/gpt-6.1-sol", at: budgetEnd,
                                                    plan: PlanSnapshot(plan: .pro, isPaid: true))),
                           transcript: false, as: .email)
            },
            GalleryState("K85", area, "Window: Free, no notes, titled by Apple Intelligence",
                         ground: .window, width: size.width) {
                wholePage(budget(on: .free, .mac(at: budgetEnd, why: .plan, plan: PlanSnapshot(plan: .free, isPaid: false)),
                              written: false, titleOnly: "Marketing budget and offsite dates"))
            },
            // Free's one try of Pro's notes (FreeNotesTry): offered on the
            // card while this Mac never had it, then Pro's notes with a line
            // that says so, and gone for good once used.
            GalleryState("K85f", area, "Window: Free, no notes, the one free try of Pro notes offered",
                         ground: .window, width: size.width) {
                wholePage(budget(on: .free, .mac(at: budgetEnd, why: .plan, plan: PlanSnapshot(plan: .free, isPaid: false)),
                              written: false, titleOnly: "Marketing budget and offsite dates", freeTryUsed: false))
            },
            GalleryState("K85g", area, "Window: Free, after the free try: Pro's notes, the line and Get Pro",
                         ground: .window, width: size.width) {
                wholePage(budget(on: .free, .freeTry(model: "openai/gpt-6.1-sol", at: budgetEnd)))
            },
            GalleryState("K85h", area, "Window: Free, the server says this Mac already had its free try",
                         ground: .window, width: size.width) {
                wholePage(budget(on: .free, .mac(at: budgetEnd, why: .plan, plan: PlanSnapshot(plan: .free, isPaid: false)),
                              written: false, redone: FreeNotesTry.said(.used),
                              titleOnly: "Marketing budget and offsite dates"))
            },
            GalleryState("K85i", area, "Window: Free, free tries busy today, the offer kept",
                         ground: .window, width: size.width) {
                wholePage(budget(on: .free, .mac(at: budgetEnd, why: .plan, plan: PlanSnapshot(plan: .free, isPaid: false)),
                              written: false, redone: FreeNotesTry.said(.busy),
                              titleOnly: "Marketing budget and offsite dates", freeTryUsed: false))
            },
            // A late payment is still Pro: paused, never "on Pro".
            GalleryState("K85a", area, "Window: Pro, payment late, no notes: paused until it goes through",
                         ground: .window, width: size.width) {
                wholePage(budget(on: .pro, .mac(at: budgetEnd, why: .plan,
                                             plan: PlanSnapshot(plan: .pro, isPaid: false, paymentLate: true)),
                              written: false, titleOnly: "Marketing budget and offsite dates", paymentLate: true))
            },
            // The same call after upgrading: nothing is "on Pro" for
            // somebody on it, and its notes can be written now.
            GalleryState("K85p", area, "Window: Pro, a call kept on Free with no notes yet",
                         ground: .window, width: size.width) {
                wholePage(budget(on: .pro, .mac(at: budgetEnd, why: .plan, plan: PlanSnapshot(plan: .free, isPaid: false)),
                              written: false, titleOnly: "Marketing budget and offsite dates"))
            },
            GalleryState("K86", area, "Window: Free, no notes, no Apple Intelligence: titled by the day",
                         ground: .window, width: size.width) {
                wholePage(budget(on: .free, .mac(at: budgetEnd, why: .plan, plan: PlanSnapshot(plan: .free, isPaid: false)),
                              written: false, titleOnly: ""))
            },
            GalleryState("K86a", area, "Window: Pro, notes online switched off, titled by Apple Intelligence",
                         ground: .window, width: size.width) {
                wholePage(budget(on: .pro, .mac(at: budgetEnd, why: .setting, plan: PlanSnapshot(plan: .pro, isPaid: true)),
                              written: false, titleOnly: "Marketing budget and offsite dates"))
            },
            GalleryState("K86b", area, "Window: Lifetime, Apple Intelligence switched off",
                         ground: .window, width: size.width) {
                wholePage(budget(on: .lifetime, .mac(at: budgetEnd, why: .plan, plan: PlanSnapshot(plan: .lifetime, isPaid: true)),
                              written: false, noModel: .needsAppleIntelligence))
            },
            GalleryState("K87", area, "Window: Pro, notes online were off, redo pressed while offline",
                         ground: .window, width: size.width) {
                wholePage(budget(on: .pro, .mac(at: budgetEnd, why: .setting, plan: PlanSnapshot(plan: .pro, isPaid: true)),
                              redone: CallNotesLibrary.said(.offline)))
            },
            // A Mac without Apple Intelligence can't write the notes itself,
            // so when the online service is down the page waits for it
            // (`CloudNotesRedo`). `--outage --no-apple-intelligence` shows
            // these live.
            GalleryState("K94", area, "Window: Pro, no Apple Intelligence, the online service didn't answer, notes later",
                         ground: .window, width: size.width) {
                wholePage(budget(on: .pro, .noNotes(.failed, at: budgetEnd,
                                                     notBefore: budgetEnd.addingTimeInterval(CloudNotesRedo.retryWaits[0])),
                                 written: false, noModel: .needsAppleIntelligence))
            },
            GalleryState("K95", area, "Window: Pro, no Apple Intelligence, offline when the call ended, notes later",
                         ground: .window, width: size.width) {
                wholePage(budget(on: .pro, .noNotes(.offline, at: budgetEnd),
                                 written: false, noModel: .needsAppleIntelligence))
            },
            GalleryState("K88", area, "What each plan writes: on Free, opens on Pro",
                         ground: .window, width: NotesComparisonView.size.width) {
                comparison(on: .free)
            },
            GalleryState("K88a", area, "What each plan writes: on Free, Free picked",
                         ground: .window, width: NotesComparisonView.size.width) {
                comparison(on: .free, picked: .free)
            },
            GalleryState("K88b", area, "What each plan writes: on Pro, nothing offered",
                         ground: .window, width: NotesComparisonView.size.width) {
                comparison(on: .pro)
            },

            onCall("K5", "Compact: call starts, \"Notes?\" for 10 s") { .ask },
            onCall("K6", "Compact: notes still on offer (purple pencil)") { .offer },
            onCall("K7", "Compact: \"Always\" counting down to the notes") {
                .startingSoon(Date().addingTimeInterval(MeetingNotesFlow.countdown))
            },
            onCall("K8", "Compact: taking notes (breathing dot)") { .recording },
            onCall("K9", "Compact: taking notes, muted in the call") { .muted },
            onCall("K10", "Compact: notes paused") { .paused },
            GalleryIsland.compact("K11", "Compact: call over, writing the notes",
                                  CompactIslandInput(now: now, callNotes: .writing, callNotesAt: now),
                                  area: area),
            GalleryIsland.compact("K12", "Compact: notes ready, two to-dos",
                                  CompactIslandInput(now: now, callNotes: .ready(todos: 2),
                                                     callNotesAt: now.addingTimeInterval(-2)),
                                  area: area),
            GalleryIsland.compact("K98", "Compact: call saved, notes later (written online once the service answers)",
                                  CompactIslandInput(now: now, callNotes: .later,
                                                     callNotesAt: now.addingTimeInterval(-2)),
                                  area: area),
            GalleryIsland.compact("K98a", "Compact: Free, transcript saved, no notes",
                                  CompactIslandInput(now: now, callNotes: .saved,
                                                     callNotesAt: now.addingTimeInterval(-2)),
                                  area: area),
            GalleryIsland.compact("K33a", "Compact: call over, under 5 minutes, not kept",
                                  CompactIslandInput(now: now, callNotes: .notKept,
                                                     callNotesAt: now.addingTimeInterval(-2)),
                                  area: area),
            GalleryIsland.compact("K33", "Compact: call over, too little said for notes",
                                  CompactIslandInput(now: now, callNotes: .tooLittleSaid,
                                                     callNotesAt: now.addingTimeInterval(-2)),
                                  area: area),
            // Notes started by hand with no call: the pill is the same, the
            // icon is the room's.
            GalleryIsland.compact("K38", "Compact: taking notes of a meeting in the room",
                                  CompactIslandInput(now: now, call: .inPerson(at: now.addingTimeInterval(-1_240))),
                                  area: area, notesMark: { .recording }),
            // Free's notes listen for `limit` minutes. The words take the
            // timer's place for 30 s, so the closed notch never grows for them.
            onCall("K89", "Compact: Free, \(limit - 5) min in, \"notes stop at \(limit) min\"", minutes: Double(limit - 5),
                   limit: { CallNotesLimit(word: .stopsSoon, since: Date()) }) { .recording },
            onCall("K90", "Compact: Free, \(limit) min in, \"notes stopped\"", minutes: Double(limit),
                   limit: { CallNotesLimit(notice: .off(.limit), since: Date()) }) { .off },
            // What stays once the 30 s of words are over: a mark for as
            // long as it is true (`CallPillNotice`).
            onCall("K90a", "Compact: notes off for the rest of the call (struck pencil)", minutes: Double(limit + 9),
                   limit: { CallNotesLimit(notice: .off(.limit), since: Date().addingTimeInterval(-600)) }) { .off },
            onCall("K103", "Compact: Free, this call follows one that used its \(limit) min", minutes: 1,
                   limit: { CallNotesLimit(notice: .off(.usedUp), since: Date()) }) { .off },
            onCall("K104", "Compact: notes stopped, nobody spoke for 15 min", minutes: 40,
                   limit: { CallNotesLimit(notice: .off(.silence), since: Date()) }) { .off },
            onCall("K105", "Compact: Free, \(limit - 5) min in, the rest will be kept", minutes: Double(limit - 5),
                   limit: { CallNotesLimit(word: .locksSoon, since: Date()) }) { .recording },
            onCall("K105a", "Compact: Free, past \(limit) min, still heard, the rest kept (lock)",
                   minutes: Double(limit + 9),
                   limit: { CallNotesLimit(word: .stillListening, since: Date().addingTimeInterval(-600)) }) { .sealed },
            // A side that isn't heard: the words for 30 s, then the amber
            // mark for as long as it is true.
            onCall("K106", "Compact: \"Other side isn't heard\"", minutes: 6,
                   limit: { CallNotesLimit(notice: .notHeard(.them), since: Date()) }) { .problem },
            onCall("K106a", "Compact: a side still isn't heard (amber mark)", minutes: 9,
                   limit: { CallNotesLimit(notice: .notHeard(.them), since: Date().addingTimeInterval(-180)) }) { .problem },
            onCall("K107", "Compact: \"Notes aren't saving\"", minutes: 31,
                   limit: { CallNotesLimit(notice: .notSaving, since: Date()) }) { .problem },
            GalleryIsland.compact("K108", "Compact: room notes stopped at \(limit) min, no call pill to say it",
                                  CompactIslandInput(now: now, callNotes: .stopped(.limit),
                                                     callNotesAt: now.addingTimeInterval(-2)),
                                  area: area),
        ]
    }

    /// A FaceTime call twelve minutes in (or `minutes`), with the notes'
    /// `mark` on its pill and Free's `limit` word, if any, beside it.
    private static func onCall(_ id: String, _ name: String, minutes: Double = 734 / 60,
                               limit: @escaping @MainActor () -> CallNotesLimit? = { nil },
                               mark: @escaping @MainActor () -> MeetingNotesFlow.PillMark) -> GalleryState {
        let call = OngoingCall(bundleID: "com.apple.FaceTime", appName: "FaceTime",
                               startedAt: now.addingTimeInterval(-minutes * 60))
        return GalleryIsland.compact(id, name, CompactIslandInput(now: now, call: call),
                                     area: area, notesMark: mark, notesLimit: limit)
    }

    static let size = CGSize(width: 780, height: 560)

    /// Sample calls on their notes, for the Airlock window's picture in the
    /// Settings rows.
    static func sampleLibrary() -> CallNotesLibrary {
        CallNotesLibrary(previewing: calls, tab: .notes)
    }

    /// `store` stands in for this Mac's settings: by default "Remember
    /// voices" is off and was offered already, so no picture asks.
    /// When the first call first says `word`: where a search opens it.
    private static func firstSaid(_ word: String, in calls: [CallNotesLibrary.Call]) -> TimeInterval? {
        guard let call = calls.first else { return nil }
        return CallSearch.find(word, in: CallSearch.Document(record: call.record, page: call.page))?.moments.first
    }

    private static func window(_ library: CallNotesLibrary, store: UserDefaults = askedStore) -> some View {
        CallNotesView().environment(library).frame(width: size.width, height: size.height)
            .defaultAppStorage(store)
    }

    private static let askedStore = settings("voices-asked", [VoicePrintModel.offeredKey: true])
    /// Nothing asked yet: "Who's who" offers to remember voices.
    private static let notAskedStore = settings("voices-not-asked", [:])
    /// "Remember voices" on.
    private static let rememberingStore = settings("voices-remembered",
                                                   [VoicePrintModel.offeredKey: true, VoicePrintModel.rememberKey: true])

    /// A settings suite holding exactly `values`, written rather than
    /// registered: registered values are shared by every suite in the
    /// process, so one picture's would show in all of them. It leaves a
    /// small `com.airlock.state-gallery.*` file in Preferences, rewritten
    /// each run and read by nothing else.
    static func settings(_ name: String, _ values: [String: Bool]) -> UserDefaults {
        let suite = "com.airlock.state-gallery.\(name)"
        guard let store = UserDefaults(suiteName: suite) else { return .standard }
        store.removePersistentDomain(forName: suite)
        values.forEach { store.set($1, forKey: $0) }
        return store
    }

    /// The window tall enough for a whole page of notes, down to what is
    /// offered under its last line, which a window of `size` scrolls to.
    private static func wholePage(_ library: CallNotesLibrary) -> some View {
        CallNotesView().environment(library).frame(width: size.width, height: 1_000)
    }

    private static let now = Date()

    /// A stand-up on the calendar with two others: the person typed two
    /// notes, marked the moment the pictures were settled, and paused the
    /// notes for a minute in the middle.
    private static var standUp: MeetingRecord {
        let started = Calendar.current.date(bySettingHour: 10, minute: 2, second: 0, of: now) ?? now
        var record = MeetingRecord(
            bundleID: "com.google.Chrome", appName: "Google Chrome", site: .googleMeet,
            startedAt: started, endedAt: started.addingTimeInterval(14 * 60), languages: ["en-GB"],
            segments: [
                MeetingSegment(speaker: .them, start: 4, end: 11,
                               text: "Morning. Shall we start with the launch date, since that's what everyone's asking about?"),
                MeetingSegment(speaker: .me, start: 12, end: 22,
                               text: "Yes. I think the twentieth still works if the pricing page is done by Friday."),
                MeetingSegment(speaker: .them, start: 23, end: 31,
                               text: "Ana said she can have the copy by Thursday. The pictures are the slow part."),
                MeetingSegment(speaker: .me, start: 95, end: 104,
                               text: "Then let's keep the old pictures for now and swap them after launch."),
                MeetingSegment(speaker: .them, start: 108, end: 114,
                               text: "Fine by me. I'll tell the others."),
                MeetingSegment(speaker: .me, start: 196, end: 205,
                               text: "One more thing: I'll check the analytics before the twentieth."),
                MeetingSegment(speaker: .them, start: 207, end: 212,
                               text: "Great, send me what you find."),
            ],
            event: MeetingEvent(title: "Launch stand-up", start: started, attendees: ["Ana García", "Tom Reed"]))
        record.jot("Ana: copy by Thursday", at: 30)
        record.mark(at: 106)
        record.pause(at: 130)
        record.resume(at: 190)
        record.jot("Ask Tom about the press list", at: 215)
        return record
    }

    private static var standUpPage: String {
        MeetingFiles.notesPage(for: standUp, notes: MeetingNotes(
            summary: "A quick check on the launch. The twentieth still holds if the pricing page is finished by Friday; the new pictures can wait until after launch.",
            todos: [.init(text: "Pricing page copy by Thursday", owner: "Ana García", sources: [3], at: 23),
                    .init(text: "Check the analytics before the twentieth", owner: "You", sources: [6], at: 196),
                    .init(text: "Tell the others about the plan", sources: [5], at: 108)],
            decisions: [.init(text: "Launch stays on the twentieth.", sources: [2], at: 12),
                        .init(text: "Keep the old pictures until after launch.", sources: [4], at: 95)],
            keyPoints: [.init(text: "The pictures are the slowest part of the pricing page.", sources: [3], at: 23)]))
    }

    /// A call the calendar says was with one person, whose name is long
    /// enough to need the second line.
    /// `call` as if it had not ended yet.
    private static func ongoing(_ call: CallNotesLibrary.Call) -> CallNotesLibrary.Call {
        var record = call.record
        record.endedAt = nil
        return CallNotesLibrary.Call(folder: call.folder, record: record, page: nil)
    }

    private static var checkIn: CallNotesLibrary.Call {
        let started = now.addingTimeInterval(-2 * 3_600)
        let record = MeetingRecord(
            bundleID: "us.zoom.xos", appName: "Zoom", startedAt: started,
            endedAt: started.addingTimeInterval(22 * 60), languages: ["en-GB"],
            segments: [
                MeetingSegment(speaker: .them, start: 3, end: 9,
                               text: "Hi! Sorry I'm a minute late, the last call ran over."),
                MeetingSegment(speaker: .me, start: 10, end: 16,
                               text: "No problem. How did the interviews go?"),
                MeetingSegment(speaker: .them, start: 17, end: 30,
                               text: "Really well. Two of the five want to try it next week, and one asked about a team plan."),
                MeetingSegment(speaker: .me, start: 32, end: 38,
                               text: "Good. Send me their names and I'll set them up."),
            ],
            event: MeetingEvent(title: "Weekly check-in", start: started, attendees: ["Mariana García-Robles"]))
        return CallNotesLibrary.Call(folder: URL(fileURLWithPath: "/var/empty/check-in"), record: record, page: nil)
    }

    /// A call in Spanish that moved into Catalan at 10:12: Jordi first, the
    /// person half a minute later. Apple's notes writer cannot read Catalan,
    /// so the notes are written from the Spanish listening kept beside it,
    /// and the page says so; the times in the notes still open the
    /// transcript where each thing was said.
    private static var intoCatalan: CallNotesLibrary.Call {
        let started = now.addingTimeInterval(-3 * 3_600)
        var record = MeetingRecord(
            bundleID: "com.google.Chrome", appName: "Google Chrome", site: .googleMeet,
            startedAt: started, endedAt: started.addingTimeInterval(11 * 60), languages: ["es_ES"],
            event: MeetingEvent(title: "Venue budget", start: started, attendees: ["Jordi Puig"]))
        record.listen(.me, from: 0, in: "es_ES")
        record.listen(.them, from: 0, in: "es_ES")
        [
            MeetingSegment(speaker: .them, start: 5, end: 12,
                           text: "Hola, ¿me oyes bien? Tengo el presupuesto del local delante."),
            MeetingSegment(speaker: .me, start: 13, end: 18, text: "Sí, perfecto. ¿Cuánto piden al final?"),
            MeetingSegment(speaker: .them, start: 20, end: 31,
                           text: "Tres mil doscientos por los dos días, con el montaje incluido. Es más de lo que pensábamos."),
            MeetingSegment(speaker: .me, start: 590, end: 598,
                           text: "Si lo bajan a tres mil, lo cerramos esta semana."),
            MeetingSegment(speaker: .them, start: 599, end: 607,
                           text: "Lo intento. Les llamo mañana por la mañana y te digo algo."),
        ].forEach { record.add($0) }
        // What each side said once it moved, as the Spanish listening heard it.
        let spanish = [
            MeetingSegment(speaker: .them, start: 612, end: 622,
                           text: "Por cierto, la Marta me ha dicho que el jueves no puede. ¿Lo movemos al viernes?"),
            MeetingSegment(speaker: .them, start: 624, end: 631,
                           text: "Yo le envío la invitación hoy mismo si te va bien."),
            MeetingSegment(speaker: .me, start: 640, end: 648,
                           text: "Sí, el viernes me va bien. Envíale la invitación y yo aviso al catering."),
            MeetingSegment(speaker: .them, start: 650, end: 655, text: "Perfecto. Pues hablamos el viernes."),
        ]
        spanish.forEach { record.add($0) }
        record.switchLanguage(of: .them, at: 612, to: "ca_ES", lines: [
            MeetingSegment(speaker: .them, start: 612, end: 622,
                           text: "Per cert, la Marta m'ha dit que el dijous no hi pot ser. Ho movem al divendres?"),
            MeetingSegment(speaker: .them, start: 624, end: 631,
                           text: "Jo li envio la invitació avui mateix, si et va bé."),
            MeetingSegment(speaker: .them, start: 650, end: 655, text: "Perfecte. Doncs parlem divendres."),
        ], keptAs: "es_ES")
        record.switchLanguage(of: .me, at: 640, to: "ca_ES", lines: [
            MeetingSegment(speaker: .me, start: 640, end: 648,
                           text: "Sí, divendres em va bé. Envia-li la invitació i jo aviso el càtering."),
        ], keptAs: "es_ES")

        let source = MeetingNotesSource(record) { !$0.hasPrefix("ca") }
        let page = MeetingFiles.notesPage(for: record, notes: MeetingNotes(
            summary: "Jordi tiene el presupuesto del local: tres mil doscientos euros por los dos días, con el montaje. Si lo bajan a tres mil, se cierra esta semana. Marta no puede el jueves, así que la reunión pasa al viernes.",
            todos: [.init(text: "Llamar al local para bajar a tres mil", owner: "Jordi Puig", sources: [5], at: 599),
                    .init(text: "Enviar a Marta la invitación del viernes", owner: "Jordi Puig", sources: [7], at: 624),
                    .init(text: "Avisar al catering del cambio", owner: "You", sources: [8], at: 640)],
            decisions: [.init(text: "La reunión pasa del jueves al viernes.", sources: [6], at: 612)]),
            writtenFrom: source.line)
        return CallNotesLibrary.Call(folder: URL(fileURLWithPath: "/var/empty/venue"), record: record, page: page)
    }

    /// You, Marc and Núria, as "Who's who" names them.
    private static let everyone = [MeetingVoiceName(voice: 1, name: "", isYou: true),
                                   MeetingVoiceName(voice: 2, name: "Marc"),
                                   MeetingVoiceName(voice: 3, name: "Núria")]

    /// A shop meeting in the room with three voices. Marc says who he is;
    /// the notes were written with numbers, as they always are, and named
    /// afterwards (`MeetingNaming`).
    private static func room(named names: [MeetingVoiceName] = []) -> CallNotesLibrary.Call {
        let started = Calendar.current.date(bySettingHour: 9, minute: 30, second: 0, of: now) ?? now
        var record = MeetingRecord(bundleID: OngoingCall.inPersonBundleID, appName: "In person",
                                   startedAt: started, endedAt: started.addingTimeInterval(35 * 60),
                                   languages: ["en-GB"])
        [
            (1, 9.0, 15.0, "Right, shall we start? There's a lot on the list today."),
            (2, 41, 48, "For those who don't know me, I'm Marc. I do the weekend shifts."),
            (1, 1_150, 1_156, "So we open on Sundays from the first of December."),
            (2, 1_160, 1_166, "Then we need one more person on the weekend rota."),
            (3, 1_169, 1_173, "I can ask Laura. She wants more hours."),
            (1, 1_178, 1_183, "Good. Let's have the rota done by Friday."),
            (3, 1_184, 1_187, "I'll message her tonight."),
        ].forEach { person, start, end, text in
            record.add(MeetingSegment(speaker: .them, start: start, end: end, text: text, person: person))
        }
        let written = MeetingFiles.notesPage(for: record, notes: MeetingNotes(
            summary: "The shop opens on Sundays from the first of December. The weekend rota is one person short; Person 3 will ask Laura, who wanted more hours.",
            todos: [.init(text: "Ask Laura about the weekend hours", owner: "Person 3", sources: [5], at: 1_169),
                    .init(text: "Finish the December rota by Friday", owner: "Person 1", sources: [6], at: 1_178)],
            decisions: [.init(text: "Open on Sundays from the first of December.", sources: [3], at: 1_150)],
            keyPoints: [.init(text: "The weekend rota needs one more person from December.", sources: [4], at: 1_160)]))
        record.replaceNames(with: names)
        return CallNotesLibrary.Call(folder: URL(fileURLWithPath: "/var/empty/room"), record: record,
                                     page: MeetingNaming.apply(record, to: written))
    }

    /// A note somebody took alone: every line "Someone", nobody numbered.
    private static func alone(named names: [MeetingVoiceName] = []) -> CallNotesLibrary.Call {
        let started = Calendar.current.date(bySettingHour: 12, minute: 38, second: 0, of: now) ?? now
        var record = MeetingRecord(bundleID: OngoingCall.inPersonBundleID, appName: "In person",
                                   startedAt: started, endedAt: started.addingTimeInterval(4 * 60),
                                   languages: ["en-GB"])
        [
            (1.0, 9.0, "Right, notes for the shop before I forget."),
            (12, 19, "The Sunday rota still needs one more person from December."),
            (24, 31, "I'll ask Laura tonight if she wants the extra hours."),
            (95, 101, "And the fridge in the back is making that noise again, so call the repair people."),
        ].forEach { start, end, text in
            record.add(MeetingSegment(speaker: .them, start: start, end: end, text: text))
        }
        let written = MeetingFiles.notesPage(for: record, notes: MeetingNotes(
            summary: "Notes for the shop: the Sunday rota is one person short from December, and the fridge needs a repair.",
            todos: [.init(text: "Ask Laura about the extra Sunday hours", owner: MeetingRecord.someone,
                          sources: [3], at: 24),
                    .init(text: "Call the repair people about the fridge", sources: [4], at: 95)],
            decisions: [],
            keyPoints: [.init(text: "The Sunday rota needs one more person from December.", sources: [2], at: 12)]))
        record.replaceNames(with: names)
        return CallNotesLibrary.Call(folder: URL(fileURLWithPath: "/var/empty/alone"), record: record,
                                     page: MeetingNaming.apply(record, to: written))
    }

    private static var calls: [CallNotesLibrary.Call] {
        let yesterday = now.addingTimeInterval(-86_400)
        let older = MeetingRecord(bundleID: "us.zoom.xos", appName: "Zoom", startedAt: yesterday,
                                  endedAt: yesterday.addingTimeInterval(38 * 60))
        let facetime = MeetingRecord(bundleID: "com.apple.FaceTime", appName: "FaceTime",
                                     startedAt: now.addingTimeInterval(-4 * 86_400),
                                     endedAt: now.addingTimeInterval(-4 * 86_400 + 9 * 60))
        return [
            CallNotesLibrary.Call(folder: URL(fileURLWithPath: "/var/empty/standup"), record: standUp, page: standUpPage),
            CallNotesLibrary.Call(folder: URL(fileURLWithPath: "/var/empty/zoom"), record: older, page: nil),
            CallNotesLibrary.Call(folder: URL(fileURLWithPath: "/var/empty/facetime"), record: facetime, page: nil),
        ]
    }

    /// A long planning call whose last twelve minutes the model wrote
    /// nothing for: the notes stop there and say so under the summary.
    private static var overrun: CallNotesLibrary.Call {
        var record = standUp
        record.startedAt = now.addingTimeInterval(-3 * 3_600)
        record.endedAt = record.startedAt.addingTimeInterval(45 * 60)
        record.event = MeetingEvent(title: "Quarterly planning", start: record.startedAt,
                                    attendees: ["Ana García", "Tom Reed"])
        record.add(MeetingSegment(speaker: .them, start: 1_930, end: 1_941,
                                  text: "Last thing on the list is hiring for next quarter."))
        record.add(MeetingSegment(speaker: .me, start: 2_630, end: 2_645,
                                  text: "Good, let's stop there. Thanks, everyone."))
        let page = MeetingFiles.notesPage(for: record, notes: MeetingNotes(
            summary: "The launch stays on the twentieth if the pricing page is finished by Friday. The new pictures wait until after launch, and the analytics get a look first.",
            todos: [.init(text: "Pricing page copy by Thursday", owner: "Ana García", sources: [3], at: 23),
                    .init(text: "Check the analytics before the twentieth", owner: "You", sources: [6], at: 196)],
            decisions: [.init(text: "Launch stays on the twentieth.", sources: [2], at: 12),
                        .init(text: "Keep the old pictures until after launch.", sources: [4], at: 95)],
            unwritten: [.init(start: 1_930, end: 2_645)]))
        return CallNotesLibrary.Call(folder: URL(fileURLWithPath: "/var/empty/planning"), record: record, page: page)
    }

    private static var unsummarised: CallNotesLibrary.Call {
        var record = standUp
        record.startedAt = now.addingTimeInterval(-60)
        record.endedAt = now
        // Its own name, so the list does not read the same meeting twice.
        record.event = MeetingEvent(title: "Design review", start: record.startedAt)
        return CallNotesLibrary.Call(folder: URL(fileURLWithPath: "/var/empty/just-now"), record: record, page: nil)
    }

    // MARK: - Plans

    /// When the budget review below ended.
    private static var budgetEnd: Date { budgetStart.addingTimeInterval(42 * 60) }
    private static var budgetStart: Date {
        Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: now.addingTimeInterval(-86_400)) ?? now
    }
    private static var monthAhead: Date {
        Calendar.current.date(byAdding: .day, value: 12, to: now) ?? now
    }

    /// "What each plan writes" as a Mac on `plan` opens it, or with `picked`.
    private static func comparison(on plan: AirlockPlan, picked: AirlockPlan? = nil) -> some View {
        NotesComparisonView(plan: plan, picked: picked, close: {}, showPlans: {})
            .frame(width: NotesComparisonView.size.width, height: NotesComparisonView.size.height)
    }

    /// Yesterday's 42-minute budget review, the example call, with notes
    /// `writer` wrote on `plan`; when `stopped`, as a Free call that ran 12
    /// minutes past Free's limit (`NotesComparisonSample.stoppedFreeRecord`);
    /// none when not `written`, and the offers the window would make.
    /// `titleOnly`, as a call no calendar names, given a title alone: this
    /// one, or the day's when it is empty (`MeetingFiles.whenTitle`).
    private static func budget(on plan: AirlockPlan, _ writer: MeetingNotesWriter, stopped: Bool = false,
                               written: Bool = true, noModel: ModelAvailability? = nil, redone: String? = nil,
                               titleOnly: String? = nil,
                               online: CallNotesOffers.Online = .init(exists: true, settingOn: true, blocked: false),
                               locked: Locked? = nil, tab: CallNotesLibrary.Tab = .notes,
                               onlyFrom: TimeInterval? = nil, problem: CallUnlock.Problem? = nil,
                               paymentLate: Bool = false, freeTryUsed: Bool = true)
        -> CallNotesLibrary {
        let now = PlanSnapshot(plan: plan, isPaid: plan != .free && !paymentLate, paymentLate: paymentLate)
        var record = stopped ? NotesComparisonSample.stoppedFreeRecord : NotesComparisonSample.record
        // A picture of the transcript's end: the lines before are left out.
        if let onlyFrom {
            var end = MeetingRecord(bundleID: record.bundleID, appName: record.appName, site: record.site,
                                    startedAt: record.startedAt, endedAt: record.endedAt, languages: record.languages,
                                    segments: record.segments.filter { $0.start >= onlyFrom })
            end.event = record.event
            end.stoppedAtLimit = record.stoppedAtLimit
            record = end
        }
        record.endedAt = record.endedAt.map { budgetStart + $0.timeIntervalSince(record.startedAt) }
        record.startedAt = budgetStart
        record.event?.start = budgetStart
        if let titleOnly {
            record.event = nil
            record.topic = titleOnly.isEmpty ? MeetingFiles.whenTitle(of: record) : titleOnly
        }
        if let locked {
            // Sealed to a throwaway key: drawn, never opened.
            let until = CallLock.keptUntil(startedAt: budgetStart)
            var part = LockedPart(from: PlanLimits.freeNotesListen, keptUntil: until, machine: nil,
                                  key: try? CallLock.Sealer(publicKey: Curve25519.KeyAgreement.PrivateKey().publicKey,
                                                            machine: nil, keptUntil: until,
                                                            from: PlanLimits.freeNotesListen).part.key)
            if locked == .removed { part.removeIfDue(at: until) }
            part.problem = problem
            record.locked = part
        }
        record.notesWriter = writer
        let page = MeetingFiles.notesPage(for: record, notes: written ? budgetNotes : nil,
                                          writer: writer, noModel: noModel)
        let call = CallNotesLibrary.Call(folder: URL(fileURLWithPath: "/var/empty/budget"), record: record, page: page)
        let offers = CallNotesOffers.of(record, page: page, plan: now, online: online, freeTryUsed: freeTryUsed)
        return CallNotesLibrary(previewing: [call] + calls, tab: tab, offers: offers, redone: redone,
                                plan: now)
    }

    /// A Free call's part past its limit, still kept or a week on.
    private enum Locked { case kept, removed }

    // MARK: - Shared notes

    /// What Share sends of `library`'s first call, on the plan it previews.
    private static func shared(_ library: CallNotesLibrary, transcript: Bool) -> CallNotesExport.Content? {
        guard let call = library.selected else { return nil }
        return CallNotesExport.content(of: call.record, page: call.page, includeTranscript: transcript,
                                       onPro: library.offering?.plan().limits.writesNotesOnline == true)
    }

    /// The first page of the PDF Share saves, on white, with how many pages
    /// it has.
    private static func sharedPDF(_ library: CallNotesLibrary, transcript: Bool) -> some View {
        let data = shared(library, transcript: transcript).map(CallNotesSharing.pdf) ?? Data()
        let rep = NSPDFImageRep(data: data)
        rep?.currentPage = 0
        let image = NSImage(size: rep?.bounds.size ?? NSSize(width: 595, height: 842))
        if let rep { image.addRepresentation(rep) }
        return VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: "Page 1 of \(rep?.pageCount ?? 0)")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 600)
                .background(Color.white)
        }
        .padding(20)
    }

    /// The text Share puts on the clipboard, in a file or in an email, as
    /// it is: the start of it, when it is long.
    private static func sharedText(_ library: CallNotesLibrary, transcript: Bool, as way: CallNotesShare)
        -> some View {
        let content = shared(library, transcript: transcript)
        let text: String = switch way {
        case .slack: content.map(CallNotesExport.slack) ?? ""
        case .markdown, .pdf: content.map(CallNotesExport.markdown) ?? ""
        case .email: content.map(CallNotesExport.plainText) ?? ""
        }
        let lines = text.components(separatedBy: "\n")
        let shown = lines.prefix(70).joined(separator: "\n") + (lines.count > 70 ? "\n…" : "")
        return Text(verbatim: shown)
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundStyle(Theme.textPrimary)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 600, alignment: .leading)
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.wash(0.06, high: 0.18)))
            .padding(20)
    }

    /// Notes of the budget review.
    private static var budgetNotes: MeetingNotes {
        MeetingNotes(
            summary: "Marketing is €18k over, mostly from the autumn campaign; halving travel covers it. Joan checks a possibly double-billed agency invoice and Marta sends revised numbers by Friday. The offsite moves from December to January, and the agency's new terms need legal before 1 November.",
            todos: [
                .init(text: "Ask the agency about the September invoice", owner: "Joan", at: 145),
                .init(text: "Send the revised numbers", owner: "Marta", at: 383),
                .init(text: "Move the offsite to January and call the hotel", owner: "You", at: 1_891),
                .init(text: "Get legal to approve the agency terms before 1 November", owner: "Joan", at: 2_112),
            ],
            decisions: [
                .init(text: "Travel is halved for the quarter to cover marketing.", at: 276),
                .init(text: "The December offsite moves to January.", at: 1_891),
            ],
            questions: [.init(text: "Does the travel cut include the client visit in Lisbon?", at: 2_280)])
    }

    // MARK: - A recording added afterwards

    static let recordingFile = "Shop handover.m4a"

    /// A 40-minute recording made at 12:25 today, being read: saved with no
    /// end and no notes, as `RecordingReader` saves it before listening.
    private static var recording: CallNotesLibrary.Call {
        let started = Calendar.current.date(bySettingHour: 12, minute: 25, second: 0, of: now) ?? now
        let record = MeetingRecord(bundleID: OngoingCall.inPersonBundleID, appName: "In person",
                                   startedAt: started, languages: ["en-GB"],
                                   recording: MeetingRecording(fileName: recordingFile, seconds: 40 * 60))
        return CallNotesLibrary.Call(folder: URL(fileURLWithPath: "/var/empty/recording"), record: record, page: nil)
    }

    /// How far along `recording` is: at `stage`, `heard` seconds in, with
    /// the first lines written down.
    static func reading(_ stage: RecordingImport.Stage, heard: TimeInterval,
                        folder: URL? = URL(fileURLWithPath: "/var/empty/recording")) -> RecordingImporter.Reading {
        RecordingImporter.Reading(
            progress: RecordingImport.Progress(stage: stage, fileName: recordingFile, seconds: 40 * 60, heard: heard),
            folder: folder, startedAt: now,
            lines: [
                MeetingSegment(speaker: .them, start: 6, end: 11,
                               text: "Right, let's start with the till, that's the most urgent."),
                MeetingSegment(speaker: .them, start: 14, end: 19,
                               text: "Fine. And the stock we look at after, that'll take a while."),
            ])
    }
}
