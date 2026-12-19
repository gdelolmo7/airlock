import Foundation

/// The app an agent runs inside, read from the processes above it.
///
/// A terminal says who it is in `TERM_PROGRAM`. An app that hosts agents
/// itself says nothing, so the hook used to file those sessions under the bare
/// word "terminal" — and a click on one woke the Mac's Terminal app, which
/// opened an empty window, while the agent's own window stayed where it was.
///
/// Every such host starts the agent from a program inside its own bundle, so
/// the nearest ancestor that lives in a `.app` names it.
public enum HostApp {
    /// What the hook reports when nothing names the host. `TerminalName` gives
    /// it no word, and `TerminalJumpPlanner` never activates an app for it.
    public static let unknown = "terminal"

    /// The name of the bundle a command runs from: "Orca" for
    /// `/Applications/Orca.app/Contents/MacOS/helper --flag`. The outermost
    /// one (`ProcessGroup.outermostApp`). Nil for a program outside any bundle.
    public static func name(ofCommand command: String) -> String? {
        guard command.hasPrefix("/") else { return nil }
        return ProcessGroup.outermostApp(in: command)?.name
    }

    /// The host of the process `pid`: its nearest ancestor inside an app.
    public static func name(above pid: Int32, in snapshot: ProcessSnapshot) -> String? {
        snapshot.ancestor(of: pid) { name(ofCommand: $0.command) != nil }
            .flatMap { name(ofCommand: $0.command) }
    }
}
