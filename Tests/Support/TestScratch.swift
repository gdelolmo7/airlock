import Foundation

/// A throwaway directory for one test's files, deleted when the test lets go of
/// it.
///
/// It exists because a test run was making the developer's Mac dirtier every
/// time: a socket file in `/tmp` for every bridge test, a preference file in
/// `~/Library/Preferences` for every defaults test. Thousands of each had
/// collected, none of them read again by anything, and none of them
/// distinguishable at a glance from something real. The build folder is the
/// only place a run is allowed to leave anything.
///
/// **Cleanup is `deinit`, deliberately.** A tidy-up that has to be remembered
/// at each of a dozen call sites is one that eventually is not, which is how
/// this started. Holding the scratch is all a test has to do.
///
/// The name is short on purpose: a Unix socket path cannot exceed 104 bytes
/// (`sun_path`), and that limit is why these files were written straight into
/// `/tmp` in the first place. A per-run temporary directory plus `an-XXXXXXXX/`
/// plus `s.sock` fits with room to spare.
public final class TestScratch {
    private let url: URL
    private var made = false

    /// The directory, made on FIRST USE rather than at init.
    ///
    /// XCTest builds one instance of a test class per test method before it
    /// runs any of them, so a directory made in a property initialiser is made
    /// for every test in the class — including, under `swift test --filter`,
    /// the ones that never run and therefore never tear down. Thirty-one empty
    /// directories from a seven-test run, measured, all of them from tests that
    /// did nothing.
    public var root: URL {
        if !made {
            made = true
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    public init(_ name: String = "an") {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name)-\(UUID().uuidString.prefix(8))", isDirectory: true)
    }

    deinit { remove() }

    /// For a test that holds the scratch in a property: XCTest keeps its test
    /// cases alive, so `deinit` alone would wait for the process to end.
    public func remove() {
        guard made else { return }
        try? FileManager.default.removeItem(at: url)
        made = false
    }

    /// A path for a Unix socket inside it — short, see above. A fresh name per
    /// call, so a test can stand up two bridges without naming them.
    public func socket(_ name: String = String(UUID().uuidString.prefix(8))) -> String {
        root.appendingPathComponent("\(name).sock").path
    }

    /// A path inside it. The file need not exist: an empty policy file that was
    /// never written is how several tests get a deterministic "ask".
    public func file(_ name: String) -> URL {
        root.appendingPathComponent(name)
    }

    /// A directory inside it, made now.
    @discardableResult
    public func folder(_ name: String) -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

/// A throwaway `UserDefaults` suite for one test, gone when the test is.
///
/// A suite opened by NAME (`UserDefaults(suiteName: "SomeTests")`) belongs to
/// `cfprefsd`, which keeps its plist in `~/Library/Preferences` and writes it
/// AFTER the test process has exited. Neither `removePersistentDomain` nor
/// deleting the file gets rid of it: measured, the file is back about a second
/// later. A fresh name per test was therefore one new file per test per run,
/// and tens of thousands of them had collected on one Mac. A fixed name per
/// class kept the count down but made two checkouts running the tests at the
/// same time share, and wipe, each other's values.
///
/// So the suite is opened by PATH instead: a name starting with `/` makes
/// `cfprefsd` keep the plist at that path rather than in
/// `~/Library/Preferences`. Each instance gets its own folder in the temporary
/// directory, so values never leak between tests, classes or checkouts, and
/// `remove()` deletes the folder — with it gone, `cfprefsd`'s late write has
/// nowhere to land. Nothing reaches `~/Library/Preferences` at all. (A value
/// written AFTER `remove()` makes `cfprefsd` put the folder back, but in the
/// temporary directory, which macOS clears by itself.)
///
/// Cleanup is `deinit`, as with `TestScratch`; a test that keeps the store in
/// a property calls `remove()` in `tearDown`, because XCTest keeps its test
/// cases alive until the process ends.
public final class TestDefaults {
    /// The suite's name — a path. Hand THIS to code that opens the suite by
    /// name (`UserDefaults(suiteName:)`, `persistentDomain(forName:)`).
    public let name: String
    public let defaults: UserDefaults
    private let folder: URL

    /// - Parameter purpose: names the plist inside the throwaway folder, which
    ///   is only ever seen while debugging.
    public init(_ purpose: String = "defaults") {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("defaults-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        name = folder.appendingPathComponent(purpose).path
        guard let defaults = UserDefaults(suiteName: name) else {
            preconditionFailure("could not open a defaults suite at \(name)")
        }
        self.defaults = defaults
    }

    deinit { remove() }

    /// Empties the suite and deletes its folder. Safe to call twice.
    public func remove() {
        defaults.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: folder)
    }
}
