import Foundation

/// What a new version tells the person who just got it, once.
///
/// The owner asked for it on 2026-10-07 ("when I release new things, is there
/// an automated way for users … a new window appears with the new changes?").
/// Sparkle's own window only says that a version exists, and the appcast had no
/// notes in it, so an update arrived silently and nobody learned what it was
/// for.
///
/// **The notes live here, in the app, not on the website.** The card needs no
/// network, works offline, and cannot be told something different from what the
/// build actually contains. The release script reads the same entry back out
/// of the built app (`--whats-new-html`) and puts it beside the DMG, so
/// Sparkle's update window shows it too, before anyone installs. One text, two
/// places, no way for them to drift.
///
/// Writing an entry is part of releasing: a version with no entry shows no
/// card, which is the right failure — a quiet update, not a wrong one.
public enum WhatsNew {
    /// One line on the card: an SF Symbol and a sentence in plain words.
    public struct Item: Equatable, Sendable {
        public let symbol: String
        public let text: String

        public init(_ symbol: String, _ text: String) {
            self.symbol = symbol
            self.text = text
        }
    }

    /// One version's card.
    public struct Notes: Equatable, Sendable {
        /// `CFBundleShortVersionString`, e.g. "1.0.18".
        public let version: String
        /// What the release is, in a few words. Not "What's new" — the card
        /// already says that above it.
        public let title: String
        /// Three or four. The card has no scroll view on purpose: notes that
        /// need one are notes nobody reads. Folded with older versions, the
        /// card keeps the newest `maxItems` lines.
        public let items: [Item]

        public init(version: String, title: String, items: [Item]) {
            self.version = version
            self.title = title
            self.items = items
        }
    }

    /// Every version's notes, newest first. Add the new one at the top when
    /// releasing; old ones stay so a test can check the shape of all of them.
    ///
    /// Written for someone who is not technical: what changes for them on the
    /// Mac, never how.
    public static let catalog: [Notes] = [
        Notes(version: "1.6.0", title: String(localized: "Approvals you can read"), items: [
            Item("checkmark.shield", String(localized: "Requests show the whole command, Always shows its rule, and a notification lets you answer.")),
            Item("tray.and.arrow.down", String(localized: "The shelf shows progress and takes several files; clipboard pastes keep their formatting.")),
            Item("phone", String(localized: "Search inside a call, sort and delete calls. Pro shows how much of the month's notes is left.")),
            Item("laptopcomputer.and.arrow.down", String(localized: "Move your licence to a new Mac yourself, and save, load or reset your settings.")),
        ]),
        Notes(version: "1.5.0", title: String(localized: "An inbox for your agents"), items: [
            Item("tray.full", String(localized: "Agents is an inbox: who needs you comes first. Click one to read its conversation.")),
            Item("chart.bar", String(localized: "Claude usage for every account, as bars that show when you'd run out.")),
            Item("square.grid.2x2", String(localized: "Home, Dashboard, the shelf and the drop box have new, roomier layouts.")),
            Item("crown", String(localized: "Free has every part of Airlock. Pro, the one paid plan, adds whole calls and notes.")),
        ]),
        Notes(version: "1.4.0", title: String(localized: "Dictation, your way"), items: [
            Item("mic", String(localized: "Dictation works without Accessibility: your words are copied, and ⌘V pastes them.")),
            Item("globe", String(localized: "Speak your second language and the live words switch to it within a few words.")),
            Item("person.wave.2", String(localized: "Call notes remember voices you've named. On Free they now cover the first 60 minutes.")),
            Item("cursorarrow.rays", String(localized: "Open on hover can be turned off, and Bloub purrs and stays green when an agent finishes.")),
        ]),
        Notes(version: "1.3.6", title: String(localized: "Words from a video"), items: [
            Item("film", String(localized: "Drop a video on the notch: Write it out copies what's said, Notes from it makes call notes.")),
            Item("wrench.and.screwdriver", String(localized: "Fixes for rules, clipboard history, and key links opened while Airlock is closed.")),
        ]),
        Notes(version: "1.3.5", title: String(localized: "Dictation stays put"), items: [
            Item("mic", String(localized: "Dragging tabs or windows no longer starts dictation. A quick tap starts it only where you can type.")),
        ]),
        Notes(version: "1.3.4", title: String(localized: "Answers close the notch"), items: [
            Item("checkmark.bubble", String(localized: "Answer an agent's question and the notch closes straight away, without growing first.")),
        ]),
        Notes(version: "1.3.3", title: String(localized: "Mute works on WhatsApp"), items: [
            Item("mic.slash", String(localized: "Mute yourself on a WhatsApp call and what you say stays out of the notes.")),
        ]),
        Notes(version: "1.3.2", title: String(localized: "Dictation you never lose"), items: [
            Item("mic", String(localized: "Words that land in no text box go on the clipboard, and the notch tells you. Paste them anywhere.")),
        ]),
        Notes(version: "1.3.1", title: String(localized: "Small fixes"), items: [
            Item("doc.on.clipboard", String(localized: "Click something in the Last copied widget and it moves to the top, as it does in the notch.")),
            Item("tray.and.arrow.down", String(localized: "Drag a file into the open notch and it turns to the shelf before you let go.")),
        ]),
        Notes(version: "1.3.0", title: String(localized: "Add-ons, and notes your way"), items: [
            Item("puzzlepiece.extension", String(localized: "Settings › Add-ons shows what Airlock can do. Remove what you don't use, add it back with the +.")),
            Item("person.2", String(localized: "In meetings in the room, the loudest voice shows as you. Name people from the Calls window too.")),
            // The privacy page promises a new outbound request is in the notes
            // of the version that adds it.
            Item("key", String(localized: "Have a Claude key? Add it in Settings › Meeting notes and your calls go to Anthropic for notes.")),
            Item("widget.small", String(localized: "New desktop widgets: your next call, to-dos, the shelf, what you copied and your agents.")),
        ]),
        Notes(version: "1.2.2", title: String(localized: "Windows across your screens"), items: [
            Item("rectangle.on.rectangle", String(localized: "With Plus, press ⌃⌥ and an arrow twice quickly to send the window to the screen on that side.")),
            Item("rectangle.grid.2x2", String(localized: "Press ⌃⌥A to arrange every window on your screen so they share the space.")),
            Item("arrow.uturn.backward", String(localized: "Put it back on any of those windows returns them all to where they were.")),
        ]),
        Notes(version: "1.2.1", title: String(localized: "Webinar notes and the right words"), items: [
            Item("headphones", String(localized: "With no call on, Take Notes takes notes of the app playing sound. Headphones are fine.")),
            Item("mic", String(localized: "Your voice goes in those notes only while that app is using your microphone.")),
            Item("character.cursor.ibeam", String(localized: "On “Check these words”, Type it lets you write the right word. It goes in everywhere.")),
            Item("menubar.rectangle", String(localized: "During a call, the notch's call pill keeps clear of the menu bar icons beside it.")),
        ]),
        Notes(version: "1.2.0", title: String(localized: "Windows in place, and a better Shelf"), items: [
            Item("rectangle.split.2x2", String(localized: "With Plus, drag a window to the notch or rest on its green button to snap it to a half or quarter.")),
            Item("tray.2", String(localized: "Select files on the shelf as in Finder, or drag a box over several, then drag them out together.")),
            Item("doc.on.clipboard", String(localized: "Write it out puts what you said on the clipboard. Copied call notes paste neatly anywhere.")),
            Item("sparkles", String(localized: "The notch opens without a bounce and hides only over full-screen video. Dictation keeps up on M1.")),
        ]),
        Notes(version: "1.1.0", title: String(localized: "In Spanish, with a drop box"), items: [
            Item("globe", String(localized: "Airlock speaks Spanish now. It follows your Mac's language, or choose one in Settings › General.")),
            Item("tray.and.arrow.down", String(localized: "Drop a file on the notch to keep it, AirDrop it or change its format. Plus also removes backgrounds.")),
            Item("leaf", String(localized: "Hold to ask and the ⌥Space bar are gone, to keep Airlock simple. Dictation setup is one path now.")),
            // The privacy page promises a new outbound request is in the notes
            // of the version that adds it.
            Item("lock.shield", String(localized: "On Free, a call past 30 minutes is kept on your Mac for 7 days. Plus opens it, sending only a key.")),
        ]),
        Notes(version: "1.0.26", title: String(localized: "Call notes by topic"), items: [
            Item("list.bullet.rectangle", String(localized: "On Plus and Pro, call notes go topic by topic, with to-dos by person and words to check.")),
            Item("tray.and.arrow.down", String(localized: "Files dragged onto the island now land on the shelf on a monitor too.")),
            Item("doc.on.clipboard", String(localized: "What you copy from Airlock itself, like a call's notes, now shows in clipboard history.")),
            Item("questionmark.circle", String(localized: "Settings › Plans is simpler, and Settings pages link to help on the website.")),
        ]),
        Notes(version: "1.0.25", title: String(localized: "Who said what on calls"), items: [
            Item("person.2", String(localized: "On Plus and Pro, call notes tell the voices apart: Person 1, Person 2… Name them after.")),
            // The privacy page promises a new outbound request is in the notes
            // of the version that adds it.
            Item("arrow.down.circle", String(localized: "For that, Airlock downloads a voice model once, about 100 MB. Nothing about you is sent.")),
            Item("lock.shield", String(localized: "Voices are told apart on your Mac, and no voice is remembered after the call.")),
            Item("square.stack.3d.up", String(localized: "On Free, the other side stays \u{201C}Them\u{201D}. Settings › Voice shows what Plus adds.")),
        ]),
        Notes(version: "1.0.24", title: String(localized: "Discord calls, and plainer words"), items: [
            Item("headphones", String(localized: "Discord calls are noticed now, so Airlock offers to take notes as it does for other calls.")),
            Item("macwindow", String(localized: "The call notes window no longer goes black partway through a long call.")),
            Item("clock", String(localized: "Call notes show the time of day for each part, and the live card counts the minutes.")),
            Item("text.bubble", String(localized: "Plainer words in the notch and Settings, and every stop says what to do next.")),
        ]),
        Notes(version: "1.0.23", title: String(localized: "Free, Plus and Pro"), items: [
            Item("square.stack.3d.up", String(localized: "Airlock now comes as Free, Plus or Pro. Settings › Plans shows yours and what each adds.")),
            Item("checkmark.seal", String(localized: "Subscribed before plans came? You're on Plus and keep everything you had.")),
            // The privacy page promises a new outbound request is in the notes
            // of the version that adds it.
            Item("chart.bar", String(localized: "Share which features you use to help improve Airlock. Off unless you say yes, never what you type.")),
            Item("macwindow", String(localized: "Calls and Settings share one window that reopens where you left it, plus dictation and Zoom fixes.")),
        ]),
        Notes(version: "1.0.22", title: String(localized: "Call notes, more like an app"), items: [
            Item("dock.rectangle", String(localized: "Call notes and Settings now show in the Dock, in ⌘Tab and in Stage Manager.")),
            Item("person.crop.circle.badge.plus", String(localized: "Name the other person during the call. Notes say \"the other person\", not Them.")),
            Item("bell.badge", String(localized: "A Mac notification tells you when a call's notes are ready.")),
            Item("wrench.and.screwdriver", String(localized: "Airlock no longer quits by itself after a call. Quitting mid-notes asks first.")),
        ]),
        Notes(version: "1.0.21", title: String(localized: "Call notes that keep up"), items: [
            Item("sparkles", String(localized: "Subscribers' call notes are now written online by default, no question asked.")),
            Item("gearshape", String(localized: "Rather keep them on your Mac? Turn off Write notes online in Settings › Voice.")),
            Item("captions.bubble", String(localized: "Words show up as they're said, and the side window tells people apart during the call.")),
            Item("tag", String(localized: "A call with no calendar name gets a title from what it was about.")),
        ]),
        // 1.0.20 also said it asked first, under the next notes. Nothing asks
        // since, and anyone who skips 1.0.20 reads these lines later, so that
        // one is gone.
        Notes(version: "1.0.20", title: String(localized: "Better call notes, online"), items: [
            Item("sparkles", String(localized: "Subscribers can have call notes written online, with better summaries and to-dos.")),
            Item("lock.shield", String(localized: "Nobody keeps your call. Offline, or if you'd rather not, your Mac writes the notes.")),
            Item("gearshape", String(localized: "Change your mind any time on the Voice page in Settings.")),
        ]),
        Notes(version: "1.0.19", title: String(localized: "Notes from your calls"), items: [
            Item("phone.bubble", String(localized: "When a call starts, the notch offers to take notes. A summary and to-dos come when it ends.")),
            Item("captions.bubble", String(localized: "Watch the words appear as they're said, in a small window beside the call.")),
            Item("gearshape", String(localized: "Settings look like the notch now. Call notes can be turned off on the Voice page.")),
            Item("ladybug", String(localized: "If Airlock ever crashes, it can send us a report, but only if you say yes.")),
        ]),
        Notes(version: "1.0.18", title: String(localized: "Cleaner calls, and this note"), items: [
            Item("phone", String(localized: "During a call, the notch shows a crisp logo of the app you're calling.")),
            Item("video", String(localized: "A Google Meet call in your browser shows Meet's logo, even after you switch tabs.")),
            Item("sparkles", String(localized: "After each update, this card tells you what changed. Once.")),
        ]),
    ]

    public static func notes(for version: String, in catalog: [Notes] = catalog) -> Notes? {
        catalog.first { $0.version == version }
    }

    /// What the card shows: one version's notes, or every version the person
    /// has not seen yet folded into one card.
    ///
    /// **Why folded** (owner, 2026-10-07: "what if a user does two updates in
    /// a row?"). The updater always installs the newest version, so someone
    /// back from a month away goes from 1.0.17 straight to 1.0.19, and a card
    /// that showed only 1.0.19's notes would lose 1.0.18's for good. So would
    /// quitting before reading a card. One card, newest first, never more
    /// than `maxItems` lines, and a count of the rest.
    public struct Card: Equatable, Sendable {
        /// The running version: the one written down as seen when it goes.
        public let version: String
        /// The small line above the title: "new in 1.0.18", or "1.0.19 · new
        /// since 1.0.17" when several versions are folded together, so the
        /// card still names the version the person now has.
        public let label: String
        public let title: String
        /// Newest version's lines first.
        public let items: [Item]
        /// Lines left off to keep the card short. Said, never dropped quietly.
        public let moreCount: Int

        public init(version: String, label: String, title: String, items: [Item], moreCount: Int) {
            self.version = version
            self.label = label
            self.title = title
            self.items = items
            self.moreCount = moreCount
        }
    }

    /// The card has no scroll view on purpose.
    public static let maxItems = 4

    /// The title of a card that folds several versions together.
    public static let foldedTitle = String(localized: "New since your last update")

    /// What to do at launch.
    public enum Decision: Equatable, Sendable {
        /// Open the card.
        case show(Card)
        /// Show nothing, but write this version down as seen.
        case remember
        /// Show nothing and write nothing.
        case nothing
    }

    /// - Parameters:
    ///   - version: the running app's version.
    ///   - lastSeen: the version whose card was last shown or skipped, or nil
    ///     on an install that has never recorded one — which is every install
    ///     from before this existed, and they are exactly the people updating.
    ///   - isFirstRun: setup or the welcome is on screen this launch. A new
    ///     user is learning the whole app; a list of what changed since a
    ///     version they never had means nothing to them.
    public static func decide(version: String,
                              lastSeen: String?,
                              isFirstRun: Bool,
                              catalog: [Notes] = catalog) -> Decision {
        // A build with no version (`swift run`) has nothing to compare.
        guard !version.isEmpty else { return .nothing }
        if isFirstRun { return lastSeen == version ? .nothing : .remember }
        if let lastSeen {
            // Only forwards. Going back to an older copy (the owner's backups,
            // a reinstall from an old DMG) is not news, and showing an old card
            // would overwrite the newer version as "seen".
            guard isNewer(version, than: lastSeen) else { return .nothing }
        }
        // Every version after the last one seen, up to the one running.
        // Never a version newer than this build: a catalog entry written ahead
        // of a release describes something this copy does not have.
        let unseen = catalog
            .filter { !isNewer($0.version, than: version) }
            .filter { notes in lastSeen.map { isNewer(notes.version, than: $0) } ?? true }
            .sorted { isNewer($0.version, than: $1.version) }
        guard let card = card(version: version, lastSeen: lastSeen, unseen: unseen) else {
            return .remember
        }
        return .show(card)
    }

    /// Folds notes (newest first) into one card. Nil when there is nothing
    /// to say.
    public static func card(version: String, lastSeen: String?, unseen: [Notes]) -> Card? {
        let lines = unseen.flatMap(\.items)
        guard let newest = unseen.first, !lines.isEmpty else { return nil }
        let shown = Array(lines.prefix(maxItems))
        if unseen.count == 1 {
            return Card(version: version, label: String(localized: "new in \(newest.version)"), title: newest.title,
                        items: shown, moreCount: lines.count - shown.count)
        }
        let label = lastSeen.map { String(localized: "\(newest.version) \u{00B7} new since \($0)") } ?? String(localized: "new in \(newest.version)")
        return Card(version: version, label: label, title: foldedTitle,
                    items: shown, moreCount: lines.count - shown.count)
    }

    /// One version's card on its own, for looking at it on purpose.
    public static func card(for notes: Notes) -> Card {
        let shown = Array(notes.items.prefix(maxItems))
        return Card(version: notes.version, label: String(localized: "new in \(notes.version)"), title: notes.title,
                    items: shown, moreCount: notes.items.count - shown.count)
    }

    /// The card Help › What's New in Airlock opens again, any time: the
    /// running version's notes, or, for a version that shipped without any,
    /// the newest notes before it. Never a version newer than this build.
    /// A build with no version (`swift run`) gets the newest notes there are.
    /// Nil only with nothing in the catalog to show.
    public static func cardToReopen(version: String, catalog: [Notes] = catalog) -> Card? {
        let candidates = version.isEmpty ? catalog : catalog.filter { !isNewer($0.version, than: version) }
        let newest = candidates.max { isNewer($1.version, than: $0.version) }
        return newest.map(card(for:))
    }

    /// The website's list of every version, opened at this one. Where the
    /// card's "more changes" goes: the card stays short, the page has the rest.
    public static func changelogURL(for version: String) -> URL {
        URL(string: "https://useairlock.app/changelog#v\(version)")!
    }

    private static func isNewer(_ a: String, than b: String) -> Bool {
        a.compare(b, options: .numeric) == .orderedDescending
    }

    /// The same notes for Sparkle's update window: an HTML fragment with no
    /// DOCTYPE or body tags, which `generate_appcast` embeds in the appcast as
    /// CDATA when it finds it beside the DMG under the same name.
    public static func html(_ notes: Notes) -> String {
        var lines = ["<h3>\(escape(notes.title))</h3>", "<ul>"]
        lines += notes.items.map { "  <li>\(escape($0.text))</li>" }
        lines.append("</ul>")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
