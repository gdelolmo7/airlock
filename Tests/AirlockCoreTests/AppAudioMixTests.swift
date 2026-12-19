import XCTest
@testable import AirlockCore

/// The rules that decide whether Airlock is in somebody's audio path.
///
/// `needsTap` is the one that matters. Taking an app's audio over costs a
/// process tap, an aggregate device and a realtime thread — and puts a bug in
/// this app between a person and their music. At unity, unmuted, the answer has
/// to be no, or every audible app on the machine gets routed through us for the
/// privilege of being multiplied by one.
final class AppAudioMixTests: XCTestCase {

    // MARK: - When to take over

    func testUnityAndUnmutedNeedsNoTap() {
        XCTAssertFalse(AppMix.needsTap(gain: 1, isMuted: false))
    }

    func testFloatingPointNoiseAroundUnityStillNeedsNoTap() {
        // A slider dragged and released near the middle lands on 0.9999997, not
        // 1.0. Without a tolerance that silently routes audio through us forever
        // — the worst kind of "on", because nothing on screen says so.
        XCTAssertFalse(AppMix.needsTap(gain: 1.0000001, isMuted: false))
        XCTAssertFalse(AppMix.needsTap(gain: 0.9999997, isMuted: false))
    }

    func testAnyRealChangeNeedsATap() {
        XCTAssertTrue(AppMix.needsTap(gain: 0.5, isMuted: false))
        XCTAssertTrue(AppMix.needsTap(gain: 0, isMuted: false))
    }

    func testThereIsNoBoostAndAskingForOneIsNotATap() {
        // The ceiling is unity: above it this is gain into a hard clamp with no
        // limiter, which is distortion rather than loudness — and a 0–200 app
        // slider beside a 0–100 output slider made 90 sit left of 62. A stale
        // preference asking for 1.5 must land on unity, and unity means we stay
        // out of the audio path entirely.
        XCTAssertEqual(AppMix.unity, AppMix.maxGain)
        XCTAssertEqual(AppMix.unity, AppMix.clamp(1.5))
        XCTAssertFalse(AppMix.needsTap(gain: 1.5, isMuted: false),
                       "a clamped-to-unity level is no reason to take over an app's audio")
    }

    func testMuteNeedsATapEvenAtUnity() {
        // Mute is not "gain 0" — the level survives it, so the gain stays where
        // the person left it and only the tap enforces silence.
        XCTAssertTrue(AppMix.needsTap(gain: 1, isMuted: true))
    }

    // MARK: - What the level means

    func testMuteBeatsGain() {
        XCTAssertEqual(0, AppMix.multiplier(gain: 1.8, isMuted: true))
    }

    func testGainIsClampedToTheCeiling() {
        XCTAssertEqual(AppMix.maxGain, AppMix.clamp(99))
        XCTAssertEqual(0, AppMix.clamp(-1))
    }

    func testNonFiniteGainFallsBackToUnityRatherThanSilence() {
        // A NaN reaching the audio thread is a multiply that poisons the buffer.
        // Unity is the safe answer: it is what the app asked for in the first
        // place, and it is the value at which we get out of the way entirely.
        XCTAssertEqual(AppMix.unity, AppMix.clamp(.nan))
        XCTAssertEqual(AppMix.unity, AppMix.clamp(.infinity))
        XCTAssertFalse(AppMix.needsTap(gain: .nan, isMuted: false))
    }

    // MARK: - Which rows, in what order

    private func app(_ id: String, _ name: String) -> AudibleApp {
        AudibleApp(bundleID: id, pids: [1], name: name)
    }

    // MARK: - Keeping a running tap honest

    func testAHealthyTapIsLeftAlone() {
        XCTAssertEqual(.keep, AppMix.supervise(outputChanged: false,
                                               processesChanged: false,
                                               callbacksAdvancing: true,
                                               hasSomewhereToWrite: true))
    }

    func testAMovedOutputDeviceRebuilds() {
        // The aggregate names its output device once, at creation. Switch to
        // AirPods and this tap keeps writing to the speakers — and the app
        // cannot be heard anywhere else, because `.mutedWhenTapped` took its own
        // path away.
        XCTAssertEqual(.rebuild, AppMix.supervise(outputChanged: true,
                                                  processesChanged: false,
                                                  callbacksAdvancing: true,
                                                  hasSomewhereToWrite: true))
    }

    func testNewProcessesRebuild() {
        XCTAssertEqual(.rebuild, AppMix.supervise(outputChanged: false,
                                                  processesChanged: true,
                                                  callbacksAdvancing: true,
                                                  hasSomewhereToWrite: true))
    }

    func testATapThatStoppedDeliveringIsAbandonedRatherThanRebuilt() {
        // Abandon, not rebuild: it stopped for a reason we cannot name, and the
        // app is muted for as long as the tap exists. Destroying it is what
        // unmutes them, so the fail-open move is to let go.
        XCTAssertEqual(.abandon, AppMix.supervise(outputChanged: false,
                                                  processesChanged: false,
                                                  callbacksAdvancing: false,
                                                  hasSomewhereToWrite: true))
    }

    func testAStallIsExplainedByADeviceChangeAndRebuildsInstead() {
        // The precedence that makes this a function rather than two `if`s at the
        // call site. Switching output stops the old aggregate, so the very check
        // that spots a dead tap fires on a healthy one mid-switch. Abandoning
        // there would drop an app that was about to work again — and the level
        // the person set would silently stop applying.
        XCTAssertEqual(.rebuild, AppMix.supervise(outputChanged: true,
                                                  processesChanged: false,
                                                  callbacksAdvancing: false,
                                                  hasSomewhereToWrite: false))
        XCTAssertEqual(.rebuild, AppMix.supervise(outputChanged: false,
                                                  processesChanged: true,
                                                  callbacksAdvancing: false,
                                                  hasSomewhereToWrite: false))
    }

    func testCallbacksWithNowhereToWriteAreNotHealth() {
        // MEASURED, rebuilding onto an aggregate output device: buffers arrived
        // at the usual ninety a second with an output list of ZERO buffers. The
        // callback counter said healthy; every sample was dropped and the app
        // stayed muted. Liveness is being called AND having somewhere to write.
        XCTAssertEqual(.abandon, AppMix.supervise(outputChanged: false,
                                                  processesChanged: false,
                                                  callbacksAdvancing: true,
                                                  hasSomewhereToWrite: false))
    }

    // MARK: - Getting from a helper process to the app it belongs to

    func testPidsAreSortedSoAnUnchangedAppComparesEqual() {
        // The owner rebuilds the tap when the process set changes. Enumeration
        // order is not stable, so without sorting every refresh would look like
        // a change and tear down a working tap twice a second.
        XCTAssertEqual(AudibleApp(bundleID: "x", pids: [9, 3, 7], name: "X"),
                       AudibleApp(bundleID: "x", pids: [3, 7, 9], name: "X"))
    }

    func testAHelperResolvesToTheAppItIsNamedAfter() {
        // The case that made YouTube invisible: Chrome's audio comes from
        // `com.google.Chrome.helper`, which is not itself a running application.
        XCTAssertEqual("com.google.Chrome",
                       AppMix.owningBundleID(forHelper: "com.google.Chrome.helper",
                                             among: ["com.google.Chrome", "com.spotify.client"]))
    }

    func testLongestMatchWinsSoTheRowLandsOnTheRightApp() {
        XCTAssertEqual("com.brave.Browser",
                       AppMix.owningBundleID(forHelper: "com.brave.Browser.helper.renderer",
                                             among: ["com.brave", "com.brave.Browser"]))
    }

    func testAnAppIsItsOwnOwner() {
        XCTAssertEqual("com.spotify.client",
                       AppMix.owningBundleID(forHelper: "com.spotify.client",
                                             among: ["com.spotify.client"]))
    }

    func testNoGuessingWhenNothingMatches() {
        // Safari's media lives in WebKit's helpers, which share no prefix
        // with `com.apple.Safari`. The name must not find it: a guess would
        // put Safari's slider on somebody else's audio. What macOS holds
        // responsible finds it instead (`pickOwner`).
        XCTAssertNil(AppMix.owningBundleID(forHelper: "com.apple.WebKit.WebContent",
                                           among: ["com.apple.Safari", "com.google.Chrome"]))
    }

    func testAPrefixThatIsNotADottedBoundaryIsNotAMatch() {
        // "com.foo" must not adopt "com.foobar" — they are different vendors.
        XCTAssertNil(AppMix.owningBundleID(forHelper: "com.foobar.helper",
                                           among: ["com.foo"]))
    }

    func testEveryAppAHelperIsNamedAfterIsListedMostSpecificFirst() {
        // Discord registers both its helpers as apps of their own, so the
        // helper's own entry comes first and Discord itself last.
        XCTAssertEqual(["com.hnc.Discord.helper.Renderer", "com.hnc.Discord.helper", "com.hnc.Discord"],
                       AppMix.owningBundleIDs(forHelper: "com.hnc.Discord.helper.Renderer",
                                              among: ["com.hnc.Discord", "com.spotify.client",
                                                      "com.hnc.Discord.helper",
                                                      "com.hnc.Discord.helper.Renderer"]))
    }

    // MARK: - Picking the app a person would recognise

    private struct Proc: Equatable {
        let id: String
        let regular: Bool
    }

    private func pick(own: Proc?, ancestors: [Proc] = [], named: [Proc] = [],
                      responsible: Proc? = nil) -> Proc? {
        AppMix.pickOwner(own: own, ancestors: ancestors, named: named,
                         responsible: { responsible }, isRegular: \.regular)
    }

    private let discord = Proc(id: "com.hnc.Discord", regular: true)
    private let renderer = Proc(id: "com.hnc.Discord.helper.Renderer", regular: false)

    func testDiscordsVoiceHelperBelongsToDiscordNotToItself() {
        // The live case: the helper on the mic is a background app of its
        // own, with Discord as its parent. Taking it at its word lost the call.
        XCTAssertEqual(discord, pick(own: renderer, ancestors: [discord], named: [renderer, discord]))
    }

    func testTheNameFindsTheAppWhenTheParentIsGone() {
        XCTAssertEqual(discord, pick(own: renderer, named: [renderer, discord]))
    }

    func testARegularAppIsItsOwnOwnerEvenWithAnAppAboveIt() {
        // An app opened from a terminal is that app, not the terminal.
        let terminal = Proc(id: "com.googlecode.iterm2", regular: true)
        let zoom = Proc(id: "us.zoom.xos", regular: true)
        XCTAssertEqual(zoom, pick(own: zoom, ancestors: [terminal]))
    }

    func testTheNearestRegularAncestorWins() {
        let middle = Proc(id: "com.example.helper", regular: false)
        XCTAssertEqual(discord, pick(own: nil, ancestors: [middle, discord]))
    }

    func testABackgroundAppWithNothingAboveItStaysItself() {
        // A menu-bar app keeps its own entry, which the callers then turn
        // away for not being regular, exactly as before.
        let menuBar = Proc(id: "com.example.menubar", regular: false)
        XCTAssertEqual(menuBar, pick(own: menuBar, named: [menuBar]))
    }

    func testNothingToPickIsNil() {
        XCTAssertNil(pick(own: nil))
    }

    // MARK: - The app macOS holds responsible (Safari)

    private let safari = Proc(id: "com.apple.Safari", regular: true)
    private let webKitGPU = Proc(id: "com.apple.WebKit.GPU", regular: false)

    func testSafarisWebKitHelperBelongsToSafari() {
        // The live case, measured: the helper playing a Safari tab is listed
        // as a background app of its own, under launchd, named after nothing
        // that runs. Only macOS knows it was started for Safari.
        XCTAssertEqual(safari, pick(own: webKitGPU, named: [webKitGPU], responsible: safari))
    }

    func testAHelperThatIsNoAppAtAllBelongsToTheResponsibleApp() {
        XCTAssertEqual(safari, pick(own: nil, responsible: safari))
    }

    func testWithoutAnAnswerFromMacOSTheHelperStaysNobodys() {
        // The lookup missing, or macOS not saying: the old answer, which the
        // callers turn away for not being a regular app. Never a guess.
        XCTAssertEqual(webKitGPU, pick(own: webKitGPU, named: [webKitGPU], responsible: nil))
        XCTAssertNil(pick(own: nil, responsible: nil))
    }

    func testAResponsibleProcessThatIsNotARegularAppIsNoOwner() {
        // A simulator's or a background agent's helper stays as it was.
        let agent = Proc(id: "com.example.agent", regular: false)
        XCTAssertEqual(webKitGPU, pick(own: webKitGPU, responsible: agent))
        XCTAssertNil(pick(own: nil, responsible: agent))
    }

    func testTheResponsibleAppIsAskedLastAndOnlyWhenNeeded() {
        // Whatever resolved before resolves the same way, and macOS is not
        // even asked.
        let terminal = Proc(id: "com.googlecode.iterm2", regular: true)
        var asked = 0
        let ask: () -> Proc? = { asked += 1; return terminal }
        XCTAssertEqual(discord, AppMix.pickOwner(own: discord, ancestors: [], named: [],
                                                 responsible: ask, isRegular: \.regular))
        XCTAssertEqual(discord, AppMix.pickOwner(own: renderer, ancestors: [discord], named: [],
                                                 responsible: ask, isRegular: \.regular))
        XCTAssertEqual(discord, AppMix.pickOwner(own: renderer, ancestors: [], named: [renderer, discord],
                                                 responsible: ask, isRegular: \.regular))
        XCTAssertEqual(0, asked)
    }

    func testMacOSIsNotAskedAboutTheSystemsOwnSoundProcesses() {
        // A speech daemon started on an app's behalf must not become that
        // app's sound, or that app's call.
        XCTAssertFalse(AppMix.mayAskResponsible(forHelper: "com.apple.corespeechd"))
        XCTAssertFalse(AppMix.mayAskResponsible(forHelper: "com.apple.CoreSpeech"))
        XCTAssertFalse(AppMix.mayAskResponsible(forHelper: "com.apple.assistantd"))
        XCTAssertFalse(AppMix.mayAskResponsible(forHelper: "com.apple.audio.SandboxHelper"))
        XCTAssertFalse(AppMix.mayAskResponsible(forHelper: "com.apple.TelephonyUtilities"))
    }

    func testMacOSIsAskedAboutWebKitsHelpersAndUnnamedProcesses() {
        XCTAssertTrue(AppMix.mayAskResponsible(forHelper: "com.apple.WebKit.GPU"))
        XCTAssertTrue(AppMix.mayAskResponsible(forHelper: "com.apple.WebKit.WebContent"))
        XCTAssertTrue(AppMix.mayAskResponsible(forHelper: nil))
        XCTAssertTrue(AppMix.mayAskResponsible(forHelper: ""))
    }

    func testThePlayingAppIsNeverTheOneTheCapHides() {
        let apps = [app("a", "Aaa"), app("b", "Bbb"), app("c", "Ccc"),
                    app("z", "Zzz")]
        let rows = AppMix.rows(apps, playing: "z", limit: 2)
        XCTAssertEqual(["z", "a"], rows.shown.map(\.bundleID))
        XCTAssertEqual(2, rows.hidden)
    }

    /// The pin is a bundle ID from the media card, and the media card can name
    /// a player that is not in this list at all — quit between one poll and the
    /// next, or simply running and silent. That has to be inert: no phantom
    /// row, no reordering, no crash on the way past.
    func testAPinNamingSomethingAbsentChangesNothing() {
        let apps = [app("a", "Aaa"), app("b", "Bbb"), app("c", "Ccc")]
        let rows = AppMix.rows(apps, playing: "com.nobody.here", limit: 2)
        XCTAssertEqual(["a", "b"], rows.shown.map(\.bundleID))
        XCTAssertEqual(1, rows.hidden)
    }

    func testOrderIsAlphabeticalAndDoesNotDependOnAnythingThatMoves() {
        // Sorting by level or loudness makes rows swap under the pointer
        // mid-drag. Boring and still beats clever and jumpy.
        let apps = [app("c", "Chrome"), app("a", "Ardour"), app("b", "Books")]
        XCTAssertEqual(["Ardour", "Books", "Chrome"],
                       AppMix.rows(apps, playing: nil, limit: 10).shown.map(\.name))
    }

    func testTiedNamesFallBackToBundleIDSoOrderIsStable() {
        let apps = [app("z.dup", "Same"), app("a.dup", "Same")]
        XCTAssertEqual(["a.dup", "z.dup"],
                       AppMix.rows(apps, playing: nil, limit: 10).shown.map(\.bundleID))
    }

    func testNothingIsHiddenWhenEverythingFits() {
        let apps = [app("a", "A"), app("b", "B")]
        let rows = AppMix.rows(apps, playing: nil, limit: 4)
        XCTAssertEqual(2, rows.shown.count)
        XCTAssertEqual(0, rows.hidden)
    }

    // MARK: - Who is not an app

    func testSystemAudioClientsAreNotOfferedAsApps() {
        // Core Audio's process list on an idle Mac is mostly daemons. A mixer
        // offering to mute the speech server is noise; offering to mute us is a
        // feedback loop.
        XCTAssertTrue(AppMix.isSystemProcess(bundleID: "com.apple.controlcenter"))
        XCTAssertTrue(AppMix.isSystemProcess(bundleID: "com.apple.CoreSpeech"))
        XCTAssertTrue(AppMix.isSystemProcess(bundleID: "com.airlock.app"))
        XCTAssertTrue(AppMix.isSystemProcess(bundleID: "com.agenticnotch.app"),
                      "pre-rename installs still exist — see IdentityMigration")
    }

    func testRealAppsAreNotFilteredOut() {
        XCTAssertFalse(AppMix.isSystemProcess(bundleID: "com.spotify.client"))
        XCTAssertFalse(AppMix.isSystemProcess(bundleID: "com.apple.Music"))
        XCTAssertFalse(AppMix.isSystemProcess(bundleID: "com.google.Chrome"))
    }
}
