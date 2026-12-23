import XCTest
@testable import AirlockCore

final class NotesPlaceTests: XCTestCase {
    private let on = CallNotesOffers.Online(exists: true, settingOn: true, blocked: false)
    private let free = PlanSnapshot.free.limits
    private let pro = PlanSnapshot(plan: .pro, isPaid: true).limits
    private let lifetime = PlanSnapshot(plan: .lifetime, isPaid: true).limits

    func testAPlanThatWritesOnlineSaysOnlineOnAnyMac() {
        for availability: ModelAvailability in [.ready, .deviceNotEligible, .needsAppleIntelligence] {
            XCTAssertEqual(NotesPlace.of(online: on, plan: pro, availability: availability), .online)
        }
        // This month's used up: they are still written online, once they're back.
        let usedUp = CallNotesOffers.Online(exists: true, settingOn: true, blocked: true)
        XCTAssertEqual(NotesPlace.of(online: usedUp, plan: pro, availability: .ready), .online)
        XCTAssertFalse(NotesPlace.online.offerLine.contains("on this Mac"))
        XCTAssertEqual(NotesPlace.online.settingsLine, "Written online, or once you're back online")
    }

    func testFreeKeepsTheTranscriptOnEveryMac() {
        // Apple's model writes notes too poor to give: Free gets a title alone.
        for availability: ModelAvailability in [.ready, .needsAppleIntelligence, .deviceNotEligible, .modelNotReady] {
            let place = NotesPlace.of(online: on, plan: free, availability: availability)
            XCTAssertEqual(place, .transcriptOnly(.upgrade), "\(availability)")
            XCTAssertTrue(place.offerLine.contains("Pro also writes notes"))
        }
    }

    /// A Claude key saved is asked first on every plan: the words go to
    /// Anthropic, and notes come back, Free included.
    func testAnOwnKeySaysClaudeWritesThem() {
        for plan in [free, pro, lifetime] {
            XCTAssertEqual(NotesPlace.of(online: on, plan: plan, availability: .ready, ownKey: true), .ownKey)
        }
        XCTAssertEqual(NotesPlace.ownKey.offerLine,
                       "Words only, no audio kept. Notes are written by Claude with your own key.")
        XCTAssertEqual(NotesPlace.ownKey.settingsLine, "Written by Claude with your own key")
        XCTAssertFalse(NotesPlace.ownKey.offerLine.contains("Pro"))
    }

    /// Only a place that writes notes says "Writing your notes…".
    func testWhichPlacesWriteNotes() {
        XCTAssertTrue(NotesPlace.online.writesNotes)
        XCTAssertTrue(NotesPlace.mac.writesNotes)
        XCTAssertTrue(NotesPlace.ownKey.writesNotes)
        XCTAssertFalse(NotesPlace.transcriptOnly(.upgrade).writesNotes)
        XCTAssertFalse(NotesPlace.transcriptOnly(.switchOn).writesNotes)
        XCTAssertFalse(NotesPlace.needsAppleIntelligence.writesNotes)
    }

    func testSwitchedOffSaysToSwitchItOn() {
        let off = CallNotesOffers.Online(exists: true, settingOn: false, blocked: false)
        XCTAssertEqual(NotesPlace.of(online: off, plan: pro, availability: .ready), .transcriptOnly(.switchOn))
    }

    func testLifetimeWritesOnTheMac() {
        XCTAssertEqual(NotesPlace.of(online: on, plan: lifetime, availability: .ready), .mac)
        XCTAssertEqual(NotesPlace.mac.offerLine, "Words only, written on this Mac. No audio is kept.")
        XCTAssertEqual(NotesPlace.mac.settingsLine, "Written on your Mac")
        XCTAssertEqual(NotesPlace.of(online: on, plan: lifetime, availability: .needsAppleIntelligence),
                       .needsAppleIntelligence)
        // Lifetime is never sold Pro: nothing to offer on a Mac that can't.
        XCTAssertEqual(NotesPlace.of(online: on, plan: lifetime, availability: .deviceNotEligible),
                       .transcriptOnly(.none))
        XCTAssertEqual(NotesPlace.of(online: on, plan: lifetime, availability: .unknown("new")), .mac)
    }

    func testACopyWithoutOnlineNotesWritesOnTheMacAsBefore() {
        XCTAssertEqual(NotesPlace.of(online: .none, plan: free, availability: .ready), .mac)
        XCTAssertEqual(NotesPlace.of(online: .none, plan: free, availability: .modelNotReady), .mac)
        let place = NotesPlace.of(online: .none, plan: free, availability: .needsAppleIntelligence)
        XCTAssertEqual(place, .needsAppleIntelligence)
        XCTAssertTrue(place.offerLine.contains("Turn on Apple Intelligence"))
        XCTAssertTrue(place.settingsLine.contains("Apple Intelligence"))
        XCTAssertEqual(NotesPlace.of(online: .none, plan: free, availability: .deviceNotEligible), .transcriptOnly(.none))
    }

    func testAPlaceWithoutNotesNeverPromisesThem() {
        for place: NotesPlace in [.transcriptOnly(.none), .transcriptOnly(.upgrade), .transcriptOnly(.switchOn),
                                  .needsAppleIntelligence] {
            XCTAssertFalse(place.offerLine.contains("written on this Mac"), "\(place)")
            XCTAssertFalse(place.settingsLine.contains("Written on your Mac"), "\(place)")
        }
    }

    func testEveryStopSaysWhatToDoNext() {
        for reason in [CallLive.Stopped.noFolder, CallLive.Stopped.noSpeechModel] {
            XCTAssertTrue(reason.hasSuffix("then take notes again."), reason)
        }
        XCTAssertTrue(CallLive.Stopped.notSaved.contains("kept in Calls"))
    }
}
