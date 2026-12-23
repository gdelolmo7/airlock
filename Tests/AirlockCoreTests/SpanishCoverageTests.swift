import XCTest

/// Every sentence the app shows has its Spanish (SET-01).
///
/// The string catalogue (`Resources/Localizable.xcstrings`) is kept by hand:
/// there is no Xcode project to extract keys on build. So a new
/// `Text("Something")` with no row in the catalogue is drawn in English on a
/// Spanish Mac, and nothing said so. 144 sentences had piled up that way by
/// 2026-12-20, whole Settings pages among them.
///
/// Two checks:
/// - every key in the catalogue has a Spanish value;
/// - every string literal the source hands to something that looks it up in
///   the catalogue (`Text(`, `Button(`, `String(localized:)`, a `.help(`, a
///   Settings row, any function of ours whose parameter is a
///   `LocalizedStringKey`…) is a key of the catalogue.
///
/// The second is a scan of the source, like `HouseWordsTests`: it finds the
/// call a literal sits in and the argument label it has, so a ternary inside
/// `Text(` counts and a log line never does. Interpolations and format
/// specifiers both fold to one placeholder, so `"\(n) files"` matches the
/// key `"%lld files"`. Measured against the compiler's own extraction
/// (`-emit-localized-strings`) on 2026-12-21, it found every missing key the
/// compiler did that sits at a call site. It misses a literal returned from a
/// helper typed `LocalizedStringKey` far from where it is drawn: a fence, not
/// a proof.
///
/// AppKit takes plain `String`s, so a literal handed to a menu item or an
/// alert is never looked up at all: those must go through
/// `String(localized:)`, and the scan says so.
final class SpanishCoverageTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // AirlockCoreTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // repo root

    /// The targets whose words reach a person. The state gallery is ours
    /// (row titles naming states), and the vendored kit is somebody else's.
    static let scanned = ["Sources/AirlockApp", "Sources/AirlockCore", "Sources/AirlockWidgets"]

    // MARK: - The catalogue

    func testEveryKeyInTheCatalogueHasSpanish() throws {
        let catalogue = try Self.catalogue()
        var missing: [String] = []
        for (key, entry) in catalogue where Self.hasWords(Self.folded(catalogueKey: key)) {
            if Self.spanish(entry)?.isEmpty ?? true { missing.append(key) }
        }
        XCTAssertGreaterThan(catalogue.count, 2000, "the catalogue was not read")
        XCTAssertTrue(missing.isEmpty, """
            Keys in Localizable.xcstrings with no Spanish value:
            \(missing.sorted().joined(separator: "\n"))
            """)
    }

    // MARK: - The source

    func testEveryStringTheSourceShowsHasSpanish() throws {
        let catalogue = try Self.catalogue()
        var spanishFor: [String: Bool] = [:]
        for (key, entry) in catalogue {
            let folded = Self.folded(catalogueKey: key)
            spanishFor[folded] = (spanishFor[folded] ?? false) || !(Self.spanish(entry)?.isEmpty ?? true)
        }

        let files = try Self.sourceFiles()
        let calls = LocalisedCalls(declaredIn: files)
        var found = 0
        var missing: [String] = []
        var unwrapped: [String] = []
        for file in files {
            for literal in SwiftLiterals(file.text).literals {
                switch calls.kind(of: literal, in: file.name) {
                case .lookedUp:
                    let folded = Self.folded(literal: literal.body)
                    guard Self.hasWords(folded) else { continue }
                    found += 1
                    if spanishFor[folded] != true {
                        missing.append("\(file.name):\(literal.line): \"\(literal.body)\"")
                    }
                case .appKit:
                    guard Self.hasWords(Self.folded(literal: literal.body)),
                          !Self.brandNames.contains(literal.body) else { continue }
                    unwrapped.append("\(file.name):\(literal.line): \"\(literal.body)\"")
                case .notShown:
                    continue
                }
            }
        }

        XCTAssertGreaterThan(found, 2000, "the scan found almost nothing — it has stopped working")
        XCTAssertTrue(missing.isEmpty, """
            Shown in the app with no Spanish in Resources/Localizable.xcstrings. \
            Add each as a key with its "es" value, in the app's tone:
            \(missing.joined(separator: "\n"))
            """)
        XCTAssertTrue(unwrapped.isEmpty, """
            A plain string handed to AppKit is never translated. \
            Wrap it in String(localized:) and give it its Spanish:
            \(unwrapped.joined(separator: "\n"))
            """)
    }

    /// Names that read the same in every language.
    static let brandNames: Set<String> = ["Airlock"]

    // MARK: - The scanner itself

    func testTheScannerFindsWhatIsLookedUp() {
        let source = #"""
        struct Row: View {
            init(_ title: LocalizedStringKey, detail: LocalizedStringKey, symbol: String) {}
        }
        func body() {
            Text("Shown")  // "a comment"
            Text(verbatim: "Not looked up")
            Button(done ? "Mark as not done" : "Mark as done") {}
            log.notice("never shown \(x)")
            Row("Row title", detail: "Row detail", symbol: "star.fill")
            let s = String(localized: "\(count) files kept")
            HoverTrace.note("no")
            item.help(isOn ? "Turn off" : "Turn on")
                .accessibilityAction(named: "Edit this line") {}
            Text("\(a ? "inner" : "other") outer")
            let menu = NSMenuItem(title: "Quit Airlock", action: nil, keyEquivalent: "q")
            alert.messageText = "Delete it?"
            /* Text("in a block comment") */
            let raw = #"Text("in a raw string")"#
        }
        """#
        let file = SourceFile(name: "Sample.swift", text: source)
        let calls = LocalisedCalls(declaredIn: [file])
        var looked: [String] = [], appKit: [String] = []
        for literal in SwiftLiterals(source).literals {
            switch calls.kind(of: literal, in: file.name) {
            case .lookedUp: looked.append(literal.body)
            case .appKit: appKit.append(literal.body)
            case .notShown: break
            }
        }
        XCTAssertEqual(looked, [
            "Shown", "Mark as not done", "Mark as done", "Row title", "Row detail",
            #"\(count) files kept"#, "Turn off", "Turn on", "Edit this line", #"\(a ? "inner" : "other") outer"#,
        ])
        XCTAssertEqual(appKit, ["Quit Airlock", "Delete it?"])
    }

    func testInterpolationsAndSpecifiersFoldTheSame() {
        XCTAssertEqual(Self.folded(literal: #"\(n) files, \(f(x)) left"#),
                       Self.folded(catalogueKey: "%lld files, %@ left"))
        XCTAssertEqual(Self.folded(literal: #"\(p)% of about 8 MB"#),
                       Self.folded(catalogueKey: "%lld%% of about 8 MB"))
        XCTAssertEqual(Self.folded(literal: #"Say \u{201C}hi\u{201D}\n"#),
                       Self.folded(catalogueKey: "Say \u{201C}hi\u{201D}\n"))
        XCTAssertEqual(Self.folded(literal: #"\(a) of \(b)"#), Self.folded(catalogueKey: "%1$@ of %2$@"))
        XCTAssertFalse(Self.hasWords(Self.folded(catalogueKey: "+%lld")))
    }

    // MARK: - Helpers

    struct SourceFile {
        let name: String
        let text: String
    }

    static func sourceFiles() throws -> [SourceFile] {
        var files: [SourceFile] = []
        for dir in scanned {
            let base = root.appendingPathComponent(dir)
            let walk = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil)
            while let url = walk?.nextObject() as? URL {
                guard url.pathExtension == "swift", !url.path.contains("/StateGallery/") else { continue }
                let text = try String(contentsOf: url, encoding: .utf8)
                let name = String(url.path.dropFirst(root.path.count + 1))
                files.append(SourceFile(name: name, text: text))
            }
        }
        return files.sorted { $0.name < $1.name }
    }

    static func catalogue() throws -> [String: [String: Any]] {
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/Localizable.xcstrings"))
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap(json["strings"] as? [String: [String: Any]])
    }

    /// The Spanish of an entry: its plain value, or the first of its plural
    /// forms.
    static func spanish(_ entry: [String: Any]) -> String? {
        guard let es = (entry["localizations"] as? [String: Any])?["es"] as? [String: Any] else { return nil }
        return firstValue(es)
    }

    private static func firstValue(_ node: [String: Any]) -> String? {
        if let unit = node["stringUnit"] as? [String: Any] { return unit["value"] as? String }
        for key in ["variations", "substitutions"] {
            guard let nested = node[key] as? [String: Any] else { continue }
            for case let child as [String: Any] in nested.values {
                if let value = firstValue(child) { return value }
                for case let grandchild as [String: Any] in child.values {
                    if let value = firstValue(grandchild) { return value }
                }
            }
        }
        return nil
    }

    static let placeholder: Character = "\u{1}"

    static let specifier = try! NSRegularExpression(
        pattern: #"%(\d+\$)?[-+0#]*\d*(\.\d+)?(lld|llu|ld|lu|hd|d|i|u|@|lf|f|e|g|x|X|s)"#)

    /// A catalogue key with each format specifier as one placeholder.
    static func folded(catalogueKey key: String) -> String {
        let escaped = key.replacingOccurrences(of: "%%", with: "\u{2}")
        let range = NSRange(escaped.startIndex..., in: escaped)
        let swapped = specifier.stringByReplacingMatches(in: escaped, range: range, withTemplate: "\u{1}")
        return swapped.replacingOccurrences(of: "\u{2}", with: "%")
    }

    /// A literal's text as the catalogue sees it: escapes read, each
    /// interpolation one placeholder.
    static func folded(literal body: String) -> String {
        var out = ""
        var chars = Array(body)[...]
        while let c = chars.popFirst() {
            guard c == "\\", let next = chars.popFirst() else { out.append(c); continue }
            switch next {
            case "(":
                var depth = 1
                while depth > 0, let d = chars.popFirst() {
                    if d == "(" { depth += 1 } else if d == ")" { depth -= 1 }
                }
                out.append(placeholder)
            case "\n": continue  // a line continued in a multi-line literal
            case "n": out.append("\n")
            case "t": out.append("\t")
            case "0": out.append("\0")
            case "u":
                guard chars.first == "{", let close = chars.firstIndex(of: "}") else { out.append("u"); continue }
                let hex = String(chars[chars.index(after: chars.startIndex)..<close])
                if let scalar = UInt32(hex, radix: 16).flatMap(Unicode.Scalar.init) { out.append(Character(scalar)) }
                chars = chars[chars.index(after: close)...]
            default: out.append(next)
            }
        }
        return folded(catalogueKey: out)
    }

    /// Two letters in a row once placeholders are gone: a word somebody
    /// reads. "•", "+%lld" and "%@ → %@" read the same in every language.
    static func hasWords(_ folded: String) -> Bool {
        var run = 0
        for c in folded where c != placeholder {
            run = c.isLetter ? run + 1 : 0
            if run >= 2 { return true }
        }
        return false
    }
}

// MARK: - Reading Swift

/// One string literal in a file, and the call it is an argument of.
struct SwiftLiteral {
    /// The text between the quotes, as written (escapes and interpolations
    /// untouched).
    let body: String
    let line: Int
    /// The innermost call around it, `nil` when it sits in a closure, an
    /// array or no call at all.
    let callee: String?
    /// Whether the call is written `x.callee(` (a method on something).
    let qualified: Bool
    let label: String?
    let argument: Int
    /// The code just before it on its line, for `x.messageText = "…"` and
    /// `let t: LocalizedStringResource = "…"`.
    let before: String
}

/// Swift's string literals with the call each sits in. Comments, raw and
/// multi-line strings are read as Swift reads them; literals inside an
/// interpolation are part of the outer one and not listed.
struct SwiftLiterals {
    private(set) var literals: [SwiftLiteral] = []

    private struct Frame {
        var callee: String?
        var qualified: Bool
        var label: String?
        var argument = 0
        var startOfArgument = true
    }

    init(_ text: String) {
        let b = Array(text.utf8)
        let n = b.count
        var i = 0
        var line = 1
        var lineStart = 0
        var stack: [Frame] = []

        func isIdent(_ c: UInt8) -> Bool {
            (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c == 95
        }
        func previousNonSpace(_ j: Int) -> UInt8? {
            var k = j - 1
            while k >= 0, b[k] == 32 || b[k] == 9 || b[k] == 10 || b[k] == 13 { k -= 1 }
            return k >= 0 ? b[k] : nil
        }

        /// Skips a string starting at `i` (which is at `#`… or `"`), returns
        /// the body's byte range and moves `i` past the end.
        func skipString(_ i: inout Int, _ line: inout Int, _ lineStart: inout Int) -> Range<Int> {
            var hashes = 0
            while i < n, b[i] == 35 { hashes += 1; i += 1 }
            let multi = i + 2 < n && b[i] == 34 && b[i + 1] == 34 && b[i + 2] == 34
            i += multi ? 3 : 1
            let start = i
            while i < n {
                let c = b[i]
                if c == 10 { line += 1; lineStart = i + 1 }
                if c == 92 {
                    // An escape counts only with as many #s as the opening.
                    var k = i + 1, h = 0
                    while k < n, b[k] == 35, h < hashes { h += 1; k += 1 }
                    if h == hashes, k < n {
                        if b[k] == 40 {
                            // Interpolation: skip to the matching paren,
                            // strings inside included.
                            i = k + 1
                            var depth = 1
                            while i < n, depth > 0 {
                                if b[i] == 34 || (b[i] == 35 && i + 1 < n && (b[i + 1] == 34 || b[i + 1] == 35)) {
                                    _ = skipString(&i, &line, &lineStart)
                                    continue
                                }
                                if b[i] == 40 { depth += 1 } else if b[i] == 41 { depth -= 1 }
                                if b[i] == 10 { line += 1; lineStart = i + 1 }
                                i += 1
                            }
                            continue
                        }
                        i = k + 1
                        continue
                    }
                }
                if c == 34 {
                    let closes = multi ? (i + 2 < n && b[i + 1] == 34 && b[i + 2] == 34) : true
                    if closes {
                        var k = i + (multi ? 3 : 1), h = 0
                        while k < n, b[k] == 35, h < hashes { h += 1; k += 1 }
                        if h == hashes {
                            let end = i
                            i = k
                            return start..<end
                        }
                    }
                }
                if !multi, hashes == 0, c == 10 { return start..<i }
                i += 1
            }
            return start..<n
        }

        while i < n {
            let c = b[i]
            // Comments.
            if c == 47, i + 1 < n, b[i + 1] == 47 {
                while i < n, b[i] != 10 { i += 1 }
                continue
            }
            if c == 47, i + 1 < n, b[i + 1] == 42 {
                var depth = 1
                i += 2
                while i < n, depth > 0 {
                    if b[i] == 47, i + 1 < n, b[i + 1] == 42 { depth += 1; i += 2; continue }
                    if b[i] == 42, i + 1 < n, b[i + 1] == 47 { depth -= 1; i += 2; continue }
                    if b[i] == 10 { line += 1; lineStart = i + 1 }
                    i += 1
                }
                continue
            }
            // Strings.
            if c == 34 || (c == 35 && i + 1 < n && (b[i + 1] == 34 || b[i + 1] == 35)) {
                var hashEnd = i
                while hashEnd < n, b[hashEnd] == 35 { hashEnd += 1 }
                if hashEnd < n, b[hashEnd] == 34 {
                    let startLine = line
                    let before = String(decoding: b[lineStart..<i], as: UTF8.self)
                    let isMulti = hashEnd + 2 < n && b[hashEnd + 1] == 34 && b[hashEnd + 2] == 34
                    let range = skipString(&i, &line, &lineStart)
                    var body = String(decoding: b[range], as: UTF8.self)
                    if isMulti { body = Self.unindented(body) }
                    let frame = stack.last
                    literals.append(SwiftLiteral(
                        body: body, line: startLine,
                        callee: frame?.callee, qualified: frame?.qualified ?? false,
                        label: frame?.label, argument: frame?.argument ?? 0, before: before))
                    if !stack.isEmpty { stack[stack.count - 1].startOfArgument = false }
                    continue
                }
            }
            if c == 10 { line += 1; lineStart = i + 1; i += 1; continue }
            if c == 32 || c == 9 || c == 13 { i += 1; continue }

            if isIdent(c) {
                let start = i
                while i < n, isIdent(b[i]) { i += 1 }
                let isNumber = b[start] >= 48 && b[start] <= 57
                // `label:` at the start of an argument (not `::`, not a ternary).
                var k = i
                while k < n, b[k] == 32 { k += 1 }
                if !isNumber, let top = stack.last, top.startOfArgument,
                   k < n, b[k] == 58, !(k + 1 < n && b[k + 1] == 58) {
                    stack[stack.count - 1].label = String(decoding: b[start..<i], as: UTF8.self)
                    i = k + 1
                    continue
                }
                if !stack.isEmpty { stack[stack.count - 1].startOfArgument = false }
                continue
            }

            switch c {
            case 40:  // (
                // The name right before the paren, past a generic list.
                var callee: String?
                var qualified = false
                var k = i - 1
                while k >= 0, b[k] == 32 { k -= 1 }
                if k >= 0, b[k] == 62 {  // >
                    var depth = 0
                    while k >= 0 {
                        if b[k] == 62 { depth += 1 } else if b[k] == 60 { depth -= 1; if depth == 0 { break } }
                        k -= 1
                    }
                    k -= 1
                }
                let end = k + 1
                while k >= 0, isIdent(b[k]) { k -= 1 }
                if end > k + 1, !(b[k + 1] >= 48 && b[k + 1] <= 57) {
                    callee = String(decoding: b[(k + 1)..<end], as: UTF8.self)
                    qualified = previousNonSpace(k + 1) == 46
                }
                if !stack.isEmpty { stack[stack.count - 1].startOfArgument = false }
                stack.append(Frame(callee: callee, qualified: qualified, label: nil))
            case 91, 123:  // [ {
                if !stack.isEmpty { stack[stack.count - 1].startOfArgument = false }
                stack.append(Frame(callee: nil, qualified: false, label: nil))
            case 41, 93, 125:  // ) ] }
                if !stack.isEmpty { stack.removeLast() }
            case 44:  // ,
                if !stack.isEmpty {
                    stack[stack.count - 1].argument += 1
                    stack[stack.count - 1].label = nil
                    stack[stack.count - 1].startOfArgument = true
                }
            default:
                if !stack.isEmpty, c != 46 { stack[stack.count - 1].startOfArgument = false }
            }
            i += 1
        }
    }
}

extension SwiftLiterals {
    /// A multi-line literal's text as Swift reads it: the first and last
    /// line breaks and the closing delimiter's indentation gone. A `\` at a
    /// line's end stays, for `folded(literal:)` to join the lines.
    static func unindented(_ body: String) -> String {
        var lines = body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.count >= 2 else { return body }
        let indent = lines.removeLast()
        if lines.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeFirst() }
        return lines.map { $0.hasPrefix(indent) ? String($0.dropFirst(indent.count)) : $0 }
            .joined(separator: "\n")
    }
}

/// Which calls look their string argument up in the catalogue.
struct LocalisedCalls {
    enum Kind { case lookedUp, appKit, notShown }

    private struct Slot: Hashable {
        let callee: String
        let label: String?
        /// For an unlabelled argument, its place; ignored for a labelled one.
        let argument: Int
    }

    /// SwiftUI's own: the first, unlabelled argument is a `LocalizedStringKey`.
    static let swiftUI: Set<String> = [
        "Text", "Button", "Label", "Toggle", "Picker", "Menu", "Section", "TextField", "SecureField",
        "LabeledContent", "Link", "GroupBox", "DisclosureGroup", "Stepper", "ControlGroup",
        "help", "accessibilityLabel", "accessibilityHint", "accessibilityValue", "navigationTitle",
        "confirmationDialog", "alert", "LocalizedStringKey", "LocalizedStringResource",
        // Ours, but called as a modifier like `.help`, which it replaces in the notch.
        "notchHint",
    ]

    /// SwiftUI's own, labelled.
    static let swiftUILabelled: Set<String> = ["accessibilityAction named", "searchable prompt"]

    /// AppKit's plain-`String` titles.
    static let appKitSlots: [(callee: String, label: String?)] = [
        ("NSMenuItem", "title"), ("NSMenu", "title"), ("addItem", "withTitle"), ("addButton", "withTitle"),
        ("NSButton", "title"), ("NSTextField", "labelWithString"), ("setAccessibilityLabel", nil),
    ]
    static let appKitAssigned = try! NSRegularExpression(
        pattern: #"\.(messageText|informativeText|title|toolTip|placeholderString|prompt)\s*=\s*$"#)
    static let typedAsKey = try! NSRegularExpression(
        pattern: #":\s*(LocalizedStringKey|LocalizedStringResource)\??\s*=\s*$"#)

    private var global: Set<Slot> = []
    private var perFile: [String: Set<Slot>] = [:]

    /// Learns every `func`/`init` of ours with a `LocalizedStringKey` (or
    /// `LocalizedStringResource`) parameter. A private one counts only in its
    /// own file, and a lower-case function only when called unqualified, so
    /// `HoverTrace.note("…")` is never mistaken for a view's `note(_:)`.
    init(declaredIn files: [SpanishCoverageTests.SourceFile]) {
        let decl = try! NSRegularExpression(
            pattern: #"(?:(private|fileprivate)\s+)?(?:static\s+)?(?:func\s+(\w+)|(init))\s*(?:<[^>]*>)?\s*\(([^()]*(?:\([^()]*\)[^()]*)*)\)"#)
        let typeDecl = try! NSRegularExpression(pattern: #"\b(?:struct|class|enum|extension)\s+(\w+)"#)
        for file in files where file.text.contains("LocalizedString") {
            let text = file.text as NSString
            let types = typeDecl.matches(in: file.text, range: NSRange(location: 0, length: text.length))
            // Brace depth at each UTF-16 offset, so an `init` belongs to the
            // type whose body it is in, not a type nested above it.
            lazy var depth: [Int] = {
                var depth = [Int](repeating: 0, count: text.length + 1)
                var level = 0
                for (offset, unit) in file.text.utf16.enumerated() {
                    depth[offset] = level
                    if unit == 123 { level += 1 } else if unit == 125 { level -= 1 }
                }
                return depth
            }()
            for match in decl.matches(in: file.text, range: NSRange(location: 0, length: text.length)) {
                let params = text.substring(with: match.range(at: 4))
                guard params.contains("LocalizedString") else { continue }
                let name: String
                if match.range(at: 2).location != NSNotFound {
                    name = text.substring(with: match.range(at: 2))
                } else {
                    let inside = depth[match.range.location] - 1
                    guard let owner = types.last(where: {
                        $0.range.location < match.range.location && depth[$0.range.location] == inside
                    }) else { continue }
                    name = text.substring(with: owner.range(at: 1))
                }
                let isPrivate = match.range(at: 1).location != NSNotFound
                for (index, param) in Self.split(params).enumerated() {
                    guard let colon = param.firstIndex(of: ":") else { continue }
                    let type = param[param.index(after: colon)...]
                    guard type.contains("LocalizedStringKey") || type.contains("LocalizedStringResource") else { continue }
                    let names = param[..<colon].split(separator: " ").map(String.init)
                        .filter { !["inout", "@escaping", "isolated"].contains($0) }
                    guard let external = names.first else { continue }
                    let slot = external == "_" ? Slot(callee: name, label: nil, argument: index)
                        : Slot(callee: name, label: external, argument: 0)
                    if isPrivate { perFile[file.name, default: []].insert(slot) } else { global.insert(slot) }
                }
            }
        }
    }

    private static func split(_ params: String) -> [String] {
        var parts: [String] = [], current = "", depth = 0
        for c in params {
            if c == "(" || c == "<" || c == "[" { depth += 1 }
            if c == ")" || c == ">" || c == "]" { depth -= 1 }
            if c == ",", depth == 0 { parts.append(current); current = ""; continue }
            current.append(c)
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty { parts.append(current) }
        return parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    func kind(of literal: SwiftLiteral, in file: String) -> Kind {
        let before = literal.before
        let range = NSRange(before.startIndex..., in: before)
        if before.contains("LocalizedString"), Self.typedAsKey.firstMatch(in: before, range: range) != nil {
            return .lookedUp
        }
        // `x == "output" ? … : …` compares; it shows nothing.
        let code = before.trimmingCharacters(in: .whitespaces)
        if code.hasSuffix("==") || code.hasSuffix("!=") || code.hasSuffix("case") { return .notShown }
        guard let callee = literal.callee else {
            guard before.contains("=") else { return .notShown }
            return Self.appKitAssigned.firstMatch(in: before, range: range) != nil ? .appKit : .notShown
        }
        if callee == "String", literal.label == "localized" { return .lookedUp }
        if Self.appKitSlots.contains(where: { $0.callee == callee && $0.label == literal.label }) { return .appKit }
        if Self.swiftUI.contains(callee), literal.label == nil, literal.argument == 0 { return .lookedUp }
        if let label = literal.label, Self.swiftUILabelled.contains("\(callee) \(label)") { return .lookedUp }
        // Ours: a capitalised type's init anywhere; a lower-case function
        // only unqualified (or on self).
        let isType = callee.first?.isUppercase ?? false
        let slot = literal.label.map { Slot(callee: callee, label: $0, argument: 0) }
            ?? Slot(callee: callee, label: nil, argument: literal.argument)
        let known = global.contains(slot) || perFile[file]?.contains(slot) == true
        guard known else { return .notShown }
        if !isType, literal.qualified { return .notShown }
        return .lookedUp
    }
}
