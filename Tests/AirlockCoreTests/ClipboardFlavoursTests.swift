import AirlockTestSupport
import XCTest
@testable import AirlockCore

/// Release E, row E2 of the 2026-12-20 review: formatting kept, the cap
/// shown, pictures judged before they are decoded, the keys in one list,
/// and late words that don't replace the clipboard.
final class ClipboardFlavoursTests: XCTestCase {

    // MARK: - Formatting (WID-11)

    private func reader(_ forms: [String: Data]) -> (String) -> Data? { { forms[$0] } }

    func testRichFormsAreKeptBesideTheWords() {
        let forms = ["public.rtf": Data("{\\rtf1 bold}".utf8), "public.html": Data("<b>bold</b>".utf8)]
        let kept = ClipboardFlavours.formatting(among: ["public.utf8-plain-text", "public.rtf", "public.html"],
                                                read: reader(forms))
        XCTAssertEqual(kept, forms)
    }

    func testPlainWordsKeepNothingElse() {
        XCTAssertTrue(ClipboardFlavours.formatting(among: ["public.utf8-plain-text"], read: { _ in Data("x".utf8) })
            .isEmpty)
    }

    /// A page whose HTML is too big still keeps its RTF, and nothing is cut.
    func testWhatDoesNotFitIsLeftOutWholeAndTheRestKept() {
        let rtf = Data(repeating: 1, count: 100)
        let html = Data(repeating: 2, count: 1_000)
        let kept = ClipboardFlavours.formatting(among: ["public.html", "public.rtf"], cap: 500,
                                                read: reader(["public.rtf": rtf, "public.html": html]))
        XCTAssertEqual(kept, ["public.rtf": rtf])
    }

    // MARK: - Pictures (WID-11, WID-13)

    func testAGIFIsKeptAsItCameSoItStillMoves() {
        let picked = ClipboardFlavours.picture(among: ["public.tiff", "public.png", "com.compuserve.gif"])
        XCTAssertEqual(picked?.fileExtension, "gif")
        XCTAssertEqual(picked?.keepsBytes, true)
        XCTAssertEqual(ClipboardFlavours.pasteboardType(forFile: "a.gif"), "com.compuserve.gif")
    }

    func testAPNGIsKeptWithoutDecodingAndATIFFBecomesOne() {
        XCTAssertEqual(ClipboardFlavours.picture(among: ["public.tiff", "public.png"]),
                       .init(type: "public.png", fileExtension: "png", keepsBytes: true))
        XCTAssertEqual(ClipboardFlavours.picture(among: ["public.tiff"]),
                       .init(type: "public.tiff", fileExtension: "png", keepsBytes: false))
        XCTAssertEqual(ClipboardFlavours.picture(among: ["public.jpeg"])?.keepsBytes, false)
        XCTAssertNil(ClipboardFlavours.picture(among: ["public.utf8-plain-text"]))
        XCTAssertEqual(ClipboardFlavours.pasteboardType(forFile: "a.png"), "public.png")
    }

    /// Judged by its size before anything is decoded: a 50 MB PNG used to be
    /// decoded and re-encoded on the main thread, then refused.
    func testABigPictureIsRefusedBeforeItIsRead() {
        let over = ClipboardLimits.maximumImageBytes + 1
        XCTAssertFalse(ClipboardLimits.acceptsPictureSource(byteCount: over, keepsBytes: true, isTIFF: false))
        XCTAssertFalse(ClipboardLimits.acceptsPictureSource(byteCount: over, keepsBytes: false, isTIFF: false),
                       "a JPEG only grows as a PNG")
        // A 6K screenshot is an 80 MB TIFF and a small PNG: worth converting.
        XCTAssertTrue(ClipboardLimits.acceptsPictureSource(byteCount: 80 * 1024 * 1024, keepsBytes: false, isTIFF: true))
        XCTAssertFalse(ClipboardLimits.acceptsPictureSource(byteCount: ClipboardLimits.maximumUnpackedPictureBytes + 1,
                                                            keepsBytes: false, isTIFF: true))
    }

    // MARK: - History

    private func text(_ value: String, formats: String? = nil, pinned: Bool = false,
                      at seconds: TimeInterval = 0) -> ClipboardItem {
        ClipboardItem(payload: .text(value), fingerprint: ClipboardItem.fingerprint(forText: value),
                      copiedAt: Date(timeIntervalSince1970: seconds), pinned: pinned, formatsFile: formats)
    }

    func testCopyingTheSameWordsAgainTakesTheNewestFormatting() {
        var history = ClipboardHistory(items: [text("Heading", formats: "old.formats")])
        history.insert(text("Heading", formats: "new.formats", at: 10))
        XCTAssertEqual(history.items.map(\.formatsFile), ["new.formats"])
    }

    func testFormattingFilesAreNotSweptAway() {
        let history = ClipboardHistory(items: [text("Heading", formats: "a.formats")])
        XCTAssertEqual(history.referencedImageFiles, ["a.formats"])
    }

    func testMergingOldRowsKeepsTheirFormatting() {
        var history = ClipboardHistory(items: [text("Heading", formats: "a.formats")])
        history.mergeRepeatedText()
        XCTAssertEqual(history.items.first?.formatsFile, "a.formats")
    }

    func testAHistorySavedBeforeFormattingStillLoads() throws {
        let saved = Data("""
        {"items":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","payload":{"text":{"_0":"hello"}},
        "fingerprint":"t:x","copiedAt":0,"pinned":false,"copyCount":1}]}
        """.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let history = try decoder.decode(ClipboardHistory.self, from: saved)
        XCTAssertEqual(history.items.first?.text, "hello")
        XCTAssertNil(history.items.first?.formatsFile)
    }

    /// Pins never count against the cap, so a full list is full of unpinned rows.
    func testFullMeansTheUnpinnedRowsHaveReachedTheCap() {
        let unpinned = (0..<20).map { text("copy \($0)", at: TimeInterval($0)) }
        XCTAssertTrue(ClipboardHistory(items: unpinned).isFull(capacity: 20))
        XCTAssertFalse(ClipboardHistory(items: Array(unpinned.dropFirst())
                                        + [text("pinned", pinned: true)]).isFull(capacity: 20))
    }

    // MARK: - Store

    func testFormattingIsSavedPrivateAndReadBack() throws {
        let scratch = TestScratch("airlock-formats")
        defer { scratch.remove() }
        let store = ClipboardStore(fileURL: scratch.root.appendingPathComponent("clipboard.json"))
        let forms = ["public.rtf": Data("{\\rtf1 hi}".utf8), "public.html": Data("<i>hi</i>".utf8)]

        let file = try store.writeFormats(forms)

        XCTAssertEqual(store.readFormats(file), forms)
        let mode = try FileManager.default
            .attributesOfItem(atPath: store.imageURL(for: file).path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.int16Value, 0o600)
        XCTAssertEqual(store.readFormats("gone.formats"), [:], "a missing file means the words alone")
    }

    // MARK: - Keys (WID-19)

    func testEveryKeyTheTabAnswersToIsListed() {
        let keys = ClipboardKeys.all(pastes: false, opener: "⇧⌘C").map(\.keys)
        for key in ["↑ ↓", "↩", "⇧↩", "⌘1 – ⌘9", "⌥1 – ⌥9", "⌥P", "⌥⌫", "esc", "⇧⌘C"] {
            XCTAssertTrue(keys.contains(key), key)
        }
        XCTAssertFalse(ClipboardKeys.all(pastes: false, opener: nil).map(\.keys).contains("⇧⌘C"),
                       "no opener line while the key isn't registered")
    }

    func testReturnSaysWhatItDoes() {
        XCTAssertEqual(ClipboardKeys.all(pastes: true, opener: nil)[1].does, "Paste it")
        XCTAssertEqual(ClipboardKeys.all(pastes: false, opener: nil)[1].does, "Copy it")
    }

    // MARK: - Late words (WID-16)

    func testWordsKeptInTheHistoryOnlySaySo() {
        var result = DropWorkResult(choice: .writeItOut, made: 1, failures: [], text: "the transcript")
        result.keptInHistoryOnly = true
        XCTAssertEqual(DropWorkGlance(ending: result), .inHistory)
        XCTAssertEqual(DropPocketNote.finished(result).line, "Done, it's in your clipboard history and on the shelf")

        var copied = DropWorkResult(choice: .copyText, made: 0, failures: [], text: "words")
        XCTAssertEqual(DropWorkGlance(ending: copied), .copied)
        copied.keptInHistoryOnly = true
        XCTAssertEqual(DropPocketNote.finished(copied).line, "Done, it's in your clipboard history")
    }
}
