import XCTest
import CoreGraphics
@testable import AirlockCore

/// Review WID-03: what a control in the notch says when the pointer rests on
/// it is drawn inside the panel, because macOS shows no tooltips for a panel
/// that never makes Airlock the app in front.
final class NotchHintTests: XCTestCase {
    /// A panel 640 wide and 300 tall whose top 38 points are the band beside
    /// the camera.
    private let panel = CGRect(x: 0, y: 0, width: 640, height: 300)
    private let band: CGFloat = 38

    // MARK: - Where the words go

    func testTheWordsGoUnderTheControlCentred() {
        let control = CGRect(x: 100, y: 6, width: 36, height: 26)
        let frame = HintPlacement.frame(of: CGSize(width: 60, height: 20), for: control,
                                        in: panel, topInset: band)
        XCTAssertEqual(frame.midX, control.midX)
        XCTAssertEqual(frame.minY, control.maxY + HintPlacement.gap)
    }

    func testNearTheBottomTheyGoAboveIt() {
        let control = CGRect(x: 300, y: 270, width: 60, height: 20)
        let frame = HintPlacement.frame(of: CGSize(width: 120, height: 32), for: control,
                                        in: panel, topInset: band)
        XCTAssertEqual(frame.maxY, control.minY - HintPlacement.gap)
    }

    func testTheyNeverLeaveThePanelSideways() {
        let left = HintPlacement.frame(of: CGSize(width: 200, height: 20),
                                       for: CGRect(x: 4, y: 6, width: 36, height: 26),
                                       in: panel, topInset: band)
        XCTAssertEqual(left.minX, panel.minX + HintPlacement.margin)
        let right = HintPlacement.frame(of: CGSize(width: 200, height: 20),
                                        for: CGRect(x: 610, y: 6, width: 26, height: 26),
                                        in: panel, topInset: band)
        XCTAssertEqual(right.maxX, panel.maxX - HintPlacement.margin)
    }

    /// Above a control in the first row would be the band, behind the camera.
    func testTheyNeverGoUpIntoTheBand() {
        let short = CGRect(x: 0, y: 0, width: 640, height: 90)
        let control = CGRect(x: 300, y: 44, width: 60, height: 30)
        let frame = HintPlacement.frame(of: CGSize(width: 200, height: 40), for: control,
                                        in: short, topInset: band)
        XCTAssertGreaterThanOrEqual(frame.minY, band)
        XCTAssertLessThanOrEqual(frame.maxY, short.maxY)
    }

    func testTooWideWordsAreGivenThePanelLessItsMargins() {
        XCTAssertEqual(HintPlacement.widthOffered(in: CGRect(x: 0, y: 0, width: 200, height: 100)),
                       200 - 2 * HintPlacement.margin)
        XCTAssertEqual(HintPlacement.widthOffered(in: panel), HintPlacement.maxWidth)
    }

    // MARK: - When they come

    func testTheFirstHintWaitsForThePointerToRest() {
        XCTAssertEqual(HintTiming.rest, .seconds(2), "the owner asked for two seconds of rest")
        XCTAssertEqual(HintTiming.delay(sinceLastHintEnded: nil), HintTiming.rest)
        XCTAssertEqual(HintTiming.delay(sinceLastHintEnded: 5), HintTiming.rest)
    }

    /// Running the pointer along the tab strip reads each name in turn, as
    /// the Mac's own tooltips do, instead of waiting again at every icon.
    func testTheNextOneComesAtOnceWhileReadingAlongARow() {
        XCTAssertEqual(HintTiming.delay(sinceLastHintEnded: 0.2), .zero)
    }
}

/// Every hint in the notch goes through `notchHint`, never `.help`: a `.help`
/// there is a tooltip macOS does not show while another app is in front,
/// which is nearly always. A scan of the source, like `HouseWordsTests`.
final class NotchHintScanTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    /// What the notch panel draws. Settings and the full windows are left
    /// out: they make Airlock the app in front, so their tooltips show.
    static let panelFolders = ["Sources/AirlockApp/Views", "Sources/AirlockApp/Widgets"]
    static let panelFiles = [
        "Sources/AirlockApp/Meetings/MeetingNotesBanner.swift",
        "Sources/AirlockApp/Licensing/UpgradeReminderViews.swift",
        "Sources/AirlockApp/Licensing/PlanTag.swift",
        "Sources/AirlockApp/Onboarding/PanelOnboardingView.swift",
    ]

    func testNothingInTheNotchLeansOnATooltip() throws {
        let fm = FileManager.default
        var files = Self.panelFiles.map { Self.root.appendingPathComponent($0) }
        for folder in Self.panelFolders {
            let url = Self.root.appendingPathComponent(folder)
            let walk = try XCTUnwrap(fm.enumerator(at: url, includingPropertiesForKeys: nil))
            for case let file as URL in walk where file.pathExtension == "swift" { files.append(file) }
        }
        XCTAssertGreaterThan(files.count, 40, "the panel's sources were not found")
        // The modifier, not a function of ours that happens to be called
        // help (`TrayTileDetails.help(for:)`).
        let help = try NSRegularExpression(pattern: #"(?<!\w)\.help\("#)
        var found: [String] = []
        // The one place `.help` belongs: the fallback outside the panel.
        for file in files where file.lastPathComponent != "NotchHint.swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for (number, line) in text.components(separatedBy: "\n").enumerated() {
                let code = line.components(separatedBy: "//").first ?? ""
                if help.firstMatch(in: code, range: NSRange(code.startIndex..., in: code)) != nil {
                    found.append("\(file.lastPathComponent):\(number + 1)")
                }
            }
        }
        XCTAssertTrue(found.isEmpty, """
            These use .help in the notch, where macOS shows no tooltip while \
            another app is in front. Use .notchHint, which draws the words in \
            the panel and keeps them for VoiceOver:
            \(found.joined(separator: "\n"))
            """)
    }
}
