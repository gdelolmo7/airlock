import CoreFoundation
import Foundation

/// Puts a new value into a JSON file's text by changing only the parts that
/// differ, so everything else stays byte for byte as the person wrote it.
///
/// **Why not just write the new value out.** Claude's settings used to be
/// written back whole by `JSONSerialization`: every key re-sorted, re-indented
/// in Apple's `"key" : value` style, `0.1` spelled `0.10000000000000001`. In a
/// settings file kept in a dotfiles repository that is a full-file diff at
/// Connect and another at Disconnect, and the person's own layout is gone for
/// good. Here a value that did not change keeps its own bytes; a key that went
/// is cut out with its comma; a key or list item that is new goes at the end of
/// its object or list, laid out like its neighbours. So adding Airlock's
/// entries and taking them out again gives back the original file exactly.
///
/// Arrays change only by losing items and gaining new ones at the end, which is
/// every change the installers make; anything else (a value whose type
/// changed, a list reordered, an object with a key written twice) is replaced
/// whole, which is still correct, only less tidy.
///
/// The caller has already checked that the text is valid JSON with an object
/// at the top (`ClaudeSettingsFile`); this does not second-guess it, but it
/// throws rather than guess if the text surprises it.
enum JSONTextEdit {
    struct Malformed: Error {}

    /// `original` nil (or only whitespace) means there is no file yet: the
    /// value is written out new, two-space indented like Claude's own.
    static func apply(_ value: [String: Any], to original: [UInt8]?) throws -> [UInt8] {
        guard let original, original.contains(where: { !Self.isSpace($0) }) else {
            return Writer(bytes: [], unit: Array("  ".utf8), colon: Array(": ".utf8),
                          comma: Array(", ".utf8), pretty: true).serialize(value, indent: []) + [newline]
        }
        var parser = Parser(bytes: original)
        let root = try parser.document()
        guard case .object = root.kind else { throw Malformed() }
        var writer = Writer(document: original, root: root)
        writer.change(root, to: value)
        return writer.applied()
    }

    // MARK: - Reading the text

    struct Node {
        enum Kind {
            case object([Member])
            case array([Node])
            case scalar
        }
        let kind: Kind
        /// The value's own bytes, brackets or quotes included.
        let range: Range<Int>
    }

    struct Member {
        let key: String
        let keyStart: Int
        let keyEnd: Int
        let value: Node
    }

    /// Finds where every value starts and ends. Strings are only skipped over,
    /// never decoded, except keys, which `JSONSerialization` decodes so their
    /// escapes are read exactly as it reads them.
    struct Parser {
        let bytes: [UInt8]
        var at = 0

        mutating func document() throws -> Node {
            let root = try value()
            skipSpace()
            guard at == bytes.count else { throw Malformed() }
            return root
        }

        private func peek() -> UInt8? { at < bytes.count ? bytes[at] : nil }

        private mutating func skipSpace() {
            while let byte = peek(), JSONTextEdit.isSpace(byte) { at += 1 }
        }

        private mutating func value() throws -> Node {
            skipSpace()
            guard let first = peek() else { throw Malformed() }
            let start = at
            switch first {
            case UInt8(ascii: "{"):
                at += 1
                var members: [Member] = []
                skipSpace()
                if peek() == UInt8(ascii: "}") {
                    at += 1
                    return Node(kind: .object([]), range: start..<at)
                }
                while true {
                    skipSpace()
                    guard peek() == UInt8(ascii: "\"") else { throw Malformed() }
                    let keyStart = at
                    try skipString()
                    let keyEnd = at
                    guard let key = try? JSONSerialization.jsonObject(
                        with: Data(bytes[keyStart..<keyEnd]), options: .fragmentsAllowed) as? String
                    else { throw Malformed() }
                    skipSpace()
                    guard peek() == UInt8(ascii: ":") else { throw Malformed() }
                    at += 1
                    let member = try value()
                    members.append(Member(key: key, keyStart: keyStart, keyEnd: keyEnd, value: member))
                    skipSpace()
                    if peek() == UInt8(ascii: ",") { at += 1; continue }
                    if peek() == UInt8(ascii: "}") { at += 1; break }
                    throw Malformed()
                }
                return Node(kind: .object(members), range: start..<at)
            case UInt8(ascii: "["):
                at += 1
                var elements: [Node] = []
                skipSpace()
                if peek() == UInt8(ascii: "]") {
                    at += 1
                    return Node(kind: .array([]), range: start..<at)
                }
                while true {
                    elements.append(try value())
                    skipSpace()
                    if peek() == UInt8(ascii: ",") { at += 1; continue }
                    if peek() == UInt8(ascii: "]") { at += 1; break }
                    throw Malformed()
                }
                return Node(kind: .array(elements), range: start..<at)
            case UInt8(ascii: "\""):
                try skipString()
                return Node(kind: .scalar, range: start..<at)
            default:
                while let byte = peek(), !JSONTextEdit.isSpace(byte),
                      ![UInt8(ascii: ","), UInt8(ascii: "}"), UInt8(ascii: "]"), UInt8(ascii: ":")].contains(byte) {
                    at += 1
                }
                guard at > start else { throw Malformed() }
                return Node(kind: .scalar, range: start..<at)
            }
        }

        private mutating func skipString() throws {
            at += 1
            while let byte = peek() {
                if byte == UInt8(ascii: "\\") { at += 2; continue }
                at += 1
                if byte == UInt8(ascii: "\"") { return }
            }
            throw Malformed()
        }
    }

    // MARK: - Changing it

    struct Writer {
        let bytes: [UInt8]
        /// One level of indent, the colon and the comma as this file writes
        /// them, so anything new looks like what is already there.
        let unit: [UInt8]
        let colon: [UInt8]
        let comma: [UInt8]
        /// Whether a value with nothing to copy its layout from (a new file, an
        /// empty object) is spread over lines.
        let pretty: Bool
        private var edits: [(range: Range<Int>, text: [UInt8])] = []

        init(bytes: [UInt8], unit: [UInt8], colon: [UInt8], comma: [UInt8], pretty: Bool) {
            self.bytes = bytes
            self.unit = unit
            self.colon = colon
            self.comma = comma
            self.pretty = pretty
        }

        /// Learns the layout from the top-level object's first member.
        init(document bytes: [UInt8], root: Node) {
            var unit = Array("  ".utf8)
            var colon = Array(": ".utf8)
            var pretty = true
            if case .object(let members) = root.kind, let first = members.first {
                pretty = bytes[(root.range.lowerBound + 1)..<first.keyStart].contains(newline)
                let indent = Self.lineIndent(in: bytes, before: first.keyStart)
                if pretty, !indent.isEmpty { unit = indent }
                colon = Array(bytes[first.keyEnd..<first.value.range.lowerBound])
            }
            let comma = colon.contains(UInt8(ascii: " ")) ? Array(", ".utf8) : Array(",".utf8)
            self.init(bytes: bytes, unit: unit, colon: colon, comma: comma, pretty: pretty)
        }

        func applied() -> [UInt8] {
            var result = bytes
            // Back to front, so each edit's offsets still mean what they did.
            for edit in edits.sorted(by: {
                ($0.range.lowerBound, $0.range.upperBound) > ($1.range.lowerBound, $1.range.upperBound)
            }) {
                result.replaceSubrange(edit.range, with: edit.text)
            }
            return result
        }

        private mutating func replace(_ range: Range<Int>, with text: [UInt8]) {
            edits.append((range, text))
        }

        private func decoded(_ node: Node) -> Any? {
            try? JSONSerialization.jsonObject(with: Data(bytes[node.range]), options: .fragmentsAllowed)
        }

        private static func same(_ old: Any?, _ new: Any) -> Bool {
            guard let old else { return false }
            return (old as AnyObject).isEqual(new as AnyObject)
        }

        mutating func change(_ node: Node, to new: Any) {
            if Self.same(decoded(node), new) { return }
            switch node.kind {
            case .object(let members):
                guard let object = new as? [String: Any],
                      Set(members.map(\.key)).count == members.count else { break }
                var removed = Set<Int>()
                for (index, member) in members.enumerated() {
                    if let value = object[member.key] {
                        change(member.value, to: value)
                    } else {
                        removed.insert(index)
                    }
                }
                let present = Set(members.map(\.key))
                let added = object.keys.filter { !present.contains($0) }.sorted()
                reshape(node, items: members.map { $0.keyStart..<$0.value.range.upperBound }, removed: removed,
                        adding: added.map { key in { writer, indent, pretty in
                            writer.quoted(key) + writer.colon + writer.serialize(object[key]!, indent: indent, pretty: pretty)
                        } })
                return
            case .array(let elements):
                guard let list = new as? [Any] else { break }
                // Keep their items in order where they still match, drop the
                // rest; whatever is left of the new list goes on the end.
                var next = 0
                var removed = Set<Int>()
                for (index, element) in elements.enumerated() {
                    if next < list.count, Self.same(decoded(element), list[next]) {
                        next += 1
                    } else {
                        removed.insert(index)
                    }
                }
                reshape(node, items: elements.map(\.range), removed: removed,
                        adding: list[next...].map { value in { writer, indent, pretty in
                            writer.serialize(value, indent: indent, pretty: pretty)
                        } })
                return
            case .scalar:
                break
            }
            let start = node.range.lowerBound
            replace(node.range, with: serialize(new, indent: Self.lineIndent(in: bytes, before: start),
                                                pretty: pretty))
        }

        /// Cuts `removed` out of a container and puts `adding` at its end,
        /// laid out like the items already there.
        private mutating func reshape(_ node: Node, items: [Range<Int>], removed: Set<Int>,
                                      adding: [(Writer, [UInt8], Bool) -> [UInt8]]) {
            guard !removed.isEmpty || !adding.isEmpty else { return }
            let open = node.range.lowerBound
            let close = node.range.upperBound - 1

            let spread: Bool
            let indent: [UInt8]
            var gap = comma
            if let first = items.first {
                spread = bytes[(open + 1)..<first.lowerBound].contains(newline)
                indent = spread ? Self.lineIndent(in: bytes, before: first.lowerBound) : []
                if !spread, items.count > 1,
                   let commaAt = bytes[items[0].upperBound..<items[1].lowerBound].firstIndex(of: UInt8(ascii: ",")) {
                    gap = Array(bytes[commaAt..<items[1].lowerBound])
                }
            } else {
                spread = pretty
                indent = Self.lineIndent(in: bytes, before: open) + unit
            }
            let between = spread ? [UInt8(ascii: ",")] + [newline] + indent : gap
            let texts = adding.map { $0(self, indent, spread) }

            let kept = items.indices.filter { !removed.contains($0) }
            if let last = kept.last {
                // An item before the last one kept goes with everything up to
                // the next item, its comma and the next one's indent included.
                for index in removed where index < last {
                    replace(items[index].lowerBound..<items[index + 1].lowerBound, with: [])
                }
                // Items after it go from the end of the last one kept, so its
                // own line ending stays theirs.
                let tail = items[last].upperBound..<items[items.count - 1].upperBound
                let insertion = texts.flatMap { between + $0 }
                if !tail.isEmpty || !insertion.isEmpty { replace(tail, with: insertion) }
            } else {
                let inside = (open + 1)..<close
                if texts.isEmpty {
                    replace(inside, with: [])
                } else {
                    let lead: [UInt8] = spread ? [newline] + indent : []
                    let trail: [UInt8] = spread ? [newline] + Self.lineIndent(in: bytes, before: open) : []
                    let joined = texts.enumerated().flatMap { $0.offset == 0 ? $0.element : between + $0.element }
                    replace(inside, with: lead + joined + trail)
                }
            }
        }

        // MARK: Writing new values

        func serialize(_ value: Any, indent: [UInt8]) -> [UInt8] {
            serialize(value, indent: indent, pretty: pretty)
        }

        func serialize(_ value: Any, indent: [UInt8], pretty: Bool) -> [UInt8] {
            let inner = indent + unit
            let parts: [[UInt8]]
            let brackets: (UInt8, UInt8)
            if let object = value as? [String: Any] {
                parts = object.keys.sorted().map {
                    quoted($0) + colon + serialize(object[$0]!, indent: inner, pretty: pretty)
                }
                brackets = (UInt8(ascii: "{"), UInt8(ascii: "}"))
            } else if let list = value as? [Any] {
                parts = list.map { serialize($0, indent: inner, pretty: pretty) }
                brackets = (UInt8(ascii: "["), UInt8(ascii: "]"))
            } else {
                return scalar(value)
            }
            guard !parts.isEmpty else { return [brackets.0, brackets.1] }
            if pretty {
                let joined = parts.enumerated().flatMap {
                    $0.offset == 0 ? $0.element : [UInt8(ascii: ","), newline] + inner + $0.element
                }
                return [brackets.0, newline] + inner + joined + [newline] + indent + [brackets.1]
            }
            let joined = parts.enumerated().flatMap { $0.offset == 0 ? $0.element : comma + $0.element }
            return [brackets.0] + joined + [brackets.1]
        }

        func quoted(_ text: String) -> [UInt8] { scalar(text) }

        private func scalar(_ value: Any) -> [UInt8] {
            if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
                return Array((number.boolValue ? "true" : "false").utf8)
            }
            if let data = try? JSONSerialization.data(
                withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes]) {
                return [UInt8](data)
            }
            return Array("null".utf8)
        }

        /// The spaces and tabs that start the line `offset` is on.
        static func lineIndent(in bytes: [UInt8], before offset: Int) -> [UInt8] {
            var start = offset
            while start > 0, bytes[start - 1] != newline { start -= 1 }
            var end = start
            while end < offset, bytes[end] == UInt8(ascii: " ") || bytes[end] == UInt8(ascii: "\t") { end += 1 }
            return Array(bytes[start..<end])
        }
    }

    static let newline = UInt8(ascii: "\n")

    static func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
    }
}
