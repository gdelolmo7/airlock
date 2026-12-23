import AirlockCore
import AppKit
import SwiftUI

/// Where the sound is going and how loud — the whole of it, in one card.
///
/// Split out of the media card because it was never really part of it. Output
/// switching and per-app levels are about the machine's audio; now-playing is
/// about one app's transport. Keeping them together meant the sound controls
/// only existed while Spotify or Music was detected, which is precisely the
/// wrong condition: a browser playing a video is exactly when there is no
/// now-playing state and exactly when you want to turn it down.
///
/// **One line** (the owner's pick, 2026-12-17): the volume bar, then the
/// device's name, which opens the rest in place — the other outputs, and a
/// level per app when that is switched on.
struct SoundSectionView: View {
    @Environment(AudioOutputModel.self) private var output
    @Environment(AppVolumeModel.self) private var mixer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Whether the rest of the card is open. In place rather than in a menu: an
    /// NSMenu is a window of its own, and this panel collapses ~450ms after the
    /// pointer leaves it (`NotchController.hoverChanged`), so a hover-opened
    /// notch would shut from under an open menu.
    @State private var isOpen = false

    var body: some View {
        // Slots, not bare rows: an app that has just gone quiet keeps its
        // place, drawn inert, rather than the card closing up under the pointer.
        let rows = mixer.slots
        if output.hasRow || !rows.shown.isEmpty || output.currentDeviceName != nil {
            let devices = output.layout.shown + output.layout.overflow
            // Unplug the second output with the list open and there is nothing
            // left to choose between.
            let canSwitch = devices.count > 1
            let opens = canSwitch || !rows.shown.isEmpty
            VStack(alignment: .leading, spacing: 10) {
                SoundLine(output: output.level, device: output.currentDeviceName ?? (opens ? String(localized: "Sound") : nil),
                          opens: opens, isOpen: isOpen) { isOpen.toggle() }
                if isOpen && canSwitch {
                    OutputDeviceList(choices: devices.map {
                        OutputChoice(id: $0.uid, name: $0.name, isCurrent: $0.uid == output.currentUID)
                    }) { uid in
                        // Closed only when it took: a refusal keeps the list
                        // open over the line that says so (review WID-17).
                        if let device = devices.first(where: { $0.uid == uid }), !output.select(device) {
                            return
                        }
                        isOpen = false
                    }
                }
                // Under the list, or under the line once it has closed: a
                // switch macOS took and then didn't make is only known a
                // moment after the click.
                if let refused = output.refusedSwitch {
                    OutputRefusedLine(name: refused)
                }
                if isOpen { FaderConsoleView() }
                // Never behind the click: a level that has stopped working is
                // news, wherever its row is.
                LevelsNotice(notice: AppVolumeModel.cardNotice(
                    failures: rows.shown.compactMap { mixer.failures[$0.app.bundleID] }))
            }
            .modifier(HomeCardBackground())
            .animation(Motion.swap.animation(reduceMotion: reduceMotion),
                       value: isOpen)
            .onChange(of: opens) { _, opens in
                if !opens { isOpen = false }
            }
            // Collapsing the panel tears this view down, so a list left open
            // would come back open on a panel the pointer merely crossed.
            .onDisappear { isOpen = false }
        }
    }
}

/// How loud, and where: the volume bar, then the device it is playing through.
/// The device is a button when there is more to open, plain words when there is
/// not. Values in, so a snapshot draws exactly this.
struct SoundLine: View {
    /// Nil for an output with no volume to set: an HDMI display, most receivers.
    let output: LevelSource?
    let device: String?
    let opens: Bool
    let isOpen: Bool
    var toggle: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            if let output {
                LevelRow(source: output, isPrimary: true)
            } else {
                Image(systemName: "speaker.wave.2.fill")
                    .resizable().scaledToFit()
                    .frame(width: Theme.soundIconWidth, height: Theme.soundIconWidth)
                    .foregroundStyle(Theme.textSecondary)
                Text("This output's volume is set on the device itself.")
                    .font(Theme.chrome(11))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            if let device { control(device) }
        }
    }

    @ViewBuilder private func control(_ device: String) -> some View {
        if opens {
            Button(action: toggle) { label(device) }
                .buttonStyle(.airlock)
                .clickable()
                .notchHint(isOpen ? "Fewer sound controls" : "More sound controls")
                .accessibilityLabel("Output: \(device)")
                .accessibilityHint(isOpen ? "Fewer sound controls" : "More sound controls")
        } else {
            label(device)
                .notchHint("Playing through \(device)")
        }
    }

    private func label(_ device: String) -> some View {
        HStack(spacing: 5) {
            Text(device)
                .font(Theme.chrome(11, .medium))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
            if opens {
                Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(.horizontal, opens ? 11 : 4)
        .frame(height: LevelRow.primaryHeight)
        .background {
            if opens {
                Capsule().fill(Color.white.opacity(isOpen ? 0.12 : 0.06))
            }
        }
        .contentShape(Capsule())
    }
}

/// An output macOS didn't switch to. One quiet line, amber, under the
/// list; values in, so the gallery draws it.
struct OutputRefusedLine: View {
    let name: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.needs)
                .accessibilityHidden(true)
            Text(AudioOutputModel.refusedSentence(name))
                .font(Theme.chrome(11))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 2)
        .accessibilityElement(children: .combine)
    }
}

/// One output, as the list draws it.
struct OutputChoice: Identifiable {
    let id: String
    let name: String
    let isCurrent: Bool
}

/// Every output, one per line, the current one ticked. These are the long
/// names — "LG UltraFine Display Audio" — so a line each rather than chips
/// fighting for the card's width.
struct OutputDeviceList: View {
    let choices: [OutputChoice]
    var choose: (String) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(choices) { choice in
                Button { choose(choice.id) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Theme.running)
                            .opacity(choice.isCurrent ? 1 : 0)
                            .frame(width: Theme.soundIconWidth)
                        Text(choice.name)
                            .font(Theme.chrome(11, choice.isCurrent ? .semibold : .regular))
                            .foregroundStyle(choice.isCurrent ? Theme.textPrimary : Theme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 4)
                    .padding(.trailing, 6)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(choice.isCurrent ? Color.white.opacity(0.06) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.airlock(.rounded(radius: 7)))
                .clickable()
                .notchHint(choice.isCurrent ? "Playing through \(choice.name)" : "Switch to \(choice.name)")
                .accessibilityAddTraits(choice.isCurrent ? .isSelected : [])
            }
        }
        .padding(.bottom, 2)
    }
}
