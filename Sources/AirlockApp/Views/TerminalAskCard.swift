import SwiftUI
import AirlockCore

/// A request that went back to its agent's terminal: what it is asking, where,
/// and the one thing to do about it. No Approve or Deny — none would reach it.
struct TerminalAskCard: View {
    let ask: SessionCardText.TerminalAsk
    /// What to say under the ask: what happened, and where to answer.
    let note: String
    var onJump: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: "terminal")
                    .font(.system(size: 9, weight: .bold))
                Text(ask.heading)
                    .font(Theme.chrome(11, .semibold))
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.needs)

            if !ask.subject.isEmpty {
                Text(ask.subject)
                    .font(Theme.code)
                    .foregroundStyle(Theme.codeText)
                    .lineLimit(4)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(note)
                .font(Theme.chrome(11))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Button(action: onJump) {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("Jump to terminal")
                        .font(Theme.chrome(12, .semibold))
                }
                .foregroundStyle(Color(red: 0.14, green: 0.09, blue: 0.01))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.needs))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .clickable()
        }
    }
}
