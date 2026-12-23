import Foundation

/// The words for a licence server refusal, in the Mac's language.
///
/// `/activate` and `/refresh` refuse with an English sentence in `error`,
/// and every published build shows it as it comes. Since review PLAN-10 /
/// SRV-08 the server also sends a stable code as `reason` (the list is
/// `worker/src/refusals.js`), so this build can say the same thing in its own
/// words. A code this build doesn't know gives nil, and the caller shows the
/// server's sentence, which is what every build did before: a code added on
/// the server later never makes a refusal go blank.
public enum LicenceRefusal {
    /// This build's sentence for `reason`, or nil when there is no code or
    /// it is one this build doesn't know.
    public static func sentence(for reason: String?) -> String? {
        switch reason {
        case "not_a_key":
            return String(localized: "That does not look like a licence key.")
        case "update_app":
            return String(localized: "This copy of Airlock can't activate licence keys. Update Airlock from useairlock.app and paste your key again. If it still says this, write to hello@useairlock.app.")
        case "update_to_renew":
            return String(localized: "This licence key was set up without naming a Mac, so it can't be renewed. Update Airlock and paste your licence key again in Settings › Plans.")
        case "too_large":
            return String(localized: "That is far too long to be a licence key. Copy just the key from your purchase email.")
        case "bad_request":
            return String(localized: "Airlock couldn't read that request. Try again, and if it keeps happening, update Airlock.")
        case "too_many":
            return String(localized: "Too many attempts. Try again shortly.")
        case "server_error":
            return String(localized: "Something went wrong on our side. Your licence has not been changed.")
        case "unrecognised_token":
            return String(localized: "That licence couldn't be read. Paste your key again in Settings › Plans.")
        case "not_a_subscription":
            return String(localized: "This key was issued by hand, so there is no subscription to check.")
        case "not_found":
            return String(localized: "The licence server didn't know that request. Update Airlock and try again.")
        case "not_recognised":
            return String(localized: "That key was not recognised. Copy it again from your purchase email — and if you have only just bought Airlock, give it a minute.")
        case "other_store":
            return String(localized: "That key is a Lemon Squeezy licence, but not one for Airlock. Check you copied the key from the right purchase email.")
        case "no_subscription":
            return String(localized: "That key is not attached to an active subscription.")
        case "ended":
            return String(localized: "That subscription has ended. Subscribing again will send you a new key.")
        case "paused":
            return String(localized: "That subscription is paused. Resume it in your Lemon Squeezy account and Airlock will pick it up.")
        case "not_active":
            return String(localized: "That subscription is no longer active. Subscribing again will send you a new key.")
        case "another_mac":
            return String(localized: "That licence is already set up on another Mac. Write to hello@useairlock.app and we will move it across, or subscribe again for this one.")
        case "refunded":
            return String(localized: "That payment was refunded, so the subscription has ended. Subscribing again will send you a new key.")
        case "unpaid":
            return String(localized: "The payment didn't go through, so the subscription has ended. Update your card on your subscription page, or subscribe again.")
        case "move_by_hand":
            return String(localized: "Moving a licence isn't available right now. Write to hello@useairlock.app and we'll move it across.")
        case "move_limit":
            return String(localized: "This licence has already moved as often as it can by itself in the last 30 days. Write to hello@useairlock.app and we'll move it across.")
        case "moved_away":
            return String(localized: "This licence was moved to another Mac. To use it here again, paste your licence key in Settings › Plans and move it back.")
        case "moved_code":
            return String(localized: "This lifetime deal was moved to another Mac. To use it here again, paste your AppSumo code in Settings › Plans and move it back.")
        case "code_shape":
            return String(localized: "That doesn't look like an AppSumo code. It starts AIRLOCK- and has four groups of four.")
        case "code_update_app":
            return String(localized: "This copy of Airlock can't redeem codes. Update Airlock and try again.")
        case "code_unknown":
            return String(localized: "That code isn't one we know. Check it against the one AppSumo gave you.")
        case "code_refunded":
            return String(localized: "That code was refunded, so it no longer unlocks Airlock.")
        case "code_in_use":
            return String(localized: "That code is already in use on another Mac. Write to hello@useairlock.app to move it.")
        case "lifetime_refunded":
            return String(localized: "This lifetime deal was refunded.")
        default:
            return nil
        }
    }

    /// What to show for a refusal body: this build's words for its code,
    /// else the server's own sentence, else nil.
    public static func message(in payload: [String: String]) -> String? {
        sentence(for: payload["reason"]) ?? payload["error"]
    }

    /// Every code this build has words for. `LicenceRefusalTests` checks it
    /// against `refusals.js` wherever the worker's source is beside the app.
    public static let known: [String] = [
        "not_a_key", "update_app", "update_to_renew", "too_large", "bad_request",
        "too_many", "server_error", "unrecognised_token", "not_a_subscription",
        "not_found", "not_recognised", "other_store", "no_subscription", "ended",
        "paused", "not_active", "another_mac", "refunded", "unpaid", "move_by_hand", "move_limit",
        "moved_away", "moved_code", "code_shape", "code_update_app",
        "code_unknown", "code_refunded", "code_in_use", "lifetime_refunded",
    ]
}
