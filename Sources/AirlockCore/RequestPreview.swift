import Foundation

/// What the approval card draws of a request, decided here so it can be
/// tested: the text made safe to read, and for a file tool, which file and
/// what kind of change.
///
/// **The card approves everything the agent sent, so it must be able to show
/// everything the agent sent.** It used to cut a command at five lines and an
/// edit at six, and Approve went on approving the part below the cut. The
/// card now scrolls (`PermissionCardView`); this makes sure that what scrolls
/// is the text as it will run, with nothing in it that hides on screen.
public enum RequestPreview {
    // MARK: - Text that cannot hide

    /// `text` as the card shows it, so that nothing in it is invisible.
    ///
    /// - Control characters and characters that change the direction of the
    ///   text, or take no space (`U+202E`, `U+200B`, a byte-order mark…), are
    ///   drawn as a visible mark, `⟨U+202E⟩`. They are what makes `rm` read
    ///   as something else, or a line end early, on screen and not in the
    ///   shell.
    /// - A run of more than two blank lines becomes one line that says how
    ///   many there were, so padding cannot push the rest out of sight.
    /// - A run of `wideGap` or more spaces or tabs inside a line becomes a
    ///   note of how many, for the same reason, sideways.
    ///
    /// Display only: the request itself, and what a rule matches, are never
    /// changed.
    public static func visible(_ text: String) -> String {
        let marked = markInvisibles(text.replacingOccurrences(of: "\r\n", with: "\n"))
        var lines: [String] = []
        var blankRun = 0
        func flushBlanks() {
            if blankRun > 2 {
                lines.append(String(localized: "⋯ \(blankRun) empty lines ⋯"))
            } else {
                lines.append(contentsOf: Array(repeating: "", count: blankRun))
            }
            blankRun = 0
        }
        for line in marked.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.allSatisfy({ $0 == " " || $0 == "\t" }) {
                blankRun += 1
                continue
            }
            flushBlanks()
            lines.append(collapseGaps(String(line)))
        }
        flushBlanks()
        // A file or a heredoc ends with a newline; drawn, it is an empty
        // last line under the text that looks like more is coming.
        if lines.count > 1, lines.last == "" { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    /// Spaces or tabs in a row, inside a line, from which they are shown as a
    /// count. Higher than any indentation a script or a heredoc would use.
    public static let wideGap = 16

    /// Lines in `text`, as the card counts them for "18 lines".
    public static func lineCount(_ text: String) -> Int {
        text.split(separator: "\n", omittingEmptySubsequences: false).count
    }

    private static func markInvisibles(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if hides(scalar) {
                out.append(contentsOf: String(format: "⟨U+%04X⟩", scalar.value).unicodeScalars)
            } else {
                out.append(scalar)
            }
        }
        return String(out)
    }

    /// Whether a character draws as nothing, or as something it is not.
    ///
    /// Newline and tab are kept: they are what a command or a file is made
    /// of. A lone carriage return is not, because in a terminal it sends the
    /// line back to its start and what follows writes over what came before.
    static func hides(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0A, 0x09: return false
        case 0x00...0x1F, 0x7F...0x9F: return true
        default: break
        }
        switch scalar.properties.generalCategory {
        case .format, .lineSeparator, .paragraphSeparator: return true
        default: return false
        }
    }

    private static func collapseGaps(_ line: String) -> String {
        guard line.count >= wideGap else { return line }
        var out = ""
        var gap = ""
        func flush() {
            if gap.count >= wideGap {
                out += String(localized: " ⋯ \(gap.count) spaces ⋯ ")
            } else {
                out += gap
            }
            gap = ""
        }
        for character in line {
            if character == " " || character == "\t" {
                gap.append(character)
            } else {
                // Leading indentation is the code's own; only a gap after
                // something is a gap.
                if out.isEmpty && !gap.isEmpty && gap.count < wideGap * 2 {
                    out = gap
                    gap = ""
                }
                flush()
                out.append(character)
            }
        }
        flush()
        return out
    }

    // MARK: - Which file, and what kind of change

    /// The top of a file card: the change in words, the file, and where it is.
    public struct FileHeading: Equatable, Sendable {
        public enum Change: Equatable, Sendable {
            /// Part of a file is replaced (Edit), `count` times (MultiEdit).
            case edit(count: Int)
            /// The whole of a file that is there is written over (Write).
            case replace
            /// A file that is not there yet is made (Write).
            case create
            /// A whole file is written and whether it is there is not known.
            case write
        }

        public let change: Change
        /// The file's own name, `Cart.swift`.
        public let fileName: String
        /// The folder it is in: from the project's folder when it is inside
        /// it (`src/checkout/`, empty at the top), otherwise the whole folder
        /// with the home folder as `~` (`~/`, `/etc/`).
        public let folder: String
        /// The file is not inside the session's project folder. Said on the
        /// card, because a write to `~/.zshrc` and one to `src/a.swift`
        /// looked the same.
        public let outsideProject: Bool

        /// "Edit Cart.swift", "Replace Cart.swift", "Create Cart.swift".
        public var title: String {
            switch change {
            case .edit: String(localized: "Edit \(fileName)")
            case .replace: String(localized: "Replace \(fileName)")
            case .create: String(localized: "Create \(fileName)")
            case .write: String(localized: "Write \(fileName)")
            }
        }

        /// What the change does to the file, in a few words.
        public var effect: String {
            switch change {
            case let .edit(count) where count > 1: String(localized: "\(count) changes in the file")
            case .edit: String(localized: "Changes part of the file")
            case .replace: String(localized: "Rewrites the whole file")
            case .create: String(localized: "New file")
            case .write: String(localized: "Writes the whole file")
            }
        }

        /// Where, as the card's second line says it: "src/checkout/", "the
        /// project's top folder", or the folder outside it.
        public var place: String {
            if !outsideProject && folder.isEmpty { return String(localized: "Top folder of the project") }
            return folder
        }
    }

    /// The heading for a file tool's request, or nil for any other.
    ///
    /// - Parameters:
    ///   - projectRoot: the session's folder, when it has one.
    ///   - home: the home folder, to shorten paths outside the project.
    ///   - fileExists: whether the file is already there, asked by the
    ///     caller (this stays free of the disk). Nil when not known.
    public static func fileHeading(for request: PermissionRequest, projectRoot: String?,
                                   home: String, fileExists: Bool?) -> FileHeading? {
        guard ["Edit", "Write", "MultiEdit"].contains(request.toolName),
              let path = request.target, path.hasPrefix("/") else { return nil }
        // `..` is resolved first, so `<project>/../.zshrc` is outside it.
        let url = URL(fileURLWithPath: path).standardized
        let file = url.path
        let directory = url.deletingLastPathComponent().path
        let change: FileHeading.Change
        switch request.toolName {
        case "Write":
            switch fileExists {
            case true?: change = .replace
            case false?: change = .create
            case nil: change = .write
            }
        default:
            change = .edit(count: max(request.changes?.count ?? 1, 1))
        }

        if let root = projectRoot.map({ URL(fileURLWithPath: $0).standardized.path }),
           root != "/", file.hasPrefix(root.hasSuffix("/") ? root : root + "/") {
            let relative = String(directory.dropFirst(root.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return FileHeading(change: change, fileName: url.lastPathComponent,
                               folder: relative.isEmpty ? "" : relative + "/", outsideProject: false)
        }
        return FileHeading(change: change, fileName: url.lastPathComponent,
                           folder: abbreviated(directory, home: home), outsideProject: projectRoot != nil)
    }

    private static func abbreviated(_ directory: String, home: String) -> String {
        let home = home.hasSuffix("/") ? String(home.dropLast()) : home
        if !home.isEmpty, directory == home { return "~/" }
        if !home.isEmpty, directory.hasPrefix(home + "/") {
            return "~" + directory.dropFirst(home.count) + "/"
        }
        return directory == "/" ? "/" : directory + "/"
    }

    // MARK: - The change, line by line

    /// One line of the change as the card draws it.
    public struct ChangeLine: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            /// Taken out ("−").
            case removed
            /// Put in ("+").
            case added
            /// The whole text of a file written from nothing, or a cell: no
            /// sign, because there is nothing it replaces.
            case content
            /// Between two changes of one MultiEdit.
            case gap
        }

        public let kind: Kind
        public let text: String

        public init(_ kind: Kind, _ text: String) {
            self.kind = kind
            self.text = text
        }
    }

    /// Every change in the request as lines, old text first, each made
    /// `visible`. Empty when the request carries no text change.
    public static func changeLines(for request: PermissionRequest) -> [ChangeLine] {
        let changes = request.changes ?? request.diff.map { [TextChange(old: nil, new: $0)] } ?? []
        var lines: [ChangeLine] = []
        for (index, change) in changes.enumerated() {
            if index > 0 { lines.append(ChangeLine(.gap, "")) }
            if let old = change.old, !old.isEmpty {
                lines += split(visible(old)).map { ChangeLine(.removed, $0) }
                if !change.new.isEmpty {
                    lines += split(visible(change.new)).map { ChangeLine(.added, $0) }
                }
            } else {
                lines += split(visible(change.new)).map { ChangeLine(.content, $0) }
            }
        }
        return lines
    }

    private static func split(_ text: String) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }
}
