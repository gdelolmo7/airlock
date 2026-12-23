import CryptoKit
import Foundation

/// The part of a Free call past the notes limit: still heard, kept on this
/// Mac for a week, and unreadable there until the plan is Pro.
///
/// Hiding the words on screen would not be enough, since a call is plain
/// text on disk. So each line is sealed with a key made for the call, and
/// that key is sealed in turn to the server's public key (HPKE). Only the
/// server can open it, and it does so only for a paid licence on the Mac
/// that kept the call, before `keptUntil` (`CallUnlockWire`). The plain key
/// lives in memory while the call is heard, and nowhere else. The words
/// themselves never leave the Mac: the server is sent the sealed key alone.
///
/// Speaker and times stay in plain view, so a switch of language can still
/// replace one side's lines and the transcript can say how much is waiting.
public struct LockedPart: Codable, Equatable, Sendable {
    /// One locked line: who and when, and the line itself sealed.
    public struct Line: Codable, Equatable, Sendable {
        public var speaker: MeetingSpeaker
        public var start: TimeInterval
        public var end: TimeInterval
        /// The `MeetingSegment` as JSON, sealed with the call's key
        /// (ChaCha20-Poly1305, combined), in base64.
        public var sealed: String
        /// Which key sealed it: nil for the part's `key`, n for
        /// `moreKeys[n - 1]`.
        public var keyIndex: Int?

        public init(speaker: MeetingSpeaker, start: TimeInterval, end: TimeInterval, sealed: String,
                    keyIndex: Int? = nil) {
            self.speaker = speaker
            self.start = start
            self.end = end
            self.sealed = sealed
            self.keyIndex = keyIndex
        }
    }

    /// The call's key, sealed to the server's public key.
    public struct SealedKey: Codable, Equatable, Sendable {
        /// HPKE's encapsulated key, in base64.
        public var encapsulated: String
        /// The call's key, sealed, in base64.
        public var sealed: String

        public init(encapsulated: String, sealed: String) {
            self.encapsulated = encapsulated
            self.sealed = sealed
        }
    }

    /// Seconds from the start of the call where the lock begins.
    public var from: TimeInterval
    /// The end of the week the part is kept: removed then, and the server
    /// opens its key no later. Whole seconds, since it is part of what the
    /// key was sealed with and must read back the same from the file.
    public var keptUntil: Date
    /// The Mac the call was heard on (`MachineIdentity`), part of what the
    /// key was sealed with: the server opens it only for a licence on this
    /// Mac. Nil where the Mac can't be told.
    public var machine: String?
    /// Nil once the part is removed.
    public var key: SealedKey?
    /// Keys made after the first, each sealed the same way: the app was
    /// relaunched while the call went on (a crash, an update), and the
    /// first key had gone with it, since it lived in memory only. Each
    /// line says which key sealed it (`Line.keyIndex`). Nil on a part heard
    /// in one go, and once the part is removed.
    public var moreKeys: [SealedKey]?
    /// In time order.
    public private(set) var lines: [Line]
    /// When the week ran out and the lines were removed.
    public var removedAt: Date?
    /// Why a paid plan hasn't opened it, as last found (`CallUnlock.Problem`):
    /// the call's page says it instead of "Pro opens them". Nil until a
    /// paid plan has asked and been refused or not answered.
    public var problem: CallUnlock.Problem?
    /// When the Mac said the part goes tomorrow (`CallUnlock.warns`), so it
    /// says so once, and says nothing more when it goes.
    public var warnedAt: Date?

    public init(from: TimeInterval, keptUntil: Date, machine: String?, key: SealedKey?,
                lines: [Line] = [], removedAt: Date? = nil) {
        self.from = from
        self.keptUntil = keptUntil
        self.machine = machine
        self.key = key
        self.lines = lines.sorted { $0.start < $1.start }
        self.removedAt = removedAt
    }

    /// Whether there is still something a paid plan could open.
    public func opens(at now: Date) -> Bool {
        key != nil && removedAt == nil && now < keptUntil
    }

    /// Inserted in time order, like `MeetingRecord.add`.
    public mutating func add(_ line: Line) {
        let index = lines.lastIndex { $0.start <= line.start }.map { $0 + 1 } ?? 0
        lines.insert(line, at: index)
    }

    /// One side's lines from `seam` on, taken out for others heard again in
    /// another language (`MeetingRecord.switchLanguage`).
    public mutating func removeLines(of speaker: MeetingSpeaker, from seam: TimeInterval) {
        lines.removeAll { $0.speaker == speaker && $0.start >= seam }
    }

    /// At the end of the week the lines and the key go, and only what is
    /// needed to say so stays. True when that happened now.
    @discardableResult
    public mutating func removeIfDue(at now: Date) -> Bool {
        guard removedAt == nil, now >= keptUntil else { return false }
        lines = []
        key = nil
        moreKeys = nil
        removedAt = now
        return true
    }
}

public enum CallLock {
    /// How long a locked part is kept: this many days after the day of the
    /// call, to the end of that day.
    public static let keptDays = 7
    /// A week, for sentences that say "7 days".
    public static let keptFor: TimeInterval = TimeInterval(keptDays) * 86_400

    static let suite = HPKE.Ciphersuite(kem: .Curve25519_HKDF_SHA256, kdf: .HKDF_SHA256, aead: .AES_GCM_256)
    static let info = Data("airlock call lock v1".utf8)

    /// The last second a call's locked part is kept: the end of the day a
    /// week after the call's, in the Mac's time zone (the owner's call,
    /// 2026-12-21). Every sentence names a day, never a time, so "kept until
    /// Saturday" keeps it all of Saturday; until then it went at the hour
    /// the call began, and somebody upgrading that afternoon found it gone.
    /// Whole seconds, since it is sealed into the key (`aad`). The server
    /// takes any week ending within 9 days (`worker/src/unlock.js`).
    public static func keptUntil(startedAt: Date, calendar: Calendar = .current) -> Date {
        let day = calendar.startOfDay(for: startedAt)
        guard let after = calendar.date(byAdding: .day, value: keptDays + 1, to: day) else {
            return Date(timeIntervalSince1970: (startedAt.timeIntervalSince1970 + keptFor).rounded(.down))
        }
        return Date(timeIntervalSince1970: after.timeIntervalSince1970.rounded(.down) - 1)
    }

    /// What the call's key is sealed with besides the key itself. The server
    /// builds the same from what it is sent, so changing the Mac or the date
    /// in the file makes the key impossible to open.
    public static func aad(machine: String?, keptUntil: Date) -> Data {
        Data("airlock-call-lock-v1|\(machine ?? "")|\(Int(keptUntil.timeIntervalSince1970))".utf8)
    }

    /// The server's public key, from the base64 of its 32 bytes. Nil for
    /// anything else, and Free then stops listening at its limit as before.
    public static func publicKey(_ base64: String?) -> Curve25519.KeyAgreement.PublicKey? {
        guard let text = base64?.trimmingCharacters(in: .whitespacesAndNewlines),
              let data = Data(base64Encoded: text), data.count == 32 else { return nil }
        return try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: data)
    }

    /// Seals one call's lines. Made when the lock starts and kept in memory
    /// only, for as long as the call is heard.
    public struct Sealer: Sendable {
        let key: SymmetricKey
        /// The part as it starts: no lines yet, the key sealed.
        public let part: LockedPart
        /// Where this key is in the part (`LockedPart.Line.keyIndex`).
        let index: Int

        public init(publicKey: Curve25519.KeyAgreement.PublicKey, machine: String?,
                    keptUntil: Date, from: TimeInterval) throws {
            let key = SymmetricKey(size: .bits256)
            var sender = try HPKE.Sender(recipientKey: publicKey, ciphersuite: CallLock.suite, info: CallLock.info)
            let sealed = try key.withUnsafeBytes {
                try sender.seal(Data($0), authenticating: CallLock.aad(machine: machine, keptUntil: keptUntil))
            }
            self.key = key
            self.index = 0
            self.part = LockedPart(from: from, keptUntil: keptUntil, machine: machine,
                                   key: .init(encapsulated: sender.encapsulatedKey.base64EncodedString(),
                                              sealed: sealed.base64EncodedString()))
        }

        /// A new key for a part that is already sealed, for lines heard
        /// after a relaunch: sealed to the server with the same Mac and week,
        /// so the server opens it as it opens the first. `part` has it added.
        public init(extending existing: LockedPart, publicKey: Curve25519.KeyAgreement.PublicKey) throws {
            let key = SymmetricKey(size: .bits256)
            var sender = try HPKE.Sender(recipientKey: publicKey, ciphersuite: CallLock.suite, info: CallLock.info)
            let sealed = try key.withUnsafeBytes {
                try sender.seal(Data($0), authenticating: CallLock.aad(machine: existing.machine,
                                                                       keptUntil: existing.keptUntil))
            }
            var part = existing
            part.moreKeys = (existing.moreKeys ?? []) + [.init(encapsulated: sender.encapsulatedKey.base64EncodedString(),
                                                               sealed: sealed.base64EncodedString())]
            self.key = key
            self.index = part.moreKeys?.count ?? 0
            self.part = part
        }

        public func seal(_ segment: MeetingSegment) throws -> LockedPart.Line {
            let box = try ChaChaPoly.seal(try JSONEncoder().encode(segment), using: key)
            return .init(speaker: segment.speaker, start: segment.start, end: segment.end,
                         sealed: box.combined.base64EncodedString(), keyIndex: index == 0 ? nil : index)
        }
    }

    public enum OpenError: Error, Equatable {
        case unreadable
    }

    /// The part's lines, opened with the call's key. Throws when any line
    /// doesn't open: a wrong key opens none of them.
    public static func open(_ part: LockedPart, with key: SymmetricKey) throws -> [MeetingSegment] {
        try open(part, with: [key])
    }

    /// The same for a part with more than one key (`LockedPart.moreKeys`):
    /// `keys` in the part's order, its `key` first.
    public static func open(_ part: LockedPart, with keys: [SymmetricKey]) throws -> [MeetingSegment] {
        try part.lines.map { line in
            let index = line.keyIndex ?? 0
            guard keys.indices.contains(index), let data = Data(base64Encoded: line.sealed) else {
                throw OpenError.unreadable
            }
            let plain = try ChaChaPoly.open(try ChaChaPoly.SealedBox(combined: data), using: keys[index])
            return try JSONDecoder().decode(MeetingSegment.self, from: plain)
        }
    }
}

/// Asking the server to open a locked part's key (`POST /unlock`). The token
/// proves the plan; the rest is what the key was sealed with. No words.
public enum CallUnlockWire {
    public static func requestBody(token: String, part: LockedPart) -> Data? {
        guard let key = part.key else { return nil }
        return requestBody(token: token, part: part, key: key)
    }

    /// One request for each of the part's keys, its `key` first
    /// (`LockedPart.moreKeys`). Empty once the part is removed.
    public static func requestBodies(token: String, part: LockedPart) -> [Data] {
        guard let first = part.key else { return [] }
        return ([first] + (part.moreKeys ?? [])).compactMap { requestBody(token: token, part: part, key: $0) }
    }

    private static func requestBody(token: String, part: LockedPart, key: LockedPart.SealedKey) -> Data? {
        var body: [String: Any] = ["token": token, "keptUntil": Int(part.keptUntil.timeIntervalSince1970),
                                   "enc": key.encapsulated, "key": key.sealed]
        if let machine = part.machine { body["machine"] = machine }
        return try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    /// What the server said.
    public enum Reply: Equatable, Sendable {
        /// 200: the call's key, as its 32 bytes.
        case key(Data)
        /// 401: the token wasn't accepted.
        case badToken
        /// 402: the licence isn't paid up.
        case notPaid
        /// 403: the licence is for another Mac.
        case otherMachine
        /// 410: the week is over.
        case gone
        /// 422: the key doesn't open with what was sent. Asking again won't
        /// change that.
        case wontOpen
        /// 5xx, a timeout, or an answer that can't be read: ask later.
        case unavailable

        public static func read(status: Int, body: Data) -> Reply {
            switch status {
            case 200:
                let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
                guard let text = object?["key"] as? String, let key = Data(base64Encoded: text),
                      key.count == 32 else { return .unavailable }
                return .key(key)
            case 401: return .badToken
            case 402: return .notPaid
            case 403: return .otherMachine
            case 410: return .gone
            case 400, 422: return .wontOpen
            default: return .unavailable
            }
        }

        /// For the log: the kind only, never the key.
        public var logName: String {
            switch self {
            case .key: return "opened"
            case .badToken: return "token refused"
            case .notPaid: return "not paid"
            case .otherMachine: return "other Mac"
            case .gone: return "past its week"
            case .wontOpen: return "won't open"
            case .unavailable: return "unavailable"
            }
        }
    }
}
