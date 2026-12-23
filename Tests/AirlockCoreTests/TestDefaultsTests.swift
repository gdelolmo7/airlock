import AirlockTestSupport
import XCTest

/// The throwaway preferences every defaults test uses. A test run used to
/// leave one file in ~/Library/Preferences per test, tens of thousands of
/// them in all; these pin the two things that stopped it.
final class TestDefaultsTests: XCTestCase {
    /// The values live in a file inside the temporary directory, never in
    /// ~/Library/Preferences, and two stores never see each other's values.
    func testValuesStayInTheirOwnThrowawayFile() throws {
        let store = TestDefaults("TestDefaultsTests")
        let other = TestDefaults("TestDefaultsTests")
        store.defaults.set(42, forKey: "answer")

        XCTAssertTrue(store.name.hasPrefix(FileManager.default.temporaryDirectory.path),
                      "\(store.name) is outside the temporary directory")
        XCTAssertEqual(store.defaults.persistentDomain(forName: store.name)?["answer"] as? Int, 42)
        XCTAssertNil(other.defaults.object(forKey: "answer"),
                     "two tests with the same purpose must not share values")
    }

    /// Removing it takes the values and the folder, so nothing is left for
    /// the preferences daemon to write back once the test process has gone.
    func testRemoveTakesTheValuesAndTheFolder() throws {
        let store = TestDefaults("TestDefaultsTests")
        store.defaults.set(true, forKey: "flag")
        let folder = URL(fileURLWithPath: store.name).deletingLastPathComponent()
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))

        store.remove()

        XCTAssertNil(store.defaults.persistentDomain(forName: store.name))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path),
                       "the folder must go, or the late write lands in it")
    }
}
