import Foundation
import Testing
@testable import AirlockCore

/// What an arriving tile says, and the room check before a copy (review
/// WID-04).
@Suite struct ShelfArrivalTests {
    @Test func eachKindOfWorkHasItsOwnVerb() {
        let percent = ShelfArrival.percent(0.42)
        #expect(ShelfArrival(verb: .moving, fraction: 0.42).words == "Moving · \(percent)")
        #expect(ShelfArrival(verb: .copying, fraction: 0.42).words == "Copying · \(percent)")
        #expect(ShelfArrival(verb: .making, fraction: 0.42).words == "Making · \(percent)")
    }

    @Test func aMoveOrACopyAlwaysHasANumberAndOtherWorkMayNot() {
        #expect(ShelfArrival(verb: .copying).words == "Copying · \(ShelfArrival.percent(0))")
        #expect(ShelfArrival(verb: .making).words == "Making…", "not \"Adding…\": it is a new file")
    }

    @Test func percentIsWholeAndHeldBetweenNoughtAndAll() {
        #expect(ShelfArrival.percent(1.7) == ShelfArrival.percent(1))
        #expect(ShelfArrival.percent(-1) == ShelfArrival.percent(0))
        #expect(ShelfArrival.percent(0.426).contains("43"))
    }

    @Test func aCopyThatFitsIsNotRefused() {
        #expect(ShelfRoom.refusal(needed: 100, free: 1_000) == nil)
        #expect(ShelfRoom.refusal(needed: 100, free: nil) == nil, "a disk that won't say is not refused")
    }

    @Test func aCopyThatDoesNotFitSaysBothSizes() throws {
        let sentence = try #require(ShelfRoom.refusal(needed: 4_200_000_000, free: 1_100_000_000))
        #expect(sentence.contains(ByteCountFormatter.string(fromByteCount: 4_200_000_000, countStyle: .file)))
        #expect(sentence.contains(ByteCountFormatter.string(fromByteCount: 1_100_000_000, countStyle: .file)))
    }

    @Test func aStoppedResultIsNeitherAFailureNorADone() {
        let result = TrayIngestResult(added: 0, failures: [], stopped: 2)
        #expect(result.message == nil)
        #expect(DropPocketNote.shelfEnded(result) == .stopped)
        #expect(DropWorkResult(choice: .mp4, made: 0, failures: [], stopped: true).message == nil)
    }
}
