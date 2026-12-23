import AirlockCore
import AppKit
import DynamicNotchKit

/// The third listener on `Moments`, beside `Sounds` and `Ticks`: what
/// VoiceOver says (review A11Y-03). Which moments speak, and how loudly, is
/// `SpokenMoments` (Core); this only posts.
///
/// `announcementRequested` is a no-op unless VoiceOver is running, so this
/// costs nothing for anyone else: no sound, no banner, no permission. It is
/// posted on the notch panel when it is on screen, since an announcement
/// attributed to nothing can be dropped, and an `LSUIElement` app has no
/// main window to attribute it to.
@MainActor
enum Spoken {
    private static var dedupe = SpokenDedupe()

    /// Registers every moment that has a sentence. Called once, with the
    /// other listeners.
    static func listen(to moments: Moments = .shared) {
        for moment in Moment.allCases {
            guard let line = SpokenMoments.line(for: moment) else { continue }
            moments.listen(to: moment) { say(line) }
        }
    }

    static func say(_ line: SpokenLine, now: Date = Date()) {
        let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, NSWorkspace.shared.isVoiceOverEnabled,
              dedupe.admit(text, at: now) else { return }
        let element: Any = NSApp.windows.first { $0 is DynamicNotchPanel && $0.isVisible }
            ?? NSApp.keyWindow ?? NSApp as Any
        NSAccessibility.post(
            element: element,
            notification: .announcementRequested,
            userInfo: [
                .announcement: text,
                .priority: priority(line.priority).rawValue,
            ]
        )
    }

    private static func priority(_ priority: SpokenLine.Priority) -> NSAccessibilityPriorityLevel {
        switch priority {
        case .low: .low
        case .medium: .medium
        case .high: .high
        }
    }
}
