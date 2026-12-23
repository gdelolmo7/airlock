import AirlockCore
import AirlockTestSupport
import AppKit
import ImageIO
import XCTest
@testable import AirlockApp

/// Release E, row E2 of the 2026-12-20 review, against the real model.
///
/// Formatting comes back when a row is picked (WID-11), a too-large notice
/// waits until it has been seen (WID-14), pictures are judged before they
/// are decoded and saved off the main thread (WID-13), a copied file that is
/// gone leaves the clipboard alone (WID-20), and words finished late don't
/// replace something copied since (WID-16).
///
/// Every test writes to a pasteboard of its own, never the one the person
/// is using, and keeps the history in a scratch folder.
@MainActor
final class ClipboardKeepsWhatWasCopiedTests: XCTestCase {
    private var sandbox: TestScratch!
    private var pasteboard: NSPasteboard!
    private var savedSwitch: Any?

    override func setUp() {
        super.setUp()
        sandbox = TestScratch("airlock-e2")
        setenv("AIRLOCK_STATE_HOME", sandbox.root.path, 1)
        pasteboard = NSPasteboard.withUniqueName()
        savedSwitch = UserDefaults.standard.object(forKey: ClipboardWidgetModel.enabledKey)
    }

    override func tearDown() {
        // One test switches history off; the stored switch goes back as found.
        if let savedSwitch {
            UserDefaults.standard.set(savedSwitch, forKey: ClipboardWidgetModel.enabledKey)
        } else {
            UserDefaults.standard.removeObject(forKey: ClipboardWidgetModel.enabledKey)
        }
        AirlockCopy.history = nil
        pasteboard.releaseGlobally()
        unsetenv("AIRLOCK_STATE_HOME")
        sandbox.remove()
        super.tearDown()
    }

    private func model(_ items: [ClipboardItem] = []) -> ClipboardWidgetModel {
        ClipboardWidgetModel(history: ClipboardHistory(items: items), pasteboard: pasteboard,
                             frontmostApp: { nil })
    }

    private func copyText(_ value: String, rtf: String? = nil, html: String? = nil) {
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
        if let rtf { pasteboard.setData(Data(rtf.utf8), forType: .rtf) }
        if let html { pasteboard.setString(html, forType: .html) }
    }

    // MARK: - Formatting (WID-11)

    func testPickingAFormattedCopyPastesItsFormattingBack() throws {
        let clipboard = model()
        copyText("Quarterly plan", rtf: "{\\rtf1 {\\b Quarterly plan}}", html: "<b>Quarterly plan</b>")
        clipboard.poll()
        let row = try XCTUnwrap(clipboard.history.items.first)
        XCTAssertTrue(row.hasFormatting)

        pasteboard.clearContents()
        pasteboard.setString("something else", forType: .string)
        XCTAssertTrue(clipboard.copy(row))

        XCTAssertEqual(pasteboard.string(forType: .string), "Quarterly plan")
        XCTAssertEqual(pasteboard.string(forType: .html), "<b>Quarterly plan</b>")
        XCTAssertEqual(pasteboard.data(forType: .rtf), Data("{\\rtf1 {\\b Quarterly plan}}".utf8))
    }

    func testAsPlainTextLeavesTheFormattingBehind() throws {
        let clipboard = model()
        copyText("Quarterly plan", html: "<b>Quarterly plan</b>")
        clipboard.poll()
        let row = try XCTUnwrap(clipboard.history.items.first)

        XCTAssertTrue(clipboard.copy(row, plainText: true))

        XCTAssertEqual(pasteboard.string(forType: .string), "Quarterly plan")
        XCTAssertNil(pasteboard.data(forType: .html))
    }

    func testPlainWordsHaveNoFormattingToOffer() {
        let clipboard = model()
        copyText("just words")
        clipboard.poll()
        XCTAssertEqual(clipboard.history.items.first?.hasFormatting, false)
    }

    /// Copied call notes go out formatted; picked again from the history
    /// they now come back formatted too.
    func testAirlocksOwnFormattedCopyKeepsItsFormatting() throws {
        let clipboard = model()
        clipboard.keepOwnCopy("# Weekly sync", formatted: AirlockCopy.Formatted(markdown: "# Weekly sync"))
        let row = try XCTUnwrap(clipboard.history.items.first)
        XCTAssertTrue(row.hasFormatting)

        pasteboard.clearContents()
        XCTAssertTrue(clipboard.copy(row))
        XCTAssertNotNil(pasteboard.data(forType: .html))
    }

    // MARK: - The notice waits until seen (WID-14)

    /// Copy a long log, then one more word, then open the tab: the notice
    /// used to be gone, and with it any trace that the log wasn't kept.
    func testATooLargeNoticeOutlivesTheNextCopyUntilTheTabCloses() {
        let clipboard = model()
        let huge = String(repeating: "a", count: ClipboardLimits.maximumTextBytes + 1)
        copyText(huge)
        clipboard.poll()
        copyText("one more word")
        clipboard.poll()

        XCTAssertEqual(clipboard.history.items.compactMap(\.text), ["one more word"])
        XCTAssertNil(clipboard.lastSkip, "Settings still describes the last copy only")
        XCTAssertEqual(clipboard.skipNotice, ClipboardNotice.tooLarge(bytes: huge.utf8.count).sentence)

        clipboard.tabClosed()
        XCTAssertNil(clipboard.skipNotice)
    }

    // MARK: - Pictures (WID-13)

    private static func picture(_ type: String, width: Int = 4, height: Int = 3) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let out = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(out, type as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return out as Data
    }

    func testAPNGIsSavedAsItCameWithItsSizeInPixels() async throws {
        let clipboard = model()
        let png = try Self.picture("public.png", width: 8, height: 5)
        pasteboard.clearContents()
        pasteboard.setData(png, forType: .png)

        clipboard.poll()
        await clipboard.pictureWork?.value

        let row = try XCTUnwrap(clipboard.history.items.first)
        guard case .image(let file, let width, let height) = row.payload else { return XCTFail("not a picture") }
        XCTAssertEqual([width, height], [8, 5])
        XCTAssertEqual((file as NSString).pathExtension, "png")
        let saved = try Data(contentsOf: sandbox.root.appendingPathComponent("clipboard-images/\(file)"))
        XCTAssertEqual(saved, png, "kept byte for byte, not decoded and saved again")
    }

    func testAGIFComesBackAsAGIF() async throws {
        let clipboard = model()
        let gif = try Self.picture("com.compuserve.gif")
        pasteboard.clearContents()
        pasteboard.setData(gif, forType: .init("com.compuserve.gif"))

        clipboard.poll()
        await clipboard.pictureWork?.value
        let row = try XCTUnwrap(clipboard.history.items.first)
        pasteboard.clearContents()
        XCTAssertTrue(clipboard.copy(row))

        XCTAssertEqual(pasteboard.data(forType: .init("com.compuserve.gif")), gif)
        XCTAssertNotNil(pasteboard.data(forType: .tiff), "a still beside it, for apps that read no GIF")
    }

    func testATIFFBecomesAPNG() async throws {
        let clipboard = model()
        pasteboard.clearContents()
        pasteboard.setData(try Self.picture("public.tiff"), forType: .tiff)

        clipboard.poll()
        await clipboard.pictureWork?.value

        XCTAssertEqual(clipboard.history.items.first?.imageFile.map { ($0 as NSString).pathExtension }, "png")
    }

    /// Refused on its byte count, before any work starts.
    func testATooLargePictureIsRefusedWithoutBeingDecoded() {
        let clipboard = model()
        pasteboard.clearContents()
        pasteboard.setData(Data(count: ClipboardLimits.maximumImageBytes + 1), forType: .png)

        clipboard.poll()

        XCTAssertNil(clipboard.pictureWork, "nothing was handed off to decode")
        XCTAssertEqual(clipboard.lastSkip, .tooLarge(bytes: ClipboardLimits.maximumImageBytes + 1))
        XCTAssertNotNil(clipboard.skipNotice)
    }

    // MARK: - A file that is gone (WID-20)

    func testAFileThatIsGoneLeavesTheClipboardAloneAndSaysSo() async throws {
        let path = sandbox.root.appendingPathComponent("Q3 budget.numbers").path
        FileManager.default.createFile(atPath: path, contents: Data("x".utf8))
        let row = ClipboardItem(payload: .file(path: path), fingerprint: "f:budget",
                                copiedAt: Date(timeIntervalSince1970: 0))
        let clipboard = model([row])
        let isMissingBefore = await clipboard.fileIsMissing(row)
        XCTAssertFalse(isMissingBefore)

        try FileManager.default.removeItem(atPath: path)
        pasteboard.clearContents()
        pasteboard.setString("copied since", forType: .string)
        let isMissingAfter = await clipboard.fileIsMissing(row)
        XCTAssertTrue(isMissingAfter)

        clipboard.activate(row)

        XCTAssertEqual(pasteboard.string(forType: .string), "copied since")
        XCTAssertEqual(clipboard.itemGoneSentence, ClipboardWidgetModel.fileGoneSentence)
        clipboard.removeGoneItem()
        XCTAssertTrue(clipboard.history.items.isEmpty)
        XCTAssertNil(clipboard.itemGoneSentence)
    }

    // MARK: - Words finished late (WID-16)

    func testWordsFinishedWithNothingCopiedMeanwhileGoOnTheClipboard() {
        let clipboard = model()
        AirlockCopy.history = clipboard
        let mark = AirlockCopy.mark

        XCTAssertFalse(AirlockCopy.putWhenDone("the transcript", since: mark))

        XCTAssertEqual(pasteboard.string(forType: .string), "the transcript")
        XCTAssertEqual(clipboard.history.items.first?.text, "the transcript")
        XCTAssertEqual(clipboard.history.items.first?.sourceBundleID,
                       NSRunningApplication.current.bundleIdentifier, "credited to Airlock")
    }

    /// Copy an address while "Write it out" runs: the address stays on the
    /// clipboard, and the transcript waits in the history.
    func testWordsFinishedAfterAnotherCopyGoToTheHistoryOnly() {
        let clipboard = model()
        AirlockCopy.history = clipboard
        let mark = AirlockCopy.mark
        copyText("14 Harbour Street")
        clipboard.poll()

        XCTAssertTrue(AirlockCopy.putWhenDone("the transcript", since: mark))

        XCTAssertEqual(pasteboard.string(forType: .string), "14 Harbour Street")
        XCTAssertEqual(clipboard.history.items.compactMap(\.text), ["the transcript", "14 Harbour Street"])
        clipboard.poll()
        XCTAssertEqual(clipboard.history.items.count, 2, "nothing kept twice")
    }

    /// With history off there is nowhere else for them, so they go on the
    /// clipboard after all rather than vanish.
    func testWithHistoryOffLateWordsStillReachTheClipboard() {
        let clipboard = model()
        AirlockCopy.history = clipboard
        let mark = AirlockCopy.mark
        copyText("14 Harbour Street")
        clipboard.isEnabled = false

        XCTAssertFalse(AirlockCopy.putWhenDone("the transcript", since: mark))

        XCTAssertEqual(pasteboard.string(forType: .string), "the transcript")
    }

    // MARK: - The count at the cap (WID-14)

    func testTheCountSaysWhenTheCapIsReached() {
        XCTAssertEqual(ClipboardSectionView.countLabel(total: 200, pinned: 0, capacity: 200),
                       "200 of 200 · oldest go first")
        XCTAssertEqual(ClipboardSectionView.countLabel(total: 203, pinned: 3, capacity: 200),
                       "200 of 200 · 3 pinned · oldest go first")
        XCTAssertEqual(ClipboardSectionView.countLabel(total: 12, pinned: 0, capacity: nil), "12 items")
    }

    /// The longest cap line, with the "?" beside Clear, still fits the
    /// narrowest panel at the largest text.
    func testTheCapLineFitsAtThePanelFloor() {
        defer { Theme.setTextScale(1) }
        let worst = ClipboardSectionView.countLabel(total: 1_999, pinned: 999, capacity: 1_000)
        for scale in [1.0, Theme.maxTextScale] {
            Theme.setTextScale(scale)
            let fixed = FilterRowMetrics.footerFixedWidth(count: worst, clear: "Sure?")
            XCTAssertLessThan(fixed, FilterRowMetrics.contentWidthAtPanelFloor, "at textScale \(scale): \(fixed)pt")
        }
    }
}
