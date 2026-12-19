import XCTest
@testable import AirlockCore

/// What the clipboard tab says when a copy was not kept whole, or something
/// already kept had to go. Each of these used to happen with nothing said.
final class ClipboardNoticeTests: XCTestCase {

    // MARK: - More files than one copy keeps

    func testACopyOfMoreFilesThanAreKeptSaysHowMany() {
        XCTAssertNil(ClipboardNotice.files(copied: 3, limit: 10))
        XCTAssertNil(ClipboardNotice.files(copied: 10, limit: 10), "all of them were kept")
        XCTAssertEqual(ClipboardNotice.files(copied: 11, limit: 10), .filesCapped(kept: 10, of: 11))
        XCTAssertEqual(ClipboardNotice.filesCapped(kept: 10, of: 26).sentence,
                       "You copied 26 files, and the history keeps the first 10 of one copy. All 26 are still on the clipboard.")
    }

    // MARK: - Older pictures let go

    func testPicturesLetGoToMakeRoomAreCountedAndPinsAreSaidToBeSafe() {
        XCTAssertEqual(ClipboardNotice.olderPicturesLetGo(count: 1).sentence,
                       "Saved pictures passed 250 MB, so the oldest one was let go to make room. Pinned pictures are never removed.")
        XCTAssertEqual(ClipboardNotice.olderPicturesLetGo(count: 3).sentence,
                       "Saved pictures passed 250 MB, so the 3 oldest were let go to make room. Pinned pictures are never removed.")
    }

    func testSettingsStatesTheSameRule() {
        XCTAssertEqual(ClipboardNotice.picturesRule,
                       "Pictures are kept up to 250 MB in all. Past that, the oldest go first. Pinned ones are never removed.")
        XCTAssertEqual(ClipboardLimits.imageRoom, "250 MB")
        XCTAssertEqual(ClipboardLimits.imageDirectoryBudget, 250 * 1024 * 1024, "the figure the words are taken from")
    }

    // MARK: - A picture that couldn't be saved

    func testAPictureThatCouldNotBeSavedHasItsOwnReason() {
        let name: (String) -> String = { $0 }
        XCTAssertEqual(ClipboardSkipReason.pictureNotSaved.words(appName: name), "the picture couldn't be saved")
        XCTAssertNotEqual(ClipboardSkipReason.pictureNotSaved.words(appName: name),
                          ClipboardSkipReason.empty.words(appName: name), "not 'nothing in it to keep'")
        XCTAssertEqual(ClipboardNotice(.pictureNotSaved), .pictureNotSaved)
        XCTAssertEqual(ClipboardNotice.pictureNotSaved.sentence,
                       "The picture you copied couldn't be saved to the history. It's still on the clipboard.")
    }

    // MARK: - Which skips earn a card

    func testOnlyWhatThePersonWouldHaveToGuessAtIsSaidInTheTab() {
        XCTAssertEqual(ClipboardNotice(.tooLarge(bytes: 61_400_000)), .tooLarge(bytes: 61_400_000))
        XCTAssertEqual(ClipboardNotice.tooLarge(bytes: 61_400_000).sentence,
                       ClipboardSkipReason.tooLargeNotice(bytes: 61_400_000))
        // A password manager's copy is supposed to vanish, quietly.
        XCTAssertNil(ClipboardNotice(.markedPrivate("org.nspasteboard.ConcealedType")))
        XCTAssertNil(ClipboardNotice(.ignoredType("x")))
        XCTAssertNil(ClipboardNotice(.ignoredApp("com.bitwarden.desktop")))
        XCTAssertNil(ClipboardNotice(.empty))
        XCTAssertNil(ClipboardNotice(.unsupported))
        XCTAssertNil(ClipboardNotice(nil))
    }
}
