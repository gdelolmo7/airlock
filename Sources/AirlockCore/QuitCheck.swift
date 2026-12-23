import Foundation

/// Whether quitting Airlock asks first.
///
/// Since a full window puts Airlock in the Dock (`DockPresence`), ⌘Q while
/// call notes are in front quits the whole app, not the window. Pressed out of
/// habit to "close the notes app" in the middle of a call, it would stop that
/// call's notes. So while notes are being taken, paused included, a quit asks
/// once; at any other time it goes straight through, as it always has.
///
/// A log out, restart or shut down never asks: a question there holds up the
/// whole Mac, and the notes survive it anyway (see `question`).
///
/// An update's "Install and Relaunch" asks too, in its own words. It used to
/// go straight through, on the idea that whoever pressed it had decided; but
/// the update window says nothing about the call, and can come up in the
/// middle of one. Keeping the notes cancels only the restart: Sparkle's
/// installer waits for Airlock to quit, so the update goes in the next time
/// it does, whatever the route.
public enum QuitCheck {
    public enum Reason: Equatable, Sendable {
        /// ⌘Q, Quit from a menu or the Dock, a script.
        case asked
        /// The Mac is logging out, restarting or shutting down.
        case macEnding
        /// An update is restarting Airlock: "Install and Relaunch".
        case updating
    }

    /// Reads the reason off what macOS sent.
    ///
    /// `quitReasonCode` is the four-letter code in the quit event's reason
    /// attribute, nil when there is no event (⌘Q is a menu action, not an
    /// event) or no reason in it (the Dock's Quit, a script). macOS sets it
    /// only when the session is ending, and that wins over an update: nothing
    /// holds up a restart of the Mac. Sparkle's own quit request carries no
    /// reason, so `updating` is what tells it apart from ⌘Q.
    public static func reason(quitReasonCode: UInt32?, updating: Bool) -> Reason {
        if let quitReasonCode, macEndingCodes.contains(quitReasonCode) { return .macEnding }
        if updating { return .updating }
        return .asked
    }

    public static func asks(takingNotes: Bool, reason: Reason) -> Bool {
        takingNotes && reason != .macEnding
    }

    /// The codes the system puts in a quit event while the session ends:
    /// log out (with and without its dialog), restart and shut down (with and
    /// without theirs).
    public static let macEndingCodes: Set<UInt32> = Set(
        ["logo", "rlgo", "rrst", "rsdn", "rest", "shut"].map(fourCharCode)
    )

    static func fourCharCode(_ text: String) -> UInt32 {
        text.utf8.reduce(0) { $0 << 8 | UInt32($1) }
    }

    /// What the question says.
    public struct Question: Equatable, Sendable {
        public let title: String
        public let message: String
        /// The default, for Return and Escape alike: nobody loses notes by
        /// pressing the wrong key.
        public let keep: String
        public let quit: String
    }

    /// Worded for the person, and true to what a quit actually does: the
    /// transcript is written to disk after every sentence, and the next
    /// launch writes the notes of any call that was cut off. So what is lost
    /// is the rest of the call, not what was already said.
    ///
    /// `updating` is the same question for "Install and Relaunch", which also
    /// says what becomes of the update if the notes carry on.
    public static func question(inPerson: Bool, updating: Bool = false) -> Question {
        let message: String
        switch (updating, inPerson) {
        case (false, true):
            message = String(localized: "Quitting now stops the notes for this meeting. What's been said so far is kept, and the notes are written from it when Airlock opens again.")
        case (false, false):
            message = String(localized: "Quitting now stops the notes for this call. What's been said so far is kept, and the notes are written from it when Airlock opens again.")
        case (true, true):
            message = String(localized: "Updating now restarts Airlock and stops the notes for this meeting. What's been said so far is kept, and the notes are written from it when Airlock opens again. If you keep taking notes, Airlock updates the next time it quits.")
        case (true, false):
            message = String(localized: "Updating now restarts Airlock and stops the notes for this call. What's been said so far is kept, and the notes are written from it when Airlock opens again. If you keep taking notes, Airlock updates the next time it quits.")
        }
        return Question(
            title: String(localized: "Airlock is taking notes"),
            message: message,
            keep: String(localized: "Keep taking notes"),
            quit: updating ? String(localized: "Update now") : String(localized: "Quit anyway")
        )
    }
}
