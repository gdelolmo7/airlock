import Foundation

/// Every key the clipboard tab answers to, in one list (review WID-19).
///
/// Pin (⌥P), delete (⌥⌫), the arrows, the two-stage Esc and "press the key
/// again to close" were taught once in setup and nowhere after it. The tab's
/// "?" and the Keys row in Settings › Clipboard both draw this list, so the
/// two cannot tell different stories, and `ClipboardWidgetModel.handle` is
/// what it describes.
public enum ClipboardKeys {
    public struct Key: Equatable, Sendable, Identifiable {
        /// What to press, as it is printed on the keys.
        public let keys: String
        /// What it does, in a few words.
        public let does: String
        public var id: String { keys }
    }

    /// `pastes`: Return pastes rather than copies (auto-paste on and
    /// allowed). `opener`: the key that opens the clipboard, when it is
    /// registered, since pressing it again closes it.
    public static func all(pastes: Bool, opener: String?) -> [Key] {
        var keys = [
            Key(keys: "↑ ↓", does: String(localized: "Choose an item")),
            Key(keys: "↩", does: pastes ? String(localized: "Paste it") : String(localized: "Copy it")),
            Key(keys: "⇧↩", does: pastes ? String(localized: "Paste it as plain text")
                                        : String(localized: "Copy it as plain text")),
            Key(keys: "⌘1 – ⌘9", does: String(localized: "Take a recent item by its number")),
            Key(keys: "⌥1 – ⌥9", does: String(localized: "Take a pinned item by its number")),
            Key(keys: "⌥P", does: String(localized: "Pin or unpin it")),
            Key(keys: "⌥⌫", does: String(localized: "Delete it")),
            Key(keys: "esc", does: String(localized: "Clear the search, then close")),
        ]
        if let opener {
            keys.append(Key(keys: opener, does: String(localized: "Open the clipboard, or close it")))
        }
        return keys
    }
}
