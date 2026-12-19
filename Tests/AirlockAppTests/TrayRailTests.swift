import XCTest
import AppKit
@testable import AirlockApp
@testable import AirlockCore

/// The destinations rail's routing and budget.
///
/// This is the only part of the feature `swift test` can see: the drop itself
/// runs through a real NSDraggingSession and an armed borderless window, which
/// no test process has. So the geometry that decides WHICH card a release lands
/// on is pure and lives here — a drop resolving to Trash when it was aimed at
/// AirDrop is the failure that matters, and it is silent.
@MainActor
final class TrayRailTests: XCTestCase {

    /// Three cards of 200 with 8 between them.
    private let size = CGSize(width: 616, height: 40)

    private func hit(_ x: CGFloat, hasDestinations: Bool = true) -> TrayRailDestination? {
        TrayRailLayout.destination(atRailLocal: CGPoint(x: x, y: 20),
                                   size: size, hasDestinations: hasDestinations)
    }

    // MARK: - Routing

    /// AirDrop, Downloads, Trash, left to right in equal shares. The view lays
    /// them out the same way and the two MUST agree.
    func testTheThreeCardsAreWhereTheViewDrawsThem() {
        XCTAssertEqual(hit(0), .airDrop)
        XCTAssertEqual(hit(199), .airDrop)
        XCTAssertEqual(hit(209), .downloads)
        XCTAssertEqual(hit(407), .downloads)
        XCTAssertEqual(hit(417), .trash)
        XCTAssertEqual(hit(616), .trash)
    }

    /// A point in a gap is not a vote for the nearer card. Falling through to the
    /// shelf is harmless; guessing between Downloads and Trash is not.
    func testGapsBetweenCardsRouteNowhere() {
        XCTAssertNil(hit(204))
        XCTAssertNil(hit(412))
    }

    /// An empty shelf has nothing to send anywhere, so the whole row is AirDrop,
    /// which is what stops a drop finding a Trash card that is not drawn.
    func testAnEmptyShelfIsAllAirDrop() {
        XCTAssertEqual(hit(1, hasDestinations: false), .airDrop)
        XCTAssertEqual(hit(412, hasDestinations: false), .airDrop)
        XCTAssertEqual(hit(616, hasDestinations: false), .airDrop)
    }

    func testPointsOutsideTheRailRouteNowhere() {
        XCTAssertNil(hit(-1))
        XCTAssertNil(hit(617))
        XCTAssertNil(TrayRailLayout.destination(
            atRailLocal: CGPoint(x: 50, y: size.height + 1), size: size, hasDestinations: true))
    }

    /// The panel-space entry point is the rail-local one with the origin taken
    /// off. If these disagree, an inbound drop lands on a different card than the
    /// one that lit up.
    func testPanelSpaceAgreesWithRailLocal() {
        let rail = CGRect(origin: CGPoint(x: 12, y: 280), size: size)
        for x in stride(from: 2.0, to: 614.0, by: 7) {
            XCTAssertEqual(
                TrayRailLayout.destination(atPanelPoint: CGPoint(x: 12 + x, y: 300),
                                           rail: rail, hasDestinations: true),
                hit(x),
                "disagreement at rail-local x=\(x)")
        }
    }

    // MARK: - Safety

    /// Only AirDrop may be reached by a drag that came from outside the app.
    /// Downloads and Trash act on files the shelf owns, so their unreachability
    /// is structural rather than a guard that could be got wrong.
    func testOnlyAirDropAcceptsInboundDrags() {
        XCTAssertTrue(TrayRailDestination.airDrop.acceptsInbound)
        XCTAssertFalse(TrayRailDestination.downloads.acceptsInbound)
        XCTAssertFalse(TrayRailDestination.trash.acceptsInbound)
    }

    /// Ownership is the gate that holds even if reachability does not. A shelf
    /// path passes; anything else is refused, including a file in a SUBFOLDER of
    /// the tray, which is not a shelf item.
    func testOwnershipAcceptsOnlyDirectChildrenOfTheTray() {
        let tray = URL(fileURLWithPath: "/Users/x/Airlock/tray")
        XCTAssertTrue(TrayShelfOwnership.owns(tray.appendingPathComponent("a.pdf"), tray: tray))
        XCTAssertFalse(TrayShelfOwnership.owns(
            URL(fileURLWithPath: "/Users/x/Desktop/taxes.pdf"), tray: tray))
        XCTAssertFalse(TrayShelfOwnership.owns(
            tray.appendingPathComponent("sub/a.pdf"), tray: tray))
    }

    func testOwnershipFilterDropsEverythingForeign() {
        let tray = URL(fileURLWithPath: "/Users/x/Airlock/tray")
        let mixed = [tray.appendingPathComponent("keep.png"),
                     URL(fileURLWithPath: "/Users/x/Documents/nope.png")]
        XCTAssertEqual(TrayShelfOwnership.filter(mixed, tray: tray), [mixed[0]])
    }
}
