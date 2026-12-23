import SwiftUI
import AirlockCore

/// Content for the DynamicNotchKit surface. The kit draws the black island
/// fused with the physical notch (or a floating capsule) — these views are
/// pure content on that surface, always dark by identity, like the iPhone
/// island. No self-drawn chrome, no adaptive materials.

// MARK: - Expanded

struct NotchExpandedView: View {
    var onCollapse: () -> Void
    /// A drag pinned the panel open; this releases the pin once the drag is
    /// resolved, so the panel goes back to collapsing when you move away.
    var onDragSettled: () -> Void
    var onOpenSettings: () -> Void
    let registry: WidgetRegistry
    @Environment(AppModel.self) private var model
    @Environment(NotchUIState.self) private var uiState
    @Environment(TrayModel.self) private var tray
    @Environment(NotchAppearanceModel.self) private var appearance
    @Environment(DictationModel.self) private var dictation
    @Environment(LicenseModel.self) private var license
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The tab stack as last laid out, which is what decides how much of it
    /// may be the part that gives way. See `yieldingRoom(in:)`.
    @State private var stackLayout = PanelStackLayout()
    /// 0 → 1 as a new tab's widgets fade up; rests at 1.
    @State private var tabArrival: Double = 1
    /// The height the panel is held at for the frame a new tab takes to
    /// arrive, then let go inside the Swap so the panel glides to the new
    /// tab's height. Nil — no hold — at rest. See the tab `onChange`.
    @State private var tabHold: CGFloat?
    /// The panel's height as last drawn on each tab: a hold starts from the
    /// tab being LEFT. Not simply the last height — the new tab's first
    /// layout is measured before the change handler runs, so "last" is
    /// already the new tab's.
    @State private var panelHeightOnTab: [NotchTab: CGFloat] = [:]

    private var notice: LicenseNotice { LicenseNotice.forIsland(license.entitlement) }

    var body: some View {
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            // Chrome flanking the camera housing, drawn IN the notch band.
            NotchTopBar(reservedWidth: reservedCentreWidth,
                        gutterWidth: gutterWidth,
                        tabs: registry.visibleTabs(),
                        onClear: model.sessions.isEmpty ? nil : { model.clearAllSessions() },
                        onCollapse: onCollapse,
                        onOpenSettings: onOpenSettings)
                // The bar is two gutters, the camera and its own 8 + 10 of
                // padding: 18pt wider than the panel. Left free it widened this
                // whole column, and the panel's frame centred the overflow, so
                // every card below sat 9pt left — 16pt from the left edge, 34
                // from the right (owner, 2026-10-15). Pinned to the panel, it
                // overflows its own frame instead, by the same 9pt a side, so
                // the bar stays exactly where it was drawn and the cards centre.
                .frame(width: appearance.panelWidth, height: bandHeight)

            // While the key is held the panel has exactly one job, so the
            // widgets step aside entirely rather than sitting underneath.
            // Dictation is not a widget — it belongs to a gesture happening in
            // another app — and competing with a calendar for attention is not
            // what you want while watching your own words appear.
            //
            // And through the collapse a hold's end causes, drawing what it
            // last showed — see `NotchUIState.holdDictationThroughCollapse`.
            if dictationOwnsPanel {
                // The same budget the widget stack gets, less the overlay's own
                // chrome — so a long dictation can fill the panel to the bottom
                // of the screen and then scroll, rather than stopping short.
                DictationOverlayView(maxTranscriptHeight: max(80, maxSectionHeight - 52),
                                     frozen: !dictation.showsIndicator)
                    .transition(.opacity)
            }

            // ABOVE the answer, and the only thing that goes there: a widget
            // holding something blocking. An agent is stopped until that card
            // is clicked, and it is drawn first because it is the one with a
            // deadline — anything that will not fit is clipped from the bottom,
            // and the bottom is where the answer is. See `PanelStackContent`.
            //
            // No ScrollView here on purpose. It would be greedy against a
            // budget it has no use for, and put a band of black between the
            // card and the answer; the set is bounded anyway — one widget, and
            // `AgentSessionsSectionView` caps itself at three rows.
            if stackContent == .attentionOnly {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(attentionSections, id: \.id) { section in
                        section.view
                    }
                    // The way back to the whole tab, when what opened the panel
                    // was the question. Under the cards, so it never sits
                    // between you and the one with a deadline.
                    if focusesQuestions || leavesQuestions {
                        ShowAllAgentsLink { uiState.askingYou = false }
                    }
                }
                // Only the sessions waiting on you, and each without its
                // preview lines: the card under the title says what is asked.
                .environment(\.showsOnlyWaitingSessions, true)
                .padding(.horizontal, 10)
                .transition(.opacity)
            }

            // First run takes the panel outright — the same way arrange mode
            // replaces the stack rather than overlaying it. A wizard drawn on
            // top of nine widgets is a wizard competing with the thing it is
            // trying to explain, and the height budget does not stretch to
            // both.
            //
            // Deliberately BELOW the attention block above: a gate has a
            // deadline and an agent stopped behind it, which outranks setup.
            // In practice the two rarely meet — the hooks that produce gates
            // are what this step is installing — but "rarely" is not a reason
            // to hide the one card with an agent waiting on it.
            // Also while it is leaving, and then no longer clickable: setup
            // is over, and its buttons would act on a finished wizard. See
            // `NotchUIState.onboardingLeaving`.
            if let onboarding = uiState.onboarding ?? uiState.onboardingLeaving {
                PanelOnboardingView(maxContentHeight: maxSectionHeight, tabs: registry.visibleTabs())
                    .environment(onboarding)
                    .allowsHitTesting(uiState.onboarding != nil)
                    .transition(.opacity)
            }

            // A new version's card takes the panel the same way, once, and
            // yields to setup and to a gate for the same reasons.
            // Also while it is leaving: what shrinks away is the card, not
            // Home. See `NotchUIState.whatsNewLeaving`.
            if let card = uiState.whatsNew ?? uiState.whatsNewLeaving,
               uiState.onboarding == nil, uiState.onboardingLeaving == nil {
                WhatsNewCard(card: card, onDismiss: uiState.dismissWhatsNew)
                    .transition(.opacity)
            }

            // The question after an unexpected quit, the same way, and after
            // both of the above: the controller only puts it while neither has
            // the panel, so this is a guard against a race, not a queue.
            // Unclickable while leaving, so a late click cannot answer twice.
            if uiState.crashQuestion || uiState.crashQuestionLeaving,
               uiState.onboarding == nil, uiState.onboardingLeaving == nil,
               uiState.whatsNew == nil, uiState.whatsNewLeaving == nil {
                CrashQuestionCard(onAnswer: uiState.answerCrashQuestion)
                    .allowsHitTesting(uiState.crashQuestion)
                    .transition(.opacity)
            }

            // The usage-counts question, the same way. The controller puts it
            // only on a free panel, or in place of the new version's card
            // after "Got it".
            if uiState.usageQuestion || uiState.usageQuestionLeaving,
               uiState.onboarding == nil, uiState.onboardingLeaving == nil,
               uiState.whatsNew == nil, uiState.whatsNewLeaving == nil,
               !uiState.crashQuestion, !uiState.crashQuestionLeaving {
                UsageQuestionCard(onAnswer: uiState.answerUsageQuestion)
                    .allowsHitTesting(uiState.usageQuestion)
                    .transition(.opacity)
            }

            // The selected tab's widgets, in registry order. Scrolls past a cap
            // so a busy day can never grow the panel past the screen — found
            // live: with four sessions plus every widget, the top rows were
            // pushed off-screen entirely.
            //
            // Dropped ENTIRELY while something else owns the panel, not merely
            // emptied. A ScrollView is greedy vertically, so an empty one still
            // claims the whole `maxSectionHeight`. Dictation drops it since
            // 2026-10-01; it used to keep an emptied region so the height held
            // still, which made a two-second hold the biggest dark panel the
            // app drew. What comes back when a gate arrives is the block above,
            // not this — `PanelStackContent` owns that rule.
            if stackContent == .tab {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 8) {
                    // Everything below is suppressed while listening — see the
                    // overlay above. Hiding the contents rather than the
                    // ScrollView keeps the panel's layout identity stable, so
                    // the transition is a fade rather than a resize.
                    if dictation.showsIndicator { EmptyView() } else {
                    // Above the widgets, never instead of them — and `.none`
                    // for every state except a subscription that is genuinely
                    // overdue.
                    LicenseNoticeBanner(notice: notice)
                    // Call notes: the ask, the running notes, "Notes ready".
                    // Nothing at all unless the hidden switch is on and a call
                    // is or was just on.
                    MeetingNotesBanner(meetings: model.meetings)

                    // The three cards arrive with Swap rather than in one
                    // frame, so what is below moves down instead of jumping
                    // under the pointer (motion item 12). Not indented, to
                    // keep the cards' own lines as they were.
                    Group {
                    // Once, after a trial or a plan ends: what changed, above
                    // the widgets, which keep working. It took the place of the
                    // screen that used to lock the panel here.
                    if let card = license.freeCard {
                        MovedToFreeCard(card: card,
                                        onSeePro: { license.showPlans(from: "free_card") },
                                        onGotIt: { withAnimation(Motion.close.animation(reduceMotion: reduceMotion)) { license.dismissFreeCard() } })
                            .transition(.opacity)
                    }
                    // Once, after paying for a bigger plan: what unlocked.
                    // It waits here rather than opening the notch.
                    if let card = license.welcomeCard {
                        WelcomeCardSlot(card: card, meetings: model.meetings,
                                        plan: license.entitlement.snapshot,
                                        onGotIt: { withAnimation(Motion.close.animation(reduceMotion: reduceMotion)) { license.dismissWelcome() } })
                            .transition(.opacity)
                    }
                    // Free's reminder, at most one a day, only while the panel
                    // is open, and never beside the two cards above.
                    if let reminder = license.reminders.card, license.freeCard == nil, license.welcomeCard == nil {
                        UpgradeReminderCard(reminder: reminder,
                                            onSeePro: { license.reminders.seePro() },
                                            onNotNow: { withAnimation(Motion.close.animation(reduceMotion: reduceMotion)) { license.reminders.notNow() } })
                            .transition(.opacity)
                            // Counted once drawn, not when picked: a panel
                            // opened for dictation or an answer never draws it.
                            .onAppear { license.reminders.cardAppeared() }
                    }
                    }
                    .animation(Motion.swap.animation(reduceMotion: reduceMotion),
                               value: [license.freeCard != nil, license.welcomeCard != nil,
                                       license.reminders.card != nil])

                    if uiState.isArranging {
                        // REPLACES the stack rather than overlaying it. The
                        // rows being dragged are stand-ins for the blocks, and
                        // showing both would put two of everything on screen
                        // while one of them silently ignores the pointer.
                        ArrangeModeView(registry: registry, tab: uiState.selectedTab,
                                        onOpenSettings: onOpenSettings)
                            .transition(.opacity)
                    } else {
                    // Full width FIRST — the rail and the media banner are
                    // chrome for the whole tab, not one side of it, and the
                    // levels card reads under them rather than beside them.
                    // They used to sit below the columns, which put a row of
                    // system toggles under the thing they apply to.
                    ForEach(fullWidthSections, id: \.id) { section in
                        section.view
                    }

                    // Paired columns — media beside calendar rather than
                    // stacked, which is what the extra width bought us.
                    if !leadingSections.isEmpty || !trailingSections.isEmpty {
                        // The same gap as between cards above and below each
                        // other. It was 25, the 12 + hairline + 12 of a line that
                        // has since gone, and beside the 8pt everywhere else it
                        // read as a mistake (owner, 2026-10-15).
                        HStack(alignment: .top, spacing: PanelStackMetrics.columnGap) {
                            // An empty column claims nothing. Holding its half
                            // open kept the survivor from moving, but the cost
                            // was a blank half-panel whenever the music stopped
                            // — and dead space reads as broken where a reflow
                            // only reads as responsive.
                            if !leadingSections.isEmpty { column(leadingSections, in: .leading) }
                            // No rule between them.
                            //
                            // It was a `Rectangle().frame(width: 1)` with no
                            // height, so it took the HStack's — which is the
                            // TALLER column. Every card here already carries its
                            // own `Theme.rowStroke`, so the line was redundant
                            // whenever the columns matched and wrong whenever
                            // they did not: once the levels card learned to
                            // collapse to ~62pt beside a ~230pt calendar, it
                            // bordered about 170pt of nothing.
                            //
                            // Matching it to the SHORTER column needs both
                            // heights. They are measured now, for the room the
                            // System list is offered (`PanelStackLayout`), but a
                            // hairline is still not worth drawing where two
                            // strokes and a gap already do its work.
                            if !trailingSections.isEmpty { column(trailingSections, in: .trailing) }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }

                    // A tab with nothing in it left a blank panel and no way
                    // out — the settings that fix it are behind a gear most
                    // people won't connect to the emptiness in front of them.
                    if leadingSections.isEmpty, trailingSections.isEmpty, fullWidthSections.isEmpty {
                        EmptyTabView(anyEnabled: registry.hasEnabledWidgets(tab: uiState.selectedTab),
                                     onOpenSettings: onOpenSettings)
                    }
                    } // end: arranging replaces the stack
                    } // end: suppressed while listening
                }
                .padding(.horizontal, 10)
                // A new tab's widgets fade up into place rather than replacing
                // the last tab's in one frame (owner, 2026-10-04). Opacity and
                // a 4pt offset only, both render-time: nothing here changes
                // the stack's measured height. The panel's height glides on
                // its own, through the tab hold below (card C4).
                //
                // A @State that RESTS at 1, never a keyframeAnimator: build
                // 627 used one, and on the real notch the stack went black on
                // every tab change — its clock evidently never ran in this
                // panel, so the stack sat on its first keyframe, 0. Here the
                // model value is 1 the moment the change lands, so the worst a
                // stalled animation can do is skip the fade.
                //
                // A Swap (`Motion`): the frame glides to the new height, the
                // content rises 4pt into place. Under Reduce Motion it is the calm version — the
                // fade alone, nothing moving.
                .opacity(tabArrival)
                .offset(y: reduceMotion ? 0 : (1 - tabArrival) * Motion.swapLift)
                .onChange(of: uiState.selectedTab) { left, _ in
                    var instant = Transaction()
                    instant.disablesAnimations = true
                    // The panel GLIDES to the new tab's height (card C4): held
                    // where it was for the first frame, then let go inside the
                    // Swap below, so the release is what animates. Measured
                    // before this, the height snapped in one frame — 408pt to
                    // 176pt between two pictures. The content does not cross-
                    // fade, so no frame shows the old tab: the new one is
                    // drawn at once at opacity 0, inside the held height.
                    // Calm under Reduce Motion: no hold, the fade alone.
                    withTransaction(instant) {
                        tabArrival = 0
                        if !reduceMotion { tabHold = panelHeightOnTab[left] }
                    }
                    HoverTrace.note("tab → \(uiState.selectedTab)")
                    // Started a frame later, so it starts AFTER the new tab's
                    // first draw. Started at once, a heavy tab (the clipboard's
                    // two hundred rows) spent the first part of the fade being
                    // built, so each tab seemed to fade at its own speed
                    // (owner, 2026-10-04). A main-actor task cannot resume
                    // while that draw is still running, so the 16ms is a floor.
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 16_000_000)
                        withAnimation(Motion.swap.animation(reduceMotion: reduceMotion)) {
                            tabArrival = 1
                            tabHold = nil
                        }
                    }
                }
                // The full-width band's room; each column sets its own.
                .environment(\.yieldingContentRoom, yieldingRoom(in: .fullWidth))
                .background {
                    GeometryReader { geo in
                        Color.clear.preference(key: PanelStackLayoutKey.self,
                                               value: .stack(geo.size.height, tab: uiState.selectedTab.rawValue))
                    }
                }
                .onPreferenceChange(PanelStackLayoutKey.self) { layout in stackLayout = layout }
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .ticksAtScrollEnds()
            .frame(maxHeight: maxSectionHeight)
            }

            // AI-first quick prompt — on the agents tab, where a prompt belongs.
            // Not while dictating: it is a text field you cannot reach without
            // letting go of the key, and it would take height from the
            // transcript that is the only thing you are looking at.
            if uiState.selectedTab == .agents, !dictationOwnsPanel, !panelIsTaken,
               stackContent != .attentionOnly {
                QuickPromptBar().environment(model)
            }

        }
        // Cancel the kit's top safeAreaInset so we draw from the physical screen
        // top and own the notch band ourselves — that band is where the gutters
        // live. Without this the top bar lands BELOW the housing and the whole
        // point is lost. The inset is exactly `foreignTopInset`, so this nets to
        // zero rather than being a fudge.
        .padding(.top, -metrics.foreignTopInset)
        .padding(.bottom, Self.bottomPadding)
        .frame(width: appearance.panelWidth)
        // How far the content overran the backstop below, for `FrameWatch`:
        // a stack reports its children's height even when it was offered
        // less, so measured HERE it is the height the backstop then cuts.
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { height in
            uiState.panelOverflow = max(0, height - maxPanelHeight)
        }
        // The tab hold, on the whole panel rather than the stack: the agents
        // tab's prompt bar comes and goes with the tab too, and held only
        // below it the panel still jumped by the bar's height. The stack's
        // scroll view takes up whatever the hold leaves over or short.
        .frame(height: tabHold, alignment: .top)
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { height in
            // Only at rest: a held height belongs to the tab being left.
            if tabHold == nil { panelHeightOnTab[uiState.selectedTab] = height }
        }
        // What a control says when the pointer rests on it, drawn in the
        // panel: macOS shows no tooltips here while another app is in front
        // (review WID-03, `notchHint`). Over the whole panel, so a hint is
        // never cut by the scroll view it comes from; never up into the band
        // beside the camera, which starts `foreignTopInset` above this frame.
        .notchHintHost(topInset: max(0, bandHeight - metrics.foreignTopInset))
        // Over-drawn past our own bounds to cover the kit's opaque black, which
        // is not configurable and would otherwise be the only thing the glass
        // had to blur. Clipped by the kit's NotchShape mask, so it can't escape.
        .background { appearance.shownSurface.background.padding(-70) }
        // Flips the whole palette for light glass — Theme resolves against the
        // effective appearance.
        .environment(\.colorScheme, appearance.shownSurface.colorScheme)
        // Backstop. The section cap below is what normally binds; this catches
        // chrome that outgrew its budget.
        .frame(maxHeight: maxPanelHeight, alignment: .top)
        // LOAD-BEARING, and paired with `Theme.textScale`. Views cannot observe
        // a static, so without this the text-size slider moves nothing at all —
        // and, worse than nothing, a parent re-render for some unrelated reason
        // would rebuild section headers with the new scale while SwiftUI skipped
        // unchanged rows, giving a panel that is half-scaled and reads as
        // "mostly working". Re-identifying the whole subtree is what makes the
        // setting take effect atomically. See `Theme.textScale`. The EFFECTIVE
        // scale, which moves with the Mac's own Text size as well as the slider.
        .id(appearance.effectiveTextScale)
        // The whole panel takes a drop, not just the tray tab's tiles: by the
        // time you're mid-drag the panel has only just appeared under your
        // cursor, and aiming at a grid that wasn't there a moment ago is a poor
        // ask. Anywhere lands, and we switch to the tray so you see where it went.
        //
        // And it takes exactly what the cutout takes — one list, one classifier,
        // one answer. See `TrayPanelDropTarget`. None at all with the Shelf
        // switched off, the same as the cutout.
        .onDrop(of: tray.isEnabled ? TrayPanelDropTarget.contentTypes : [],
                delegate: TrayPanelDropTarget(tray: tray, uiState: uiState,
                                              onSettled: onDragSettled))
        // A Swap: a session arriving or leaving is the list making room, and
        // a list that teleports loses which row moved. No overshoot — inside
        // a height-capped panel that would be genuine vertical travel — and
        // the calm fade under Reduce Motion.
        .animation(Motion.swap.animation(reduceMotion: reduceMotion),
                   value: model.sessions)
    }

    // MARK: - Sections

    /// How much of the tab there is room for right now. A resolved value
    /// because of the gate case — see `PanelStackContent`.
    private var stackContent: PanelStackContent {
        PanelStackContent.resolve(dictating: dictationOwnsPanel,
                                  demandsAttention: registry.demandsAttention,
                                  onboarding: panelIsTaken,
                                  askingYou: focusesQuestions,
                                  questionsLeaving: leavesQuestions)
    }

    /// Dictation's surface is on screen: a hold, its notice or card, or the
    /// collapse one of those just caused. Setup arriving takes the panel
    /// straight back. Read wherever the stack used to read `showsIndicator`,
    /// so nothing mounts under the shrinking surface.
    private var dictationOwnsPanel: Bool {
        dictation.showsIndicator
            || (uiState.holdDictationThroughCollapse && !panelIsTaken)
    }

    /// The panel is open on the Agents tab because an agent is asking. Read by
    /// the stack rule, by the prompt bar, and by the "Show all" link.
    private var focusesQuestions: Bool {
        uiState.askingYou && uiState.selectedTab == .agents
    }

    /// The panel opened for a question is shrinking away from it, answered or
    /// not (`NotchUIState.questionsLeaving`).
    private var leavesQuestions: Bool {
        uiState.questionsLeaving && uiState.selectedTab == .agents
    }

    /// Setup, a new version's card or a one-time question owns the panel
    /// (`NotchUIState.panelIsTaken`).
    private var panelIsTaken: Bool { uiState.panelIsTaken }

    private var leadingSections: [(id: String, view: AnyView)] {
        registry.sections(stackContent, in: .stack, tab: uiState.selectedTab, column: .leading)
    }

    private var trailingSections: [(id: String, view: AnyView)] {
        registry.sections(stackContent, in: .stack, tab: uiState.selectedTab, column: .trailing)
    }

    private var fullWidthSections: [(id: String, view: AnyView)] {
        registry.sections(stackContent, in: .stack, tab: uiState.selectedTab, column: .full)
    }

    /// Every column's blocking sections, in one column.
    ///
    /// Pairing two side by side is a layout for a full tab. What is left here is
    /// a card that has to be read and clicked, so it gets the width — and the
    /// concatenation means a future blocking widget in either column is drawn
    /// rather than quietly dropped for sitting on the wrong side.
    private var attentionSections: [(id: String, view: AnyView)] {
        [WidgetColumn.leading, .trailing, .full].flatMap {
            registry.sections(.attentionOnly, in: .stack, tab: uiState.selectedTab, column: $0)
        }
    }

    /// Fills whatever width it is given, so a lone column spans the panel.
    ///
    /// Measured, and handed its own room for the content that gives way: a
    /// column's rows cost nothing while the other column is the taller one,
    /// which the stack-wide figure cannot know. See `PanelStackLayout`.
    private func column(_ sections: [(id: String, view: AnyView)],
                        in side: PanelStackLayout.Region) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(sections, id: \.id) { section in
                section.view
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .environment(\.yieldingContentRoom, yieldingRoom(in: side))
        .environment(\.fillsPairedRow, fillsPairedRow(sections))
        .background {
            GeometryReader { geo in
                Color.clear.preference(key: PanelStackLayoutKey.self,
                                       value: .column(side, height: geo.size.height))
            }
        }
        .transformPreference(PanelStackLayoutKey.self) { layout in layout.claimYielding(for: side) }
    }

    /// A lone card beside another column on Home fills the row, so the two
    /// end level (the owner's call, 2026-10-01). Only where a person has put
    /// cards side by side in arrange mode: Home's own layout is full rows.
    ///
    /// **Home only, on purpose.** A filled column reports the row's height to
    /// `PanelStackLayout`, and beside the System card's list — whose room is
    /// worked out from the other column's height — that would feed back into
    /// itself. System lives on the Dashboard, and a widget's tab is fixed in
    /// code, so on Home the loop cannot form.
    private func fillsPairedRow(_ sections: [(id: String, view: AnyView)]) -> Bool {
        uiState.selectedTab == .home && sections.count == 1
            && !leadingSections.isEmpty && !trailingSections.isEmpty
    }

    // MARK: - Geometry
    //
    // Every number below comes from `NotchMetrics` or a named chrome constant.
    // Nothing here reads `safeAreaInsets.top` — see `NotchMetrics` for why that
    // reading is not the notch height.

    /// `islandMetrics`, not `notchMetrics`: on a monitor the kit draws around a
    /// stand-in cutout and adds ITS height above us, so that is what the top
    /// padding has to cancel. On the notch the two are the same value.
    private var metrics: NotchMetrics { NotchScreen.notched.islandMetrics }

    /// The band the camera housing sits in. The top bar occupies exactly this,
    /// so its gutters are level with the housing rather than below it.
    private var bandHeight: CGFloat { max(metrics.notchHeight, Self.minBandHeight) }

    /// Space held clear for the housing. `notchWidth` is the measured cutout;
    /// tightening trades safety margin for gutter width. Too tight and the
    /// gutters' inner edges disappear behind the camera.
    private var reservedCentreWidth: CGFloat { appearance.reservedCentreWidth }

    private var gutterWidth: CGFloat { appearance.gutterWidth }

    /// We cancel the host's top inset and draw from the screen top, so the
    /// budget is the whole host panel less what it reserves beneath us.
    private var maxPanelHeight: CGFloat {
        metrics.fullBleedContentBudget(hostBottomInset: NotchHost.bottomInset, margin: NotchHost.safetyMargin)
    }

    /// Fixed chrome above and below the scroll region, inside `maxPanelHeight`.
    ///
    /// Tab-aware because the quick prompt only renders on the agents tab.
    /// Reserving it everywhere cost Home and Tray 38pt of scroll region — the
    /// bar's height plus the VStack gap that also isn't there — for a row that
    /// was never going to be drawn.
    private var chromeHeight: CGFloat {
        let showsPrompt = uiState.selectedTab == .agents
        // One gap under the top bar, one over the prompt bar, and one more when
        // a blocking card is sharing the region with an answer.
        let gaps = 1 + (showsPrompt ? 1 : 0) + (stackContent == .attentionOnly ? 1 : 0)
        return bandHeight
            // Scaled, because the quick-prompt bar is a TEXT FIELD and grows
            // with the setting while this constant would not. Under-reporting
            // chrome does not overflow gracefully: `maxSectionHeight` is what
            // makes the widget region scroll, so too large a region pushes the
            // prompt bar past the bottom of the panel, where the outer
            // `maxPanelHeight` frame CLIPS it rather than scrolling it. The
            // symptom is a text field cut in half at the screen edge, on the
            // agents tab only, at large scales only.
            + (showsPrompt ? Self.quickPromptHeight * Theme.textScale : 0)
            + (CGFloat(gaps) * Self.rowSpacing)
            + Self.bottomPadding
    }

    /// What's left for sessions and widgets. This is the cap that normally
    /// binds, and the one that makes the region scroll instead of overflow.
    private var maxSectionHeight: CGFloat { max(120, maxPanelHeight - chromeHeight) }

    /// How tall the content that gives way may grow where it sits — today, the
    /// System section's list of apps, which shows fewer rows rather than push
    /// the rest of the tab out of view. The arithmetic, and why it never counts
    /// the list against itself, is `PanelStackLayout`'s.
    private func yieldingRoom(in region: PanelStackLayout.Region) -> CGFloat {
        stackLayout.yieldingRoom(in: region, budget: maxSectionHeight, tab: uiState.selectedTab.rawValue)
    }

    private static let rowSpacing: CGFloat = 8
    /// With the kit's 15pt inset, 25pt under the last card: the same as the
    /// sides. It was 6, which left the bottom 4pt tighter than either edge.
    private static let bottomPadding: CGFloat = 10
    private static let quickPromptHeight: CGFloat = 30
    /// Notch-less displays still need a usable bar.
    private static let minBandHeight: CGFloat = 26

}

/// The tab stack's spacing, for the views and pictures that copy its layout.
enum PanelStackMetrics {
    /// Between two paired columns: the stack's own row spacing, so a card has
    /// the same air beside it as above and below it.
    static let columnGap: CGFloat = 8
}

// MARK: - Room for the content that gives way

/// The tab stack's layout, measured inside the scroll view: the stack, each
/// column, and the content that gives way, each reported by the view that can
/// see it and merged on the way up (`PanelStackLayout.merge`).
struct PanelStackLayoutKey: PreferenceKey {
    static let defaultValue = PanelStackLayout()
    static func reduce(value: inout PanelStackLayout, nextValue: () -> PanelStackLayout) {
        value.merge(nextValue())
    }
}

extension EnvironmentValues {
    /// How tall the content that gives way may be where it sits — see
    /// `PanelStackLayout.yieldingRoom`. Unbounded outside the panel, which is
    /// where a snapshot draws.
    @Entry var yieldingContentRoom: CGFloat = .infinity
    /// The card is alone in its column beside another one on Home, and should
    /// fill the row's height so the two cards end level (`HomeCardBackground`).
    @Entry var fillsPairedRow = false
    /// The panel opened for what is waiting on you (`PanelStackContent
    /// .attentionOnly`): the session list keeps only the sessions asking, and
    /// their cards drop the preview lines.
    @Entry var showsOnlyWaitingSessions = false
}

extension View {
    /// Reports this view as content that gives way when the panel's stack runs
    /// short of room, so the room it is offered never counts it.
    func reportsYieldingHeight() -> some View {
        background {
            GeometryReader { geo in
                Color.clear.preference(key: PanelStackLayoutKey.self, value: .yielding(geo.size.height))
            }
        }
    }
}

/// The agents widget's panel block: Claude's usage figures, then the session
/// list (attention-sorted, capped so the island never becomes a column) or the
/// empty-state hint.
struct AgentSessionsSectionView: View {
    @Environment(AppModel.self) private var model
    @Environment(AgentsWidgetModel.self) private var agents
    @Environment(\.showsOnlyWaitingSessions) private var onlyWaiting

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // First, and one thin line while something waits on you: the top
            // of this tab is a gate's place, and anything tall over one pushes
            // it towards the bottom, which is where the panel clips (the
            // owner's call, 2026-12-17; the figures used to go). Inset to line
            // up with what is written inside the cards.
            if agents.wantsUsage() {
                if model.usageAccounts.isEmpty {
                    UsageLineView(usage: model.usage)
                        .padding(.horizontal, 12)
                } else {
                    UsageBarsView(accounts: model.usageAccounts,
                                  isThin: onlyWaiting || model.attentionCount > 0)
                }
            }
            // Under the figures it is about: they freeze when another tool
            // takes the link, and this is the only place that says why.
            if agents.usageStopped {
                ProblemCard(icon: "gauge.with.dots.needle.33percent",
                            sentence: UsageReadout.stoppedSentence,
                            tone: .needs,
                            button: UsageReadout.restoreButton,
                            action: { agents.restoreUsage() })
            }
            // Over the list and the empty card alike: with the link down no
            // new session will show, and "connected, nothing running" under
            // it would be the calm lie this card exists to stop.
            if model.agentLinkDown {
                ProblemCard(sentence: AgentLink.downSentence, tone: .stopped,
                            button: AgentLink.tryAgain,
                            action: { model.retryAgentLink() })
            }
            if model.sessions.isEmpty {
                AgentsEmptyState(connection: agents.connection,
                                 onStart: { model.startClaudeSession() })
            } else {
                AgentSessionsList(sessions: model.sessions)
            }
        }
        // A conflict is fixed by hand, in a file, while the app runs — and
        // another tool takes the usage link the same way.
        .onAppear {
            agents.refreshConnection()
            model.askForUsageIfDue(force: true)
        }
    }
}

/// The Agents tab with no sessions, which is three different situations and
/// used to be drawn as one ("No agents running", over a setup that could never
/// show a session as readily as over a healthy one):
///
/// - nothing connected — the connect card, whether the tab is here because
///   nobody has been asked yet or because Developer mode was switched on;
/// - an agent whose settings file Airlock won't touch — said, with the file;
/// - connected, and nothing running — which agents are connected, and a way
///   to start one.
///
/// Values in (`AgentsConnection`), so the state gallery draws each one.
struct AgentsEmptyState: View {
    let connection: AgentsConnection
    var onStart: () -> Void = {}
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let trouble = model.terminalTrouble {
                TerminalTroubleCard(trouble: trouble)
            }
            ForEach(connection.blocked, id: \.name) { link in
                ProblemCard(icon: "exclamationmark.triangle",
                            sentence: AgentsConnection.blockedSentence(link),
                            tone: .needs,
                            button: Self.showFile,
                            action: { Self.reveal(link.settingsPath) })
            }
            if connection.isNothingConnected {
                AgentsUnwiredCard()
            } else if !connection.connected.isEmpty {
                AgentsEmptyCard(line: connection.emptyLine, onStart: onStart)
            }
        }
    }

    static let showFile = String(localized: "Show the file")

    /// Finder, with the file selected — the fix is an edit somebody makes
    /// themselves, and Airlock does not edit lines it did not write.
    private static func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}

/// The sessions themselves — values in, so a snapshot draws exactly this.
///
/// The sessions are an inbox (`AgentInboxView`): who needs you first, a line
/// each for the rest.
struct AgentSessionsList: View {
    let sessions: [AgentSession]
    @Environment(AppModel.self) private var model
    @Environment(\.showsOnlyWaitingSessions) private var onlyWaiting

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let trouble = model.terminalTrouble {
                TerminalTroubleCard(trouble: trouble)
            }
            AgentInboxView(sessions: sessions)

            // BELOW the sessions, never above. It is an offer about work
            // already finished, and putting it over a session that is waiting
            // would give a convenience the position that belongs to a gate.
            if !onlyWaiting, let suggestion = model.ruleSuggestion {
                RuleSuggestionCard(
                    suggestion: suggestion,
                    onAccept: { candidate, projectOnly in
                        model.acceptSuggestion(suggestion, candidate: candidate,
                                               projectOnly: projectOnly)
                    },
                    onDecline: { model.declineSuggestion(suggestion) })
            }
        }
    }
}

/// Under the waiting cards when an agent opened the panel to ask: the way to
/// the whole Agents tab, which the question view leaves out on purpose.
struct ShowAllAgentsLink: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text("Show all agents")
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
            }
            .font(Theme.chrome(10.5, .semibold))
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .clickable()
        .accessibilityHint("Shows every session, the branch and the prompt bar")
    }
}

/// Connected and nothing is running: which agents are connected, and a way to
/// start one. The green cloud is what tells it apart from the connect card
/// at a glance — the two used to share a sparkle and a sentence. It took the
/// place of a green check, and kept its colour for that reason: content, not
/// waiting, because nothing here is waiting on anyone.
struct AgentsEmptyCard: View {
    /// `AgentsConnection.emptyLine`: which agents, said.
    let line: String
    var onStart: () -> Void = {}

    var body: some View {
        HStack(spacing: 12) {
            BloubView(expression: .happy, motion: .breathing, tint: BloubTint.done.color)
                .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 3) {
                Text("No agents running")
                    .font(Theme.chrome(13, .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text(line)
                    .font(Theme.chrome(11.5))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button(action: onStart) {
                HStack(spacing: 5) {
                    Image(systemName: "plus")
                        .font(.system(size: 9.5, weight: .bold))
                    Text("New Claude session")
                        .font(Theme.chrome(11.5, .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(Capsule().fill(Theme.running))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .clickable()
            .fixedSize()
            .notchHint("Opens a new terminal with Claude Code running in it.")
        }
        .modifier(HomeCardBackground())
    }
}

/// The Agents tab on a Mac where no coding agent is connected (no hooks).
///
/// This tab exists at all only because of `AgentsWidget.isUnconfigured` — the
/// deliberate exception to "a tab whose widgets are all off leaves the strip".
/// The footnote is part of the design, not decoration: a surface that appears
/// without being asked for has to say how to make it go away.
struct AgentsUnwiredCard: View {
    @Environment(AgentsWidgetModel.self) private var agents

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.needs)

                VStack(alignment: .leading, spacing: 3) {
                    Text("No coding agent is connected yet")
                        .font(Theme.chrome(12.5, .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(explanation)
                        .font(Theme.chrome(11.5))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                Button { agents.installHooks() } label: {
                    Text(connectLabel)
                        .font(Theme.chrome(12, .semibold))
                        .foregroundStyle(Color(red: 0.14, green: 0.09, blue: 0.01))
                        .padding(.horizontal, 12)
                        .frame(height: 27)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Theme.needs))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .clickable()
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.needs.opacity(0.07))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Theme.needs.opacity(0.28), lineWidth: 1))
            )

            if let error = agents.installError {
                ProblemCard(sentence: error, tone: .stopped,
                            button: String(localized: "Try again"), action: { agents.installHooks() })
            }

            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.system(size: 9, weight: .medium))
                Text("Don't use coding agents? Switch them off in Settings and this tab goes away.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(Theme.chrome(10.5))
            .foregroundStyle(Theme.textTertiary)
            .padding(.horizontal, 2)
        }
    }

    /// Names the agent only when one is actually installed — see
    /// `AgentsWidgetModel.unwiredAgentNames`.
    private var explanation: String {
        let names = agents.unwiredAgentNames
        switch names.count {
        case 0:
            return String(localized: "Connect Claude Code or Codex and you'll see what it's doing here, and answer what it asks.")
        case 1:
            return String(localized: "\(names[0]) is on this Mac. Connect it and you'll see what it's doing here, and answer what it asks.")
        default:
            let list = names.formatted(.list(type: .and))
            return String(localized: "\(list) are on this Mac. Connect them and you'll see what they're doing here, and answer what they ask.")
        }
    }

    /// Named after the one agent it will connect, so the button says what it
    /// does (`docs/how-airlock-talks.md`); plain "Connect" when it is several
    /// or none is installed yet.
    private var connectLabel: String {
        let names = agents.unwiredAgentNames
        return names.count == 1 ? String(localized: "Connect \(names[0])") : String(localized: "Connect")
    }
}

// MARK: - Compact (beside the physical notch; tap either side to expand)

struct NotchCompactLeadingView: View {
    var onTap: () -> Void
    @Environment(AppModel.self) private var model
    // Read for the FACE rather than the slot — see `BloubFace.Ambient`. Voice
    // and the network are what give the character something to say to somebody
    // who never starts an agent.
    @Environment(DictationModel.self) private var dictation
    @Environment(SystemControlsModel.self) private var controls
    @Environment(MediaWidgetModel.self) private var media
    @Environment(CalendarWidgetModel.self) private var calendar
    @Environment(AgentsWidgetModel.self) private var agents
    // Read by the shared input rather than by this slot. Both halves resolve
    // against ONE value — that is what stops them disagreeing — so both declare
    // everything it reads, and a missing one traps at runtime.
    @Environment(BatteryWidgetModel.self) private var battery
    @Environment(TrayModel.self) private var tray
    @Environment(AudioOutputModel.self) private var output
    @Environment(SoundWidgetModel.self) private var sound
    @Environment(NotchUIState.self) private var ui
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var slot: CompactSlot {
        CompactIsland.leading(model.compactIslandInput(
            media: media, calendar: calendar, agents: agents, battery: battery,
            tray: tray, output: output, sound: sound, controls: controls, ui: ui))
    }

    var body: some View {
        CompactLeadingGlyph(slot: slot, ambient: { ambient },
                            artworkURL: { media.state?.artworkURL },
                            lastFace: Binding(get: { ui.islandFace }, set: { ui.islandFace = $0 }),
                            settling: ui.panelConverting)
        // Keyed off the RESOLVED slot, exactly like the trailing half below.
        // `ui.completionTick` covered only the tick arriving and leaving; every
        // other swap this slot makes — a paused track retiring into the meeting
        // icon, the lamp arriving over artwork — snapped instead of settling.
        // Never key off the input: it carries a `Date` that moves whenever a
        // transient window is open, so keying off it would animate on redraws.
        //
        // And NOT while the kit is converting. An animated swap is a branch
        // insertion with a transition — the default `.opacity` one, declared
        // nowhere — and a transition begun inside a conversion can strand the
        // branch at opacity 0: the spoken-media blank island. Unanimated, the
        // swap gets no transition at all and cannot. See
        // `NotchUIState.panelConverting`.
        //
        // The face too: listening, offline or a meeting change the Bloub's
        // face and colour without changing the slot, and those morph as well.
        .animation(ui.panelConverting ? nil
                       : Motion.swap.animation(reduceMotion: reduceMotion),
                   value: look)
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        // One element, not a shape with a tap on it. `children: .ignore` because
        // the lamp and the tick are drawings — there is nothing underneath worth
        // reading, and the slot's own label is the meaning.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(slot.accessibilityLabel ?? "Airlock")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the panel")
    }

    /// What the leading slot looks like: an animation is keyed off this.
    private struct Look: Equatable {
        var slot: CompactSlot
        var face: BloubFace?
    }

    /// The face is read only while the slot draws the Bloub, so music or a
    /// meeting on this side never redraws it for a face nobody sees.
    private var look: Look {
        let slot = slot
        return Look(slot: slot, face: CompactLeadingGlyph.bloubSize(slot) == nil ? nil
                        : BloubFace.resolve(slot: slot, ambient: ambient))
    }

    private var ambient: BloubFace.Ambient {
        BloubFace.Ambient(
            isListening: dictation.showsIndicator,
            // Derived exactly as `AppModel.compactIslandInput` derives them, so
            // the face and the slot cannot disagree about the same fact.
            batteryCritical: battery.state?.isCritical == true,
            meetingSoon: calendar.glanceEvent != nil,
            // `hasResolvedNetwork` guards the first beat after launch, when no
            // path has arrived and "offline" would be a guess rather than a fact.
            isOffline: controls.hasResolvedNetwork && !controls.network.isSatisfied,
            dropWork: ui.dropWork)
    }

}

struct NotchCompactTrailingView: View {
    var onTap: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(MediaWidgetModel.self) private var media
    @Environment(CalendarWidgetModel.self) private var calendar
    @Environment(AgentsWidgetModel.self) private var agents
    @Environment(BatteryWidgetModel.self) private var battery
    @Environment(TrayModel.self) private var tray
    @Environment(AudioOutputModel.self) private var output
    @Environment(SoundWidgetModel.self) private var sound
    // Read by the shared input, not by the drawing: `isAwake` is the keep-awake
    // rung. Both halves declare everything the input reads — see the leading
    // half — and `withEveryModel` injects it into this tree like every other.
    @Environment(SystemControlsModel.self) private var controls
    /// The slot itself reads none of this — the input both halves resolve
    /// against is one value on purpose, which is what stops them disagreeing —
    /// but the `.animation` below reads `ui.panelConverting`.
    @Environment(NotchUIState.self) private var ui
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var slot: CompactSlot {
        CompactIsland.trailing(model.compactIslandInput(
            media: media, calendar: calendar, agents: agents, battery: battery,
            tray: tray, output: output, sound: sound, controls: controls, ui: ui))
    }

    var body: some View {
        let notesMark = model.meetings.pillMark
        let limit = model.meetings.pillNotice.flatMap { notice in
            model.meetings.pillNoticeAt.map { CallNotesLimit(notice: notice, since: $0) }
        }
        CompactTrailingGlyph(slot: slot,
                             meetingStart: { calendar.glanceEvent?.start },
                             waveLevels: { media.waveLevels })
        .environment(\.callNotesMark, notesMark)
        .environment(\.callNotesLimit, limit)
        .environment(\.callPillFitsMenuBar, true)
        // Keyed off the RESOLVED slot, never off the input: the input carries a
        // `Date` that moves on every redraw, so keying off it would animate
        // continuously. `CompactSlot` changes when something actually changed.
        // Unanimated while the kit converts, or the swap's transition can
        // strand at opacity 0 — see the leading slot and
        // `NotchUIState.panelConverting`. The notes' mark inside the call pill
        // swaps on the same terms, keyed here rather than in the pill so the
        // one guard covers both.
        .animation(ui.panelConverting ? nil
                       : Motion.swap.animation(reduceMotion: reduceMotion),
                   value: slot)
        .animation(ui.panelConverting ? nil
                       : Motion.swap.animation(reduceMotion: reduceMotion),
                   value: notesMark)
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
        // On a call, a click goes to the call: the pill's one job is getting
        // you back to the window you are talking in. Anything else, or a call
        // whose app has gone, opens the panel as before. Call notes change
        // that twice: a countdown is tapped away (not now), and a notes offer
        // opens the panel, where the offer is.
        .onTapGesture {
            if slot.isCall {
                if case .startingSoon = notesMark {
                    model.meetings.skipCountdown()
                    return
                }
                // The panel is where the offer, the reason or the way to put
                // it right is (`PillMark.opensPanel`), and Free's limit with
                // "See Pro", while the pill says it or shows the lock.
                if !notesMark.opensPanel, !limitSaid, model.calls.bringForward() { return }
            }
            onTap()
        }
        .notchHint(slot.isCall ? notesMark.hoverText ?? "" : "")
        // `.combine` rather than the leading slot's `.ignore`, and the label is
        // conditional, because of one case: the meeting countdown's minutes come
        // from a `TimelineView` clock, so the live "5m" text is a better thing to
        // read than any fixed phrase this level could supply.
        .accessibilityElement(children: .combine)
        .modifier(SlotLabel(label(notesMark)))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(hint(notesMark))
    }

    /// The slot's label, with the call notes' state after a call's: the mark
    /// is a dot or a ring, which says nothing aloud.
    private func label(_ mark: MeetingNotesFlow.PillMark) -> String? {
        guard slot.isCall, let call = slot.accessibilityLabel else { return slot.accessibilityLabel }
        switch mark {
        case .none:
            return call
        case .ask:
            return String(localized: "\(call), take notes?")
        case .offer, .off, .sealed:
            return mark.spokenLabel.map { String(localized: "\(call), \($0)") } ?? call
        case .problem:
            let said = model.meetings.pillNotice?.word ?? mark.spokenLabel
            return said.map { String(localized: "\(call), \($0)") } ?? call
        case .startingSoon(let startsAt):
            let seconds = MeetingNotesBanner.secondsLeft(to: startsAt, at: Date())
            return seconds == 1
                ? String(localized: "\(call), notes start in 1 second, tap to skip")
                : String(localized: "\(call), notes start in \(seconds) seconds, tap to skip")
        case .recording:
            return String(localized: "\(call), taking notes")
        case .muted:
            return String(localized: "\(call), muted")
        case .paused:
            return String(localized: "\(call), notes paused")
        }
    }

    private func hint(_ mark: MeetingNotesFlow.PillMark) -> String {
        guard slot.isCall else { return String(localized: "Opens the panel") }
        if case .startingSoon = mark { return String(localized: "Skips the notes for now") }
        return mark.opensPanel || limitSaid ? String(localized: "Opens the panel") : String(localized: "Shows the call")
    }

    /// Free's limit is in the pill's words right now (`CallPillNotice.opensPanel`).
    private var limitSaid: Bool {
        guard let notice = model.meetings.pillNotice, notice.opensPanel,
              let since = model.meetings.pillNoticeAt else { return false }
        return CallNotesLimit(notice: notice, since: since).shows(at: Date())
    }
}

private extension CompactSlot {
    var isCall: Bool {
        if case .call = self { return true }
        return false
    }
}

/// What the leading slot draws, given the slot and nothing else.
///
/// Lifted out of `NotchCompactLeadingView` so the state gallery draws the
/// glyphs that ship rather than a copy of them. Everything here is a value in;
/// the closures keep the face and the artwork read lazily — only the branch
/// that draws them reads them, exactly as before the split.
struct CompactLeadingGlyph: View {
    let slot: CompactSlot
    var ambient: () -> BloubFace.Ambient
    var artworkURL: () -> URL?
    /// The face the island last drew, and whether the panel is converting.
    /// See `IslandBloub`; the state gallery keeps neither.
    var lastFace: Binding<BloubFace?> = .constant(nil)
    var settling = false

    var body: some View {
        Group {
            if let size = Self.bloubSize(slot) {
                // One Bloub view for every Bloub rung, so a change between
                // them morphs rather than cross-fading two Bloubs.
                //
                // Finished (`.completionTick`):
                // A session just finished: acknowledged passively, the island
                // never expands for completions.
                //
                // On THIS side, because it is an agent event. It used to pulse
                // in the trailing slot, where the media wave lives — so
                // finishing a session briefly replaced the music indicator with
                // a green tick, and read as something having happened to your
                // music. Agent news belongs on the agent side.
                //
                // The cloud itself, green and happy, rather than a ✓ — the
                // owner's gallery walk (2026-10-05). Same size as the agent
                // lamp it stands in for, so finishing changes the cloud's
                // colour and face, not its place. It hops on arrival
                // (`BloubFace.celebrates`), and still APPEARS with reduced
                // motion — a completion pulse is the island's product contract.
                //
                // Agents (`.agentLamp`):
                // The bloub, tinted with the colour the chamber lamp carried.
                //
                // It replaced `AgentLampView`, which is still in the tree and
                // still the icon's own shape — worth knowing before reverting,
                // because that identity (icon, menu bar, glyph: one object in
                // three sizes) was the lamp's whole argument, and this trades it
                // for a face. Kept deliberately: the expression is a channel the
                // lamp did not have, and the tint means nothing was given up to
                // get it.
                //
                // The face does NOT distinguish the gate — attention and plain
                // work are both `.attentive`, matching
                // `BloubExpression(for:)`. The tint is what turns amber, and
                // restating urgency in a cuter channel is how the loud one gets
                // ignored.
                // Asleep when sessions exist but none is working, and quieted.
                //
                // The lamp said this with a stroke at 0.26 opacity — mostly
                // outline, so "here, idle" murmured. A solid tinted cloud at full
                // strength shouts it instead, which is how a notch with nothing
                // happening in it came to look busy. The fill is the loudest
                // thing this glyph owns, so it is what has to give.
                //
                // `working` now drives the expression as well as the blink, which
                // is the distinction the lamp made with motion alone.
                //
                // At rest (`.idle`):
                // The island at rest.
                //
                // **Sized to be SEEN, after the first version was not.** A 5pt
                // dot at 45% opacity is, against a black island fused to a black
                // camera housing, indistinguishable from nothing — and "nothing"
                // is the exact thing this rung exists to stop, so a resting
                // state nobody can see is the bug with extra steps.
                //
                // Still the quietest thing in the ladder: no colour, no motion,
                // and any driver above takes the slot outright. It is a sign the
                // app is running and a target to aim at, not a notification.
                // Asleep rather than a chevron, and tinted to the chevron's own
                // colour rather than left on the adaptive body.
                //
                // That is not fussiness: this rung is documented as the quietest
                // thing in the ladder, and the adaptive body is near-white in
                // dark, so a bloub wearing it was a bright blob where a dim
                // arrow used to be — louder than the amber lamp two rungs up,
                // which inverts the whole ladder. `Theme.textSecondary` at 0.9
                // is value-identical to the glyph it replaces, so this is a
                // change of shape and not of volume.
                //
                // It still obeys both of this rung's rules: no colour (a grey,
                // never an accent) and no motion (`animated` left off, so the
                // resting island never blinks at you). The larger filled area is
                // the one thing it does spend, and it is spent on the problem
                // the rung exists for — a resting state nobody can see was
                // reported as a crash four times.
                IslandBloub(face: BloubFace.resolve(slot: slot, ambient: ambient()),
                            size: size, lastFace: lastFace, settling: settling)
            } else {
                switch slot {
                case .artwork:
                    ArtworkView(url: artworkURL(), size: 15)
                case .meetingIcon:
                    Image(systemName: "calendar")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Theme.needs)
                default:
                    EmptyView()
                }
            }
        }
        // Something needs you: a Nudge — a few gentle beats, then the amber
        // cloud simply stays. A loop would turn the island into wallpaper.
        .nudge(while: needsYou)
    }

    private var needsYou: Bool {
        switch slot {
        case .agentLamp(let attention, _): attention
        case .attentionDot: true
        default: false
        }
    }

    /// The rungs drawn as the Bloub, and its size: the agent's a little
    /// larger than the resting one.
    fileprivate static func bloubSize(_ slot: CompactSlot) -> CGSize? {
        switch slot {
        case .completionTick, .agentLamp: CGSize(width: 17, height: 15)
        case .idle: CGSize(width: 15, height: 13)
        default: nil
        }
    }
}

/// The island's Bloub. It morphs on EVERY change of face or colour (the
/// owner, 2026-12-17: "it should happen ALWAYS"), which takes two things the
/// slot's own animation cannot give:
/// - The kit drops the island's left side while the panel is open and builds
///   a new one on the way back. So a fresh Bloub starts on the face the island
///   last drew (`NotchUIState.islandFace`) and morphs from there: after a
///   question or a dictation it comes back on the face it had, then turns
///   blue.
/// - While the panel converts, the slot's animation is off so no branch swap
///   can strand (`NotchUIState.panelConverting`). A face change then is held
///   and morphs once it settles: a morph only eases values inside one view,
///   so it cannot strand.
///
/// One face for every rung, from `BloubFace.resolve`, so the resting island
/// and the agent lamp cannot drift apart.
private struct IslandBloub: View {
    let face: BloubFace
    let size: CGSize
    @Binding var lastFace: BloubFace?
    var settling: Bool

    /// The face still on screen while a change waits to morph. Nil is `face`.
    @State private var held: BloubFace?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var withoutColour

    init(face: BloubFace, size: CGSize, lastFace: Binding<BloubFace?>, settling: Bool) {
        self.face = face
        self.size = size
        _lastFace = lastFace
        self.settling = settling
        _held = State(initialValue: lastFace.wrappedValue)
    }

    var body: some View {
        let drawn = held ?? face
        BloubView(expression: drawn.expression,
                  motion: drawn.motion,
                  tint: drawn.tint.color)
            .frame(width: size.width, height: size.height)
            .opacity(drawn.isDimmed ? 0.6 : 1)
            // Differentiate Without Colour: finished and failed differ from
            // working by more than green, red and blue (review A11Y-09). A
            // waiting agent already has its dot beyond the camera.
            .overlay(alignment: .bottomTrailing) {
                if withoutColour, let mark = Self.mark(for: drawn.tint) {
                    Image(systemName: mark)
                        .font(Theme.fixed(6.5, .heavy))
                        .foregroundStyle(Theme.pill)
                        .frame(width: 9, height: 9)
                        .background(Circle().fill(drawn.tint.color))
                        .offset(x: 3, y: 2)
                        .accessibilityHidden(true)
                }
            }
            // A finished guide or an agent's ✓. Mostly squash: the cloud sits
            // against the top of the screen, so there is little room to rise.
            .bloubHop(when: drawn.celebrates, lift: 2, onAppear: true)
            .onChange(of: drawn, initial: true) { lastFace = $1 }
            .onChange(of: face) { old, _ in
                if settling, held == nil { held = old }
            }
            // Runs on arrival and again when the panel settles.
            .task(id: settling) {
                guard held != nil, !settling else { return }
                withAnimation(Motion.swap.animation(reduceMotion: reduceMotion)) { held = nil }
            }
    }

    /// The shape that says what the colour says, for the tints that carry a
    /// state on their own.
    static func mark(for tint: BloubTint) -> String? {
        switch tint {
        case .done: "checkmark"
        case .error: "exclamationmark"
        default: nil
        }
    }
}

/// What the trailing slot draws, given the slot and nothing else — see
/// `CompactLeadingGlyph` for why it is its own view.
struct CompactTrailingGlyph: View {
    let slot: CompactSlot
    /// The glance event's start, read only by the countdown branch.
    var meetingStart: () -> Date?
    /// Read only by the wave branch: these move many times a second.
    var waveLevels: () -> [Double]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch slot {
            case .attentionDot:
                Circle()
                    .fill(Theme.needs)
                    .frame(width: 8, height: 8)
                    .shadow(color: Theme.needs.opacity(0.7), radius: 4)
            case .meetingCountdown:
                // The amber countdown is the glance hint. Its window is
                // `CalendarWidgetModel.glanceEvent` — from ten minutes BEFORE
                // the start to five minutes AFTER it, so fifteen minutes, not
                // ten, and it re-arms for each successive event. This said
                // "≤10m" for a long time and that figure was quoted into a
                // compact-island ladder argument (see `CompactIsland`, where the
                // battery/meeting order was reversed once the real width was
                // worked out). Hence the count runs to "now" and stops there:
                // past the start there are no minutes left to show, but the
                // slot is still lit for another five.
                if let start = meetingStart() {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        let mins = max(0, Int(start.timeIntervalSince(context.date) / 60))
                        Text(mins == 0 ? "now" : "\(mins)m")
                            // `fixed`, not `chrome`: the kit hard-clips the
                            // compact island to the physical notch height, so
                            // text that grows here is cut off by the window
                            // rather than reflowing.
                            .font(Theme.fixed(11, .bold))
                            .foregroundStyle(Theme.needs)
                            .monospacedDigit()
                    }
                }
            case .wave:
                // Playing music reads as the wave. This used to hand the slot to
                // album art whenever an agent session existed, which sounds like
                // a richer choice and in practice meant anyone actually using the
                // app never saw the wave — sessions are the normal state here,
                // not the exception. Art identifies a track; the wave says
                // something is playing, and that is what a 16pt slot beside a
                // camera housing can usefully say.
                MediaWaveView(color: Theme.textSecondary, animated: true,
                              levels: waveLevels())
                    .scaleEffect(0.8)
            case let .outputRoute(_, _, level, muted):
                // The widest thing the island ever draws, and for two seconds
                // only — see `CompactIsland.routeAcknowledgement`. That budget
                // is what makes covering somebody's menu-bar extras acceptable,
                // so it buys a glyph plus a short bar and NOT a percentage: a
                // number is wider, it repeats the expanded card, and nobody
                // reads one in two seconds. The percentage is in the
                // accessibility label, where width costs nothing.
                HStack(spacing: 3) {
                    // The glyph says WHICH device, because the name is spoken
                    // and never drawn here — so this is the only thing on
                    // screen that distinguishes "moved to the display" from
                    // "moved to the earbuds". It comes from the transport
                    // CoreAudio reports (`AudioOutputDevice.Transport`) and
                    // never from words in the device's name, which anyone can
                    // change. Muted overrides it; see `outputRouteSymbol`.
                    Image(systemName: slot.outputRouteSymbol ?? "speaker.wave.2.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                    // Muted draws an EMPTY bar, never "0%" — the level under a
                    // mute is what you come back to, not what you are hearing.
                    // No bar at all for a device with no software volume
                    // (HDMI, many DACs): a bar that can never move is a lie.
                    if muted {
                        OutputLevelBar(level: 0)
                    } else if let level {
                        OutputLevelBar(level: level)
                    }
                }
                .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
            case .batteryCritical:
                // STATIC. A blinking or breathing battery would be a new
                // perpetual animation, which is exactly what Reduce Motion asks
                // us not to add — and the colour is already the alarm.
                //
                // Glyph only, minutes in the label: this dwells for fifteen to
                // twenty-five minutes over the menu bar, so it must stay
                // narrower than the two-second acknowledgement above. The
                // widest rung being the shortest-lived one is the rule, not a
                // coincidence.
                Image(systemName: "battery.25")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.danger)
            case .keepAwakeStopped:
                // The cup and the word for what happened to it, for thirty
                // seconds. It was the cup and a battery glyph: two pictures,
                // no words, and at a glance the same cup as "keeping awake".
                // "off" is the news; why (the battery level) is in the spoken
                // label and the open notch's line. About the battery glyph's
                // width, so the slot costs the menu bar nothing more. Grey like
                // the cup: it is news, not something waiting on you.
                HStack(spacing: 3) {
                    KeepAwakeCup()
                    Text(CompactSlot.keepAwakeStoppedWord)
                        .font(Theme.fixed(11, .semibold))  // see the countdown above
                        .foregroundStyle(Theme.textSecondary)
                }
                .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
            case .usageNotice(let notice):
                // A gauge and how full, for thirty seconds — see
                // `Notice.compactLabel`. Which window is in the spoken label
                // and the open island's tiles. Claude's colour for the
                // warning, because it is about Claude and is not something
                // waiting on an answer; grey for the reset.
                HStack(spacing: 3) {
                    switch notice {
                    case .nearLimit:
                        Image(systemName: "gauge.with.dots.needle.67percent")
                            .font(.system(size: 10, weight: .semibold))
                    case .reset:
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 9, weight: .bold))
                    }
                    if let label = notice.compactLabel {
                        Text(label)
                            .font(Theme.fixed(11, .semibold))  // see the countdown above
                            .monospacedDigit()
                    }
                }
                .foregroundStyle({
                    if case .nearLimit = notice { return Theme.claudeCoral }
                    return Theme.textSecondary
                }())
                .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
            case .keepingAwake:
                // A passenger, drawn in the grey of the wave above it — see
                // `KeepAwakeCup` for the colour and why it is its own view.
                KeepAwakeCup()
            case .call(let call):
                CallPill(call: call)
                    .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
            case .callNotes(let glance):
                CallNotesGlanceView(glance: glance)
                    .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
            case let .shelfCount(count):
                // The lowest rung, drawn like it: this never summoned the
                // island, it is only filling a slot something else opened.
                HStack(spacing: 2) {
                    Image(systemName: "tray.fill")
                        .font(.system(size: 9, weight: .semibold))
                    Text("\(count)")
                        .font(Theme.fixed(11, .semibold))  // see the countdown above
                        .monospacedDigit()
                        // A file added rolls the count rather than jumping
                        // it, as the other counters do (motion item 9).
                        .rollingDigits(Double(count))
                        .animation(MotionEffect.reading(reduceMotion: reduceMotion), value: count)
                }
                .foregroundStyle(Theme.textTertiary)
            case .dropHere:
                // The shelf count's tray, filled in and with the arrow going
                // in: the same place, asking for one more. White, the
                // loudest neutral there is — not amber, which here means
                // something waiting on you, nor the mark's blue. It lasts a
                // drag, so it may be bright.
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
            case .dropWork(let glance):
                DropWorkWords(glance: glance)
                    .transition(.opacity)
            default:
                EmptyView()
            }
        }
    }
}
/// What the island's right side says about drop box work that outlasted the
/// box, in words only: the Bloub on the left wears its face (`BloubFace`,
/// rung 1b), so a second one here would read as two things happening.
/// Short, like "Writing notes…": "Copied · ⌘V" is there because nothing else
/// shows the clipboard.
struct DropWorkWords: View {
    let glance: DropWorkGlance

    var body: some View {
        Text(Self.words(glance))
            .font(Theme.fixed(11, .semibold))  // see the meeting countdown
            .foregroundStyle(Theme.textSecondary)
    }

    static func words(_ glance: DropWorkGlance) -> String {
        switch glance {
        case .working: String(localized: "Making…")
        case .done: String(localized: "On the shelf")
        case .copied: String(localized: "Copied · ⌘V")
        case .inHistory: String(localized: "In clipboard history")
        case .failed: String(localized: "Didn't work")
        }
    }
}

/// The keep-awake rung: the rail's own cup, small and grey.
///
/// Its own view rather than three lines in the trailing switch so that
/// `AwakeCupSnapshot` draws the glyph that ships, not a copy of it.
///
/// **The rail's symbol, never a second spelling of it.** Read off
/// `SystemControlsModel.Control.awake`, so the island and the button that lit
/// it cannot drift into two different cups.
///
/// **Grey, and the wave's grey.** Keep-awake is true rather than urgent — the
/// category `Theme.resting` is documented for — but `resting` is a shade
/// brighter than the wave one rung up, and a rung drawn louder than the rung
/// above it inverts the ladder; the idle rung's bloub did exactly that once.
/// (The rung above was the session count until 2026-09-30, in this same grey;
/// see `CompactIsland.trailing` for why it left.) Cool rather than warm on
/// purpose: a coffee-coloured cup would edge toward `Theme.needs`, and amber on
/// this island means something is waiting on you. Not the rail's lit blue
/// either — on the island blue is the mark and a working agent, and a cup in it
/// would read as one of those.
///
/// A filled cup is solid where the wave is five thin bars. That is the idle
/// rung's trade again, made on purpose: area spent on being recognised at a
/// glance — the whole job of a sign for a state macOS keeps out of the menu
/// bar — and the volume held down where it counts, in the colour, with no
/// motion at all.
struct KeepAwakeCup: View {
    var body: some View {
        Image(systemName: SystemControlsModel.Control.awake.symbol)
            // The size the route glyph uses, a point under the battery's: the
            // saucer makes this symbol wider than it is tall, and width is what
            // this slot pays for in somebody else's menu-bar extras.
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Theme.textSecondary)
    }
}

/// How loud the new output is, in sixteen points and no characters.
///
/// A bar rather than a percentage because the compact island is a floating panel
/// OVER the menu bar: on a 14-inch the system's own status items begin
/// immediately right of the cutout, so every point this draws is a point of
/// somebody else's chrome covered up. Glyph plus "40%" measured about 2.5× the
/// island's previous widest content; glyph plus this bar is about half that.
private struct OutputLevelBar: View {
    /// 0…1. Clamped rather than trusted — CoreAudio volumes are floats from
    /// hardware, and a bar wider than its track would draw outside the island.
    let level: Float

    private static let width: CGFloat = 16
    private static let height: CGFloat = 3

    var body: some View {
        Capsule()
            .fill(Theme.textSecondary.opacity(0.25))
            .frame(width: Self.width, height: Self.height)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(Theme.textSecondary)
                    .frame(width: Self.width * CGFloat(min(max(level, 0), 1)),
                           height: Self.height)
            }
    }
}

/// Applies a label only when the slot has one — see the trailing slot's note.
/// Setting an empty label instead would silence the element it was meant to fix.
private struct SlotLabel: ViewModifier {
    let label: String?
    init(_ label: String?) { self.label = label }

    @ViewBuilder func body(content: Content) -> some View {
        if let label { content.accessibilityLabel(label) } else { content }
    }
}

/// The way from the notch to the list of widgets, under one name. The blank
/// tab and arrange mode called the same place "Manage widgets", "Add widgets"
/// and "Open Widgets…", and the gear opened Settings wherever it was left.
enum WidgetsSettingsLink {
    static let title = String(localized: "Choose widgets")
    static let help = String(localized: "Opens Settings › \(SettingsPane.appearance.tabTitle), where you choose the widgets")

    /// Lands on the widgets list, then does what the gear does (Settings takes
    /// focus, so the notch closes).
    @MainActor static func open(then openSettings: () -> Void) {
        Notifications.openSettings?(.appearance, .widgets)
        openSettings()
    }
}

/// Shown when the selected tab has nothing to render.
///
/// Says which kind of empty it is, because the two need opposite advice: with
/// every widget switched off the fix is in settings, whereas with them on and
/// simply idle there is nothing to fix and being told to go configure something
/// would be wrong. The whole block is the target, not just the pill — the point
/// is that a blank panel should be the easiest thing in the app to act on.
struct EmptyTabView: View {
    let anyEnabled: Bool
    var onOpenSettings: () -> Void

    var body: some View {
        VStack(spacing: 7) {
            Image(systemName: anyEnabled ? "moon.zzz" : "square.grid.2x2")
                .font(.system(size: 19, weight: .light))
                .foregroundStyle(Theme.textTertiary)
            Text(anyEnabled ? "Nothing playing, nothing scheduled." : "No widgets turned on here.")
                .font(Theme.chrome(12, .medium))
                .foregroundStyle(Theme.textSecondary)
            Text(WidgetsSettingsLink.title)
                .font(Theme.chrome(11, .semibold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 11)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.white.opacity(0.10)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
        .contentShape(Rectangle())
        .onTapGesture { WidgetsSettingsLink.open(then: onOpenSettings) }
        .keyPressable { WidgetsSettingsLink.open(then: onOpenSettings) }
        .clickable()
        .notchHint(WidgetsSettingsLink.help)
        // The only route out of a blank panel. The whole block is the target
        // for the pointer, so it has to be the whole element here too.
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(WidgetsSettingsLink.help)
        .accessibilityAction { WidgetsSettingsLink.open(then: onOpenSettings) }
    }
}

extension EnvironmentValues {
    /// Whether the call pill keeps to the free menu bar beside the notch
    /// (`MenuBarRoomReader`): on in the island itself, off in the state
    /// gallery and anywhere else it is drawn for show.
    @Entry var callPillFitsMenuBar = false

    /// A fixed room for the call pill's content, for the state gallery to
    /// draw a crowded menu bar without reading this Mac's.
    @Entry var callPillShownBudget: CGFloat? = nil
}

/// The call rung: the calling app's logo and how long the call has run, both in
/// the grey of every other compact glyph (the owner, 2026-10-07: "maybe all in
/// grey"; the timer was the microphone-in-use green until then). The logo
/// says which app (`CallGlyph`); the phone glyph stands in for an app it has
/// no logo for.
///
/// **The logo is grey, like every other glyph in the compact island** (the
/// owner, 2026-10-06: "smaller, and grey, same as the rest of the icons"). In
/// colour it was the loudest thing in the menu bar; the logo's shape still
/// says which app, and a ticking timer says it is live.
///
/// The timer is its own `TimelineView`, ticking once a second only while a call
/// is on screen — never the island's clock, which would redraw everything.
struct CallPill: View {
    let call: OngoingCall
    @Environment(\.callNotesMark) private var notesMark
    @Environment(\.callNotesLimit) private var limit
    @Environment(\.callPillFitsMenuBar) private var fitsMenuBar
    @Environment(\.callPillShownBudget) private var shownBudget
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            // Only what fits between the notch and the first status item: the
            // island is drawn over the menu bar, and on a crowded one the
            // whole pill covered other apps' icons (`CallPillFit`).
            let timer = timerText(at: context.date)
            let parts = CallPillFit.parts(widths(timer), budget: fitsMenuBar
                                          ? MenuBarRoomReader.trailingBudget(at: context.date)
                                          : shownBudget)
            HStack(spacing: CallPillFit.spacing) {
                if parts.mark { mark }
                if parts.logo { logo }
                switch parts.timer {
                case .full:
                    timerView(timer.full, tone: timer.tone)
                case .short:
                    timerView(timer.short ?? timer.full, tone: timer.tone)
                case nil:
                    EmptyView()
                }
            }
        }
    }

    /// Call notes, when the hidden switch is on, in the purple of everything
    /// Airlock itself is doing for you: the ask and the countdown as words
    /// before the logo, then a mark for how the notes are going. No sound,
    /// ever: this sits beside a call.
    @ViewBuilder private var mark: some View {
        switch notesMark {
        case .ask:
            notesWord(String(localized: "Notes?"))
                // One Nudge as the offer appears, so its ten seconds are
                // noticed; then it rests (motion item 13).
                .nudge(while: true)
        case .startingSoon(let startsAt):
            // Its own clock, aligned on the countdown's start so the
            // numbers turn on the second the notes are counting.
            TimelineView(.periodic(from: startsAt.addingTimeInterval(-MeetingNotesFlow.countdown),
                                   by: 1)) { context in
                notesWord(countdownWord(startsAt, at: context.date))
            }
        case .offer:
            // Once the ask has settled: a small pencil in the notes' purple
            // for the whole call, so a glance shows notes are on offer and
            // not running. It was a grey dot, which said nothing.
            markSymbol("pencil", Theme.assistant, mark: .offer)
        case .recording:
            NotesBreathingDot()
        case .muted:
            // Hollow: notes are still taken, of the other side only.
            ring(Theme.assistant)
        case .paused:
            // Grey: nothing is being written down.
            ring(Theme.textSecondary)
        case .off:
            // Grey and struck through: the call goes on without notes.
            markSymbol("pencil.slash", Theme.textSecondary, mark: .off)
        case .sealed:
            // Past Free's limit: still heard, the rest kept shut.
            markSymbol("lock.fill", Theme.assistant, mark: .sealed)
        case .problem:
            // Amber: something is being lost, and can be put right.
            markSymbol("exclamationmark.triangle.fill", Theme.needs, mark: .problem)
        case .none:
            EmptyView()
        }
    }

    /// A mark that is a small picture, said to VoiceOver in words: the
    /// lasting notice's own when there is one, the mark's otherwise.
    private func markSymbol(_ name: String, _ color: Color, mark: MeetingNotesFlow.PillMark) -> some View {
        Image(systemName: name)
            .font(.system(size: 8.5, weight: .bold))
            .foregroundStyle(color)
            .frame(width: Self.symbolMark)
            .accessibilityLabel(Text(mark == .problem ? limit?.notice.word ?? mark.spokenLabel ?? ""
                                                      : mark.spokenLabel ?? ""))
    }

    /// The width a picture mark draws at; a dot or ring is 5.
    private static let symbolMark: CGFloat = 10

    @ViewBuilder private var logo: some View {
        switch CallGlyph.kind(for: call) {
        case .logo(let name):
            if let logo = CallGlyph.image(name) {
                // 11 is the height the cup and tray glyphs beside it draw at.
                Image(nsImage: logo)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 11, height: 11)
                    .foregroundStyle(Theme.textSecondary)
            } else {
                symbol("phone.fill")
            }
        case .symbol(let name):
            symbol(name)
        }
    }

    private func countdownWord(_ startsAt: Date, at now: Date) -> String {
        String(localized: "Notes in \(MeetingNotesBanner.secondsLeft(to: startsAt, at: now))")
    }

    /// What goes in the timer's place, its short form if it has one, and
    /// the colour it is said in: the notes' purple, amber for something
    /// going wrong, grey for the rest.
    private func timerText(at now: Date) -> (full: String, short: String?, tone: CallPillNotice.Tone) {
        // Muted or paused, the word is the news and the timer can wait:
        // the island has no room for both.
        switch notesMark {
        case .muted:
            return (String(localized: "Muted"), nil, .quiet)
        case .paused:
            return (String(localized: "Paused"), nil, .quiet)
        default:
            break
        }
        // Free's limit, for `LimitWord.pillFor` and in place of the timer,
        // like Muted: the notes' purple before it (amber would say something
        // waits on you, and nothing does) and while the rest is still heard,
        // grey once they have stopped. The open card keeps saying it.
        // The same for every other thing the pill has to say
        // (`CallPillNotice`): why notes stopped or never started, a side
        // not heard, the transcript not saving.
        if let limit, limit.shows(at: now) {
            return (limit.notice.word, nil, limit.notice.tone)
        }
        return (call.elapsedLabel(at: now), call.shortElapsedLabel(at: now), .quiet)
    }

    /// The drawn width of each part, for `CallPillFit`.
    private func widths(_ timer: (full: String, short: String?, tone: CallPillNotice.Tone)) -> CallPillFit.Widths {
        let mark: CGFloat? = switch notesMark {
        case .ask: Self.textWidth(String(localized: "Notes?"))
        case .startingSoon(let startsAt): Self.textWidth(countdownWord(startsAt, at: .now))
        case .recording, .muted, .paused: 5
        case .offer, .off, .sealed, .problem: Self.symbolMark
        case .none: nil
        }
        return CallPillFit.Widths(mark: mark, logo: 11,
                                  timer: Self.textWidth(timer.full),
                                  shortTimer: timer.short.map(Self.textWidth))
    }

    /// The width `notesWord` and `timerWord` draw `text` at.
    private static func textWidth(_ text: String) -> CGFloat {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    @ViewBuilder private func timerView(_ text: String, tone: CallPillNotice.Tone) -> some View {
        switch tone {
        case .notes: notesWord(text)
        case .quiet: timerWord(text)
        case .problem: notesWord(text).foregroundStyle(Theme.needs)
        }
    }

    private func notesWord(_ text: String) -> some View {
        Text(text)
            .font(Theme.fixed(11, .semibold))  // see the meeting countdown
            .monospacedDigit()
            .foregroundStyle(Theme.assistant)
    }

    private func timerWord(_ text: String) -> some View {
        Text(text)
            .font(Theme.fixed(11, .semibold))  // see the meeting countdown
            .monospacedDigit()
            .foregroundStyle(Theme.textSecondary)
    }

    private func ring(_ color: Color) -> some View {
        Circle()
            .strokeBorder(color, lineWidth: 1.2)
            .frame(width: 5, height: 5)
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(Theme.textSecondary)
    }
}

/// Notes being taken: a purple dot breathing slowly beside the call. Slower
/// than the red recording dot's pulse, because this is not a live microphone
/// you must not forget but a quiet "still writing". Still and at full opacity
/// under Reduce Motion: being seen is the message, the breath is decoration.
/// The panel's notes line uses the same dot, a little larger.
struct NotesBreathingDot: View {
    var size: CGFloat = 5
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false

    var body: some View {
        Circle()
            .fill(Theme.assistant)
            .frame(width: size, height: size)
            // Starts full and dips, so the first frame says "taking notes".
            .opacity(reduceMotion ? 1 : (breathing ? 0.5 : 1))
            .animation(Theme.perpetual(MotionEffect.notesBreath, reduceMotion: reduceMotion),
                       value: breathing)
            // Identity, so turning Reduce Motion on mid-call tears the loop
            // down: `repeatForever` keeps driving the property it was on.
            .id(reduceMotion)
            .onAppear { breathing = true }
    }
}

/// Call notes after the call: "Writing notes…" while the summary is written,
/// then "Notes ready", with the to-dos it found, for eight seconds
/// (`CompactIsland.notesReadyDuration`), or, without its tick, that too
/// little was said for notes. Wide, and allowed to be only because it is
/// short-lived; see the ladder in `CompactIsland`.
struct CallNotesGlanceView: View {
    let glance: CallNotesGlance

    var body: some View {
        HStack(spacing: 3) {
            switch glance {
            case .writing:
                Image(systemName: "pencil.line")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.assistant)
                Text("Writing notes…")
                    .font(Theme.fixed(11, .semibold))  // see the meeting countdown
                    .foregroundStyle(Theme.textSecondary)
            case .ready(let todos):
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Theme.done)
                Text(Self.ready(todos: todos))
                    .font(Theme.fixed(11, .semibold))  // see the meeting countdown
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
            case .tooLittleSaid:
                // No tick: nothing was made. The panel's mark for a stretch
                // the notes could not be written for.
                Image(systemName: "text.badge.xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)
                Text(CallNotesPanel.tooLittleSaid)
                    .font(Theme.fixed(11, .semibold))  // see the meeting countdown
                    .foregroundStyle(Theme.textSecondary)
            case .later:
                // No tick either: the notes come later, online.
                Image(systemName: "clock")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)
                Text("Notes later")
                    .font(Theme.fixed(11, .semibold))  // see the meeting countdown
                    .foregroundStyle(Theme.textSecondary)
            case .saved:
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Theme.done)
                Text(CallNotesPanel.callSaved)
                    .font(Theme.fixed(11, .semibold))  // see the meeting countdown
                    .foregroundStyle(Theme.textSecondary)
            case .notKept:
                // No tick: nothing was kept. The panel has "Keep it".
                Image(systemName: "text.badge.xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)
                Text(CallNotesPanel.shortCallNotKept)
                    .font(Theme.fixed(11, .semibold))  // see the meeting countdown
                    .foregroundStyle(Theme.textSecondary)
            case .stopped(let reason):
                // The pill's own mark and words for notes that are off,
                // where there is no pill. The panel has the sentence.
                Image(systemName: "pencil.slash")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)
                Text(CallPillNotice.off(reason).word)
                    .font(Theme.fixed(11, .semibold))  // see the meeting countdown
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    static func ready(todos: Int) -> String {
        switch todos {
        case ...0: return String(localized: "Notes ready")
        case 1: return String(localized: "Notes ready · 1 to-do")
        default: return String(localized: "Notes ready · \(todos) to-dos")
        }
    }
}
