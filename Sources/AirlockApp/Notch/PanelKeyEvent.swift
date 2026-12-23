import AirlockCore
import AppKit
import Carbon.HIToolbox

/// A key pressed on the open panel, as the `PanelKeys` rules name it, or nil
/// for a key the panel has no rule for (it goes on untouched).
enum PanelKeyEvent {
    static func key(of event: NSEvent) -> PanelKeys.Key? {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        // `charactersIgnoringModifiers`: with ⌃ or ⇧ held the composed
        // character is not the digit or bracket on the key.
        let character = event.charactersIgnoringModifiers ?? ""
        switch Int(event.keyCode) {
        case kVK_Tab where flags == [.control]: return .nextTab
        case kVK_Tab where flags == [.control, .shift]: return .previousTab
        case kVK_ANSI_RightBracket where flags == [.command, .shift]: return .nextTab
        case kVK_ANSI_LeftBracket where flags == [.command, .shift]: return .previousTab
        case kVK_Escape where flags.isEmpty: return .escape
        case kVK_LeftArrow where flags.isEmpty: return .arrow(.left)
        case kVK_RightArrow where flags.isEmpty: return .arrow(.right)
        case kVK_UpArrow where flags.isEmpty: return .arrow(.up)
        case kVK_DownArrow where flags.isEmpty: return .arrow(.down)
        case kVK_Return where flags.isEmpty, kVK_ANSI_KeypadEnter where flags.isEmpty: return .returnKey
        case kVK_Delete where flags == [.command]: return .remove
        case kVK_ANSI_C where flags == [.command]: return .copy
        default: break
        }
        // ⌃1…⌃9, read from the key's digit so any keyboard layout's number
        // row works.
        if flags == [.control], let number = Int(character), (1...9).contains(number) {
            return .tabNumber(number)
        }
        return nil
    }
}
