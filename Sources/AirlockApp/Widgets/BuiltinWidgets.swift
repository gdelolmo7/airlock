import SwiftUI

/// Git status for the checkouts agents are working in.
///
/// On the agents tab, not home: it is meaningless without a session, since the
/// whole premise is that the working directory is already known.
///
/// It follows the agents switch, and has to say so: on by default and on the
/// Agents tab, it used to count as something on that tab, so switching Coding
/// agents off left the tab in the strip with this card as its only reason.
@MainActor
struct RepositoryWidget: NotchWidget {
    let repository: RepositoryWidgetModel
    let agents: AgentsWidgetModel

    var id: String { "repository" }
    var displayName: String { String(localized: "Repository") }
    var tier: WidgetTier { .ambient }
    var isToggleable: Bool { true }
    var tab: NotchTab { .agents }
    var isEnabled: Bool {
        get { repository.isEnabled }
        nonmutating set { repository.isEnabled = newValue }
    }

    /// Only while the Agents tab is there for agents' own sake. A request
    /// waiting with agents off brings the tab up for that card alone.
    var isVisible: Bool { isEnabled && AgentsWidget.showsTabAtRest(agents) }

    func panelSection() -> AnyView? {
        guard isVisible, !repository.repositories.isEmpty else { return nil }
        return AnyView(RepositorySectionView().environment(repository))
    }
}

/// The agents widget — the product's flagship, and the ONLY interrupt tier on
/// the island.
///
/// It used to be non-toggleable, on the grounds that the product is not
/// optional. That held while the app was only an agent driver; it stopped being
/// true once the notch grew a clipboard, a shelf, dictation and a calendar,
/// which people want without ever having run a coding agent. For them the tab
/// was a permanently empty room.
///
/// The switch does not make the flagship something an agent user has to go and
/// find: the default is derived from whether agent hooks are actually installed
/// (`AgentsPresence`), so it is already on for anyone who wired one up.
@MainActor
struct AgentsWidget: NotchWidget {
    let model: AppModel
    let agents: AgentsWidgetModel

    var id: String { "agents" }
    var displayName: String { String(localized: "AI agents") }
    var tier: WidgetTier { .interrupt }
    var isToggleable: Bool { true }
    var tab: NotchTab { .agents }
    var isEnabled: Bool {
        get { agents.isEnabled }
        // Through `choose`, never a plain store: this write is the user stating
        // a preference, and that has to outrank later hook installs.
        nonmutating set { agents.choose(newValue) }
    }
    /// A gate is an agent blocked on an answer, so it shows even switched off.
    var demandsAttention: Bool { model.attentionCount > 0 }

    /// Nobody has been asked and no agent config names us.
    ///
    /// The derived default sends `isEnabled` false here, which used to take the
    /// whole tab with it — so the app hid the only screen that explains how to
    /// install the hooks from the only person who needed it. It stays visible
    /// until the user says no, and `.chosen(false)` is that no.
    ///
    /// Deliberately NOT routed through `AgentsPresence.showsAgents`: the compact
    /// island's session glyphs and the Claude usage figures keep following
    /// that, so a Mac with no agents gets a tab explaining itself rather than
    /// figures for a feature nobody asked for.
    var isUnconfigured: Bool { Self.isUnconfigured(agents) }

    static func isUnconfigured(_ agents: AgentsWidgetModel) -> Bool {
        agents.basis == .noHooksInstalled
    }

    /// Whether the Agents tab is in the top bar while nothing is waiting:
    /// switched on, or unconfigured. For Settings, which has no gates to
    /// count and advises on the width the panel rests at.
    static func showsTabAtRest(_ agents: AgentsWidgetModel) -> Bool {
        agents.isEnabled || isUnconfigured(agents)
    }

    func panelSection() -> AnyView? {
        guard isVisible else { return nil }
        return AnyView(AgentSessionsSectionView().environment(model).environment(agents))
    }
}

/// The system toggles: one row of round buttons across Home, under the music
/// (the owner's pick, 2026-12-17; they were two rows of three beside Sound).
/// Moved to half the panel in arrange mode, they wrap to two rows again
/// (`ControlRail`). Toggleable like everything else: a rail
/// of switches somebody never presses is exactly the clutter the widget
/// registry exists to let them remove.
@MainActor
struct SystemControlsWidget: NotchWidget {
    let controls: SystemControlsModel

    var id: String { "systemControls" }
    var displayName: String { String(localized: "System controls") }
    var tier: WidgetTier { .ambient }
    var isToggleable: Bool { true }
    var column: WidgetColumn { .full }
    var hasButtonRow: Bool { true }
    var isEnabled: Bool {
        get { WidgetToggle(key: "widget.systemControls.enabled", defaultValue: true).value }
        nonmutating set {
            WidgetToggle(key: "widget.systemControls.enabled", defaultValue: true).value = newValue
        }
    }

    /// Nil with every button switched off in arrange mode, as well as with
    /// the widget off. A card with an empty rail drew an empty box AND, being
    /// a section, kept the shortcut map from taking the column; arrange mode
    /// lists the switched-off buttons itself, so nothing is lost by going.
    func panelSection() -> AnyView? {
        guard isEnabled, !controls.shown.isEmpty else { return nil }
        return AnyView(SystemControlsSectionView().environment(controls))
    }
}

/// What the notch is listening for, shown while its column has nothing else.
///
/// A fallback rather than an empty state, because the two are not the same
/// thing: an empty state apologises for having nothing, and this has something
/// — the live bindings, which stay true forever. `isFallback` is what keeps it
/// from competing with a playing track for the same slot.
@MainActor
struct KeyMapWidget: NotchWidget {
    let dictation: DictationModel
    let clipboard: ClipboardWidgetModel
    let agents: AgentsWidgetModel
    let tray: TrayModel

    var id: String { "keymap" }
    /// Home, not Dashboard, and that is what keeps it a fallback in practice.
    /// On Dashboard (2026-10-01, briefly) it had nothing real beside it in a
    /// saved full-width column, so it drew a four-row cheat sheet over the top
    /// of the tab and the owner asked what it was. On Home the music and
    /// control cards are always there to yield to.
    var tab: NotchTab { .home }
    var displayName: String { String(localized: "Shortcut map") }
    var tier: WidgetTier { .ambient }
    var isToggleable: Bool { true }
    /// The column Home's cards are in, or it would find a side of its own
    /// empty and show under them every time.
    var column: WidgetColumn { .full }
    var isFallback: Bool { true }
    var isEnabled: Bool {
        get { WidgetToggle(key: "widget.keymap.enabled", defaultValue: true).value }
        nonmutating set { WidgetToggle(key: "widget.keymap.enabled", defaultValue: true).value = newValue }
    }

    func panelSection() -> AnyView? {
        guard isEnabled else { return nil }
        return AnyView(KeyMapSectionView()
            .environment(dictation)
            .environment(clipboard)
            .environment(agents)
            .environment(tray))
    }
}

@MainActor
struct MediaWidget: NotchWidget {
    let media: MediaWidgetModel

    var id: String { "media" }
    /// Full width, and FIRST. The banner is the tab's headline — cover art, a
    /// title at reading size and the transport all on one line — and it was
    /// sharing a column with the console, which squeezed it into a card too
    /// narrow to be any of those things.
    var column: WidgetColumn { .full }
    var displayName: String { String(localized: "Media (Spotify & Apple Music)") }
    var tier: WidgetTier { .ambient }
    var isToggleable: Bool { true }
    var isEnabled: Bool {
        get { media.isEnabled }
        nonmutating set { media.isEnabled = newValue }
    }

    func panelSection() -> AnyView? {
        // The card is always there while the widget is on. A quit player leaves
        // it DORMANT (see `MediaWidgetModel.dormant`), and with no recent track
        // it becomes the idle card, which opens a player (`IdlePlayerCard`).
        // Returning nil here made the tab reflow the moment the music stopped,
        // and a day later the card was simply gone, which read as Airlock
        // having lost it rather than as Spotify being closed.
        guard media.isEnabled else { return nil }
        return AnyView(MediaSectionView().environment(media))
    }
}

/// Output device, output level, and a level per app that is making sound.
///
/// Its own widget rather than a tail on the media card, because the two answer
/// different questions and were only ever together by accident of where output
/// switching was first bolted on. The accident had a cost: everything here was
/// gated on Spotify or Music being detected, so a browser playing a video — the
/// case where you most want to turn one app down — could show nothing at all.
///
/// **On by default**, because output switching was already reachable and taking
/// it away would be a regression for anyone who used it. Per-app levels inside
/// it are a separate switch and default OFF; they are the part that takes over
/// the audio path.
@MainActor
struct SoundWidget: NotchWidget {
    let sound: SoundWidgetModel
    let output: AudioOutputModel
    let appVolume: AppVolumeModel

    var id: String { "sound" }
    /// On Home, one line across it, under the system controls (the owner's
    /// pick, 2026-12-17). `WidgetArrangement.applyHomeRowsLayoutOnce` moves
    /// existing installs to it.
    var tab: NotchTab { .home }
    var column: WidgetColumn { .full }
    var displayName: String { String(localized: "Sound (output & per-app volume)") }
    var tier: WidgetTier { .ambient }
    var isToggleable: Bool { true }
    var isEnabled: Bool {
        get { sound.isEnabled }
        nonmutating set { sound.isEnabled = newValue }
    }

    func panelSection() -> AnyView? {
        guard isEnabled else { return nil }
        // Nothing to switch and nothing to turn down is a card with a border and
        // no contents. `SoundSectionView` makes the same check; this one keeps
        // an empty view out of the stack's spacing.
        // `slots`, so a card holding nothing but idle apps still draws — the
        // whole point of holding their places is that the card does not
        // restructure the moment an app goes quiet.
        // A named device counts as something: an HDMI output alone, with no
        // software volume and nothing playing, used to take the card with it,
        // and then nothing said where the sound was going.
        guard output.hasRow || !appVolume.slots.shown.isEmpty || output.currentDeviceName != nil
        else { return nil }
        return AnyView(SoundSectionView())
    }
}

@MainActor
struct CalendarWidget: NotchWidget {
    let calendar: CalendarWidgetModel
    /// Settings at the calendar list, for when every calendar is unticked.
    var onChooseCalendars: () -> Void = {}

    var id: String { "calendar" }
    var tab: NotchTab { .dashboard }
    var column: WidgetColumn { .leading }
    var displayName: String { String(localized: "Calendar") }
    var tier: WidgetTier { .glance }
    var isToggleable: Bool { true }
    var isEnabled: Bool {
        get { calendar.isEnabled }
        nonmutating set { calendar.isEnabled = newValue }
    }

    func panelSection() -> AnyView? {
        guard calendar.isEnabled else { return nil }
        // The section itself renders the grant CTA when access is missing.
        return AnyView(CalendarSectionView(onChooseCalendars: onChooseCalendars).environment(calendar))
    }
}

/// The days ahead, across the whole Dashboard above the events and This Mac
/// (the owner's pick, 2026-12-17; it was squeezed into the events' column).
///
/// A block of its own because the panel lays blocks out by column, and this
/// one spans both. It is still part of the calendar: it follows that switch,
/// has no row in Settings, and waits for the same permission.
@MainActor
struct WeekStripWidget: NotchWidget {
    let calendar: CalendarWidgetModel

    var id: String { "weekStrip" }
    var tab: NotchTab { .dashboard }
    var column: WidgetColumn { .full }
    var displayName: String { String(localized: "Week") }
    var tier: WidgetTier { .ambient }
    var isToggleable: Bool { false }
    var isEnabled: Bool {
        get { calendar.isEnabled }
        nonmutating set {}
    }

    /// Nothing to pick a day for until the events can be read; the calendar's
    /// own card asks for that.
    func panelSection() -> AnyView? {
        guard calendar.isEnabled, calendar.accessCard == nil else { return nil }
        return AnyView(WeekStripView().environment(calendar))
    }
}

/// The last few calls with notes, on a tab of their own: a way back to a
/// call's notes from the notch itself.
///
/// It follows call notes and has no switch of its own. While call notes are
/// switched off (`meetings.enabled`, on by default) it is not there at all: no Calls tab
/// (a tab with nothing on leaves the strip), no row in Settings (it is not
/// toggleable), and nothing in arrange mode (which lists only what is on).
@MainActor
struct CallsWidget: NotchWidget {
    let meetings: MeetingNotesModel

    var id: String { "calls" }
    /// Its own tab, not a card on the Dashboard: squeezed into a column
    /// beside the system rings the list looked cramped (the owner's call,
    /// 2026-10-08).
    var tab: NotchTab { .calls }
    /// The tab is the list's alone, so it has the panel's whole width.
    var column: WidgetColumn { .full }
    var displayName: String { String(localized: "Calls") }
    /// Never opens the notch: past calls are looked up, they never need you.
    var tier: WidgetTier { .ambient }
    var isToggleable: Bool { false }
    /// Call notes are switched on and off with their own setting, never from
    /// a widget switch, so the setter does nothing.
    var isEnabled: Bool {
        get { meetings.isEnabled }
        nonmutating set {}
    }

    func panelSection() -> AnyView? {
        guard meetings.isEnabled else { return nil }
        return AnyView(CallsSectionView(meetings: meetings))
    }
}

@MainActor
struct BatteryWidget: NotchWidget {
    let battery: BatteryWidgetModel

    var id: String { "battery" }
    var displayName: String { String(localized: "Battery") }
    var tier: WidgetTier { .ambient }
    var isToggleable: Bool { true }
    /// Right-hand gutter of the top bar, beside the camera housing — rendered
    /// by `NotchTopBar`, not as a panel section.
    var placement: WidgetPlacement { .gutter }
    var isEnabled: Bool {
        get { battery.isEnabled }
        nonmutating set { battery.isEnabled = newValue }
    }

    /// Nothing: a `.gutter` widget is drawn by `NotchTopBar`, which reads the
    /// model directly, and only `.stack` sections are ever requested. Returning
    /// a view here would be one that can never appear.
    func panelSection() -> AnyView? { nil }
}

@MainActor
struct SystemStatsWidget: NotchWidget {
    let system: SystemStatsWidgetModel

    var id: String { "system" }
    var tab: NotchTab { .dashboard }
    /// Beside the calendar.
    var column: WidgetColumn { .trailing }
    var displayName: String { String(localized: "System (CPU, GPU & Memory)") }
    var tier: WidgetTier { .ambient }
    var isToggleable: Bool { true }
    var isEnabled: Bool {
        get { system.isEnabled }
        nonmutating set { system.isEnabled = newValue }
    }

    func panelSection() -> AnyView? {
        // Not waiting for `stats`: the section draws its rings empty until
        // the first figures land, so switching it on doesn't jump the column
        // a few seconds later.
        guard system.isEnabled else { return nil }
        return AnyView(SystemStatsSectionView().environment(system))
    }
}

@MainActor
struct TrayWidget: NotchWidget {
    let tray: TrayModel

    var id: String { "tray" }
    var displayName: String { String(localized: "Shelf") }
    var tier: WidgetTier { .ambient }
    /// Its switch is the whole Shelf, tab and all: the tab has nothing else
    /// on it, so with this off the registry drops the tab (`visibleTabs`).
    /// The files stay on disk either way; see `TrayModel.isEnabled`.
    var isToggleable: Bool { true }
    var isEnabled: Bool {
        get { tray.isEnabled }
        nonmutating set { tray.isEnabled = newValue }
    }
    var tab: NotchTab { .tray }

    func panelSection() -> AnyView? {
        // Renders even when empty, because the drop target IS the empty state.
        guard isEnabled else { return nil }
        return AnyView(TraySectionView().environment(tray))
    }
}

@MainActor
struct ClipboardWidget: NotchWidget {
    let clipboard: ClipboardWidgetModel

    var id: String { "clipboard" }
    var displayName: String { String(localized: "Clipboard history") }
    var tier: WidgetTier { .ambient }
    /// Toggleable, unlike the tray: a clipboard manager records everything you
    /// copy, and someone who does not want that must be able to say so — the
    /// switch also stops the poller, so "off" costs nothing and stores nothing.
    var isToggleable: Bool { true }
    var isEnabled: Bool {
        get { clipboard.isEnabled }
        nonmutating set { clipboard.isEnabled = newValue }
    }
    var tab: NotchTab { .clipboard }
    var column: WidgetColumn { .full }

    func panelSection() -> AnyView? {
        guard clipboard.isEnabled else { return nil }
        // Renders empty too: "copy something and it lands here" is the tab's
        // only explanation of itself.
        return AnyView(ClipboardSectionView().environment(clipboard))
    }
}
