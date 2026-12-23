import AirlockCore
import UserNotifications

/// The one channel that survives Airlock not being frontmost.
///
/// **Why this exists.** Dictation types into OTHER apps, so when it fails the
/// panel reporting it is by construction the surface the user is not looking
/// at. A transcript can be recovered from the clipboard; knowing it happened
/// cannot be recovered from anywhere. Fifteen words once went missing with no
/// visible trace, and the status line saying why was on screen the whole time —
/// in the notch, behind the window being typed into.
///
/// **Authorization is asked for at the moment it is first needed, never at
/// launch.** That is the same rule the microphone follows, and for the same
/// reason recorded there: a prompt at launch is the one people deny reflexively.
/// A dictation that just failed is an explicit user action that earns the ask,
/// and so are notes the user asked for being ready.
///
/// **Nothing the user said ever goes in a notification.** The transcript is
/// theirs and may be anything; the body says where it went, not what it was.
/// A call's notes are announced by when the call was, never by its title,
/// which is written from its words.
enum Notifications {
    /// The notification center, or nil in a process with no app bundle.
    ///
    /// **Everything that touches the center gets it here.** Without a bundle,
    /// `UNUserNotificationCenter.current()` raises an Objective-C exception,
    /// and nothing can catch it: the raise happens inside `dispatch_once`, and
    /// libdispatch ends the process when an exception escapes one of its
    /// callouts. `ALExceptionCatcher` on the stack makes no difference — tried.
    /// That is how `AIRLOCK_DEMO=1 swift run AirlockApp` died at launch from
    /// 2eaa587 on: the delegate was set on every launch, and `swift run` has no
    /// bundle.
    ///
    /// Such a run simply has no notifications — there is nowhere for one to
    /// come from, and nothing for a click on it to open. A test keeps this the
    /// only caller of `current()`, so the next notification cannot reintroduce
    /// the crash by asking directly.
    static func center() -> UNUserNotificationCenter? {
        AppBundle.isBundled ? UNUserNotificationCenter.current() : nil
    }

    /// Post, asking for permission first if it has never been asked.
    ///
    /// Silent on refusal by design: somebody who declined notifications has
    /// said what they want, and a fallback nag would be worse than the silence
    /// this was written to fix.
    ///
    /// - Parameter opens: where clicking it lands. **Required, with no default**
    ///   — a notification that reports a problem and then drops you nowhere is
    ///   half a feature, and a default would let the next one inherit a
    ///   destination nobody chose for it.
    static func post(title: String, body: String, identifier: String,
                     opens pane: SettingsPane) {
        post(title: title, body: body, identifier: identifier, userInfo: [Key.pane: pane.rawValue])
    }

    /// The same, landing on the exact row rather than just its page — see
    /// `SettingsAnchor`.
    static func post(title: String, body: String, identifier: String,
                     opens anchor: SettingsAnchor) {
        post(title: title, body: body, identifier: identifier,
             userInfo: [Key.pane: anchor.pane.rawValue, Key.anchor: anchor.rawValue])
    }

    /// Landing on a call in the notes window: its folder's name, as the
    /// notes model knows calls.
    static func post(title: String, body: String, identifier: String, opensCall folder: String) {
        post(title: title, body: body, identifier: identifier, userInfo: [Key.call: folder])
    }

    private static func post(title: String, body: String, identifier: String,
                             userInfo: [String: String]) {
        Task {
            // Fetched inside the task rather than held as a static: under Swift
            // 6 a non-Sendable singleton in a global is a compile error, and
            // `center()` is cheap.
            guard let center = Self.center() else { return }
            let settings = await center.notificationSettings()
            switch settings.authorizationStatus {
            case .notDetermined:
                guard let granted = try? await center.requestAuthorization(options: [.alert]),
                      granted else { return }
            case .denied:
                return
            default:
                break
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            // Carried on the notification rather than looked up from the
            // identifier, so the destination travels with the message. A table
            // mapping identifiers to panes elsewhere is a table that goes stale
            // the first time somebody adds a notification and forgets it.
            content.userInfo = userInfo
            // A stable identifier per KIND, so ten failed dictations leave one
            // notification rather than ten. The newest replaces the last. A
            // call's notes are each their own (`ID.notesReady`).
            try? await center.add(UNNotificationRequest(identifier: identifier,
                                                       content: content,
                                                       trigger: nil))
        }
    }

    enum Key {
        static let pane = "airlock.pane"
        static let anchor = "airlock.anchor"
        static let call = "airlock.call"
        /// A waiting request's session and request ids, so a button on its
        /// notification answers exactly that request and nothing that took
        /// its card since.
        static let session = "airlock.session"
        static let request = "airlock.request"
    }

    // MARK: - A request waiting on you

    /// The buttons a request's notification can carry (`GateNotice.Button`).
    enum Action {
        static let approve = "agents.request.approve"
        static let deny = "agents.request.deny"
        static let open = "agents.request.open"
    }

    /// One category per set of buttons `GateNotice.buttons` can return. The
    /// category is chosen when the notification is posted, so a risky
    /// request's notification has no Approve to press at all.
    enum Category {
        static func identifier(for buttons: [GateNotice.Button]) -> String {
            "agents.request." + buttons.map(\.rawValue).joined(separator: "-")
        }
        static let all: [[GateNotice.Button]] = [[.approve, .deny, .open], [.deny, .open], [.open]]
    }

    /// Registers the request categories. Called once at launch, beside the
    /// delegate.
    ///
    /// Approve and Deny ask for the Mac to be unlocked first: a request is
    /// not answered by whoever walks past a locked Mac. Open brings Airlock
    /// forward. Neither answer opens anything, so somebody in another app
    /// stays where they are.
    static func registerRequestActions() {
        guard let center = center() else { return }
        let approve = UNNotificationAction(identifier: Action.approve,
                                           title: String(localized: "Approve"),
                                           options: [.authenticationRequired])
        let deny = UNNotificationAction(identifier: Action.deny,
                                        title: String(localized: "Deny"),
                                        options: [.authenticationRequired, .destructive])
        let open = UNNotificationAction(identifier: Action.open,
                                        title: String(localized: "Open"),
                                        options: [.foreground])
        let byButton: [GateNotice.Button: UNNotificationAction] = [.approve: approve, .deny: deny, .open: open]
        let categories = Category.all.map { buttons in
            UNNotificationCategory(identifier: Category.identifier(for: buttons),
                                   actions: buttons.compactMap { byButton[$0] },
                                   intentIdentifiers: [],
                                   options: [])
        }
        center.setNotificationCategories(Set(categories))
    }

    /// Ask for permission now, if it has never been asked — at a moment the
    /// person is likely at the Mac (a card just opened, or they turned the
    /// setting on), rather than when the first notification is due, which is
    /// by design a moment they are away and the question goes unanswered.
    static func askIfNeverAsked() {
        Task {
            guard let center = Self.center() else { return }
            let settings = await center.notificationSettings()
            guard settings.authorizationStatus == .notDetermined else { return }
            _ = try? await center.requestAuthorization(options: [.alert])
        }
    }

    /// Post a waiting request's notification. One per session: a newer
    /// request in the same session replaces it.
    ///
    /// **This one does carry the command**, unlike the one for a request that
    /// ran out of time: Approve on a notification that does not say what it
    /// approves would be approving unread. It is taken back the moment the
    /// request leaves its card (`withdraw`), so it does not stay in the list,
    /// and macOS shows notification text on a locked screen only if the
    /// person chose that in System Settings.
    static func postRequest(title: String, body: String, sessionID: String, requestID: String,
                            buttons: [GateNotice.Button]) {
        Task {
            guard let center = Self.center() else { return }
            let settings = await center.notificationSettings()
            switch settings.authorizationStatus {
            case .notDetermined:
                guard let granted = try? await center.requestAuthorization(options: [.alert]),
                      granted else { return }
            case .denied:
                return
            default:
                break
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.categoryIdentifier = Category.identifier(for: buttons)
            content.userInfo = [Key.session: sessionID, Key.request: requestID]
            // The sound already played on arrival (Needs you), and a second
            // one eight seconds later says nothing new.
            try? await center.add(UNNotificationRequest(identifier: ID.request(sessionID),
                                                       content: content, trigger: nil))
        }
    }

    /// Take a notification back, delivered or not yet shown.
    static func withdraw(_ identifier: String) {
        guard let center = center() else { return }
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
    }

    /// Answers a request from its notification: session id, request id, the
    /// decision. Set at launch by `AppDelegate`.
    @MainActor static var answerRequest: ((String, String, PermissionDecision) -> Void)?

    /// Opens the notch on the waiting card. Set at launch by `AppDelegate`.
    @MainActor static var openRequest: ((String) -> Void)?

    /// Identifiers, so a repeat of the same problem replaces rather than stacks.
    enum ID {
        /// The hold key is dead. Its own identifier: a distinct permission
        /// with a distinct pane.
        static let inputMonitoringMissing = "dictation.inputMonitoring"
        static let windowLayoutsNeedAccess = "windowLayouts.accessibility"
        /// A layout that did nothing, whatever the reason: the newest replaces
        /// the last, so a run of presses on a window that won't move is one.
        static let windowLayoutDidNothing = "windowLayouts.didNothing"
        /// A copy onto the shelf that failed after the drop box had gone.
        static let shelfDropFailed = "shelf.dropFailed"
        /// One per agent session: a second request running out in the same
        /// session replaces the first, and two agents each keep their own.
        static func requestTimedOut(_ sessionID: String) -> String { "agents.requestTimedOut.\(sessionID)" }
        /// A request waiting on its card: one per session, replaced by the
        /// next request there, and taken back when it leaves the card.
        static func request(_ sessionID: String) -> String { "agents.request.\(sessionID)" }
        /// One per call, so two calls' notes both stay in the list until read.
        static func notesReady(_ folder: String) -> String { "meetings.notesReady.\(folder)" }
        /// A call's locked part going tomorrow, or gone: one per call.
        static func callLock(_ folder: String) -> String { "meetings.callLock.\(folder)" }
        /// How a call's notes came out, when the notch couldn't say it.
        static func notesOutcome(_ folder: String) -> String { "meetings.notesOutcome.\(folder)" }
        /// Online notes that stopped being tried for a call.
        static func notesGaveUp(_ folder: String) -> String { "meetings.notesGaveUp.\(folder)" }
    }

    /// Opens the settings window at a pane. Set once, at launch, by
    /// `AppDelegate` — the router below has no way to reach the window
    /// controller otherwise, and a notification arriving before this is set is
    /// simply ignored rather than crashing on a force-unwrap.
    @MainActor static var openSettings: ((SettingsPane, SettingsAnchor?) -> Void)?

    /// Opens the notes window on a call, by its folder's name. Set at launch
    /// by `AppDelegate`, like `openSettings`.
    @MainActor static var openCall: ((String) -> Void)?
}

/// Makes a notification clickable.
///
/// **Without a delegate, clicking one does nothing at all** — macOS activates
/// the app and that is the end of it, which for an `LSUIElement` agent with no
/// windows means the notification visibly leads nowhere. Most notifications
/// this app posts are about something the user has to go and fix, so landing
/// them on the pane that fixes it is most of the value; telling somebody their
/// hold key is dead and then making them find the setting themselves is the
/// same failure one step later. The other kind says a call's notes are ready,
/// and lands on them.
///
/// `NSObject` and not `@MainActor`: the protocol is imported unisolated, so the
/// callbacks arrive off the main actor and hop explicitly.
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate {
    /// A click. `UNNotificationDefaultActionIdentifier` is the notification
    /// body itself — a dismiss must not open a window, which is why this is
    /// matched rather than assumed.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        // Read to a String before hopping: `UNNotificationResponse` is a
        // reference type and not Sendable, so it must not cross the boundary.
        let action = response.actionIdentifier
        let info = response.notification.request.content.userInfo
        // A waiting request's: its buttons answer it, a click or Open shows
        // its card. A dismiss does nothing — the card is still there.
        if let session = info[Notifications.Key.session] as? String,
           let request = info[Notifications.Key.request] as? String {
            await MainActor.run {
                switch action {
                case Notifications.Action.approve:
                    Notifications.answerRequest?(session, request, .allowOnce)
                case Notifications.Action.deny:
                    Notifications.answerRequest?(session, request, .deny)
                case Notifications.Action.open, UNNotificationDefaultActionIdentifier:
                    Notifications.openRequest?(session)
                default:
                    break
                }
            }
            return
        }
        guard action == UNNotificationDefaultActionIdentifier else { return }
        let raw = info[Notifications.Key.pane] as? String
        let anchor = info[Notifications.Key.anchor] as? String
        let call = info[Notifications.Key.call] as? String
        await MainActor.run {
            if let call {
                Notifications.openCall?(call)
            } else {
                Notifications.openSettings?(raw.flatMap(SettingsPane.init(rawValue:)) ?? .permissions,
                                            anchor.flatMap(SettingsAnchor.init(rawValue:)))
            }
        }
    }

    /// Show it even when Airlock is the active app.
    ///
    /// The default is to suppress notifications for a frontmost app, on the
    /// reasoning that you can already see it. That reasoning does not hold here:
    /// "frontmost" for this app means the settings window is open, which is a
    /// different surface from the notch the message would otherwise appear in —
    /// and the dictation failures these report happen while you are typing into
    /// something else entirely.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async
    -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
