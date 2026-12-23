import CryptoKit
import Darwin
import Foundation
import Security

/// Who is on the other end of a bridge connection, read from the kernel at
/// the moment it connected, never from anything the program says about itself
/// (AGT-18).
///
/// The hook names the agent it runs under (`HookPayload.agentPID`). Until now
/// the bridge took that on trust, so any program running as the person could
/// claim any session. With this the claim counts only when the agent really is
/// one of the connecting program's parents (`AgentBinding`).
public struct PeerIdentity: Sendable, Equatable {
    public let pid: Int32
    /// The processes above it, nearest first, launchd left out.
    public let ancestors: [Int32]

    public init(pid: Int32, ancestors: [Int32]) {
        self.pid = pid
        self.ancestors = ancestors
    }

    public func descends(from pid: Int32) -> Bool { ancestors.contains(pid) }

    /// Read off a connected socket. Nil when the kernel will not say.
    static func read(socket fd: Int32) -> PeerIdentity? {
        var pid: pid_t = 0
        var size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0, pid > 0 else { return nil }
        return PeerIdentity(pid: pid, ancestors: ProcessLineage.ancestors(of: pid))
    }
}

/// The code signature a program must carry to talk to the bridge: Airlock's
/// own (AGT-18).
///
/// **What it stops, honestly.** A same-user program can no longer open the
/// socket and write to it, which is what every script, `nc -U` or lookalike
/// binary would do. It does not stop such a program from running Airlock's
/// own hook with made-up input: the hook is a command-line tool, and anything
/// that runs as the person can run it. That is why the bridge also checks
/// that a session's agent is the hook's parent (`AgentBinding`), and limits
/// how fast sessions and cards may arrive (`BridgeLimits`). A program that can
/// do all that can also edit the agent's settings file or stop Airlock, so
/// past that point there is no same-user boundary left to defend.
///
/// Read from the kernel's audit token for the connection, so a process that
/// exits and leaves its number to another cannot be mistaken for it.
public struct PeerRequirement: Sendable, Equatable {
    /// A code-signing requirement in Apple's language.
    public let text: String

    public init(text: String) { self.text = text }

    /// What the app asks of its hook: signed by the same certificate it was.
    /// Nil, so nothing beyond the same-user check, when this process is not a
    /// signed Airlock (`swift run`, the tests, an ad-hoc package): there is no
    /// signature to compare a hook's against.
    public static func forThisApp() -> PeerRequirement? {
        guard let me = SigningFacts.ofThisProcess(), me.identifier == appIdentifier else { return nil }
        return requirement(teamID: me.teamID, leafSHA1: me.leafSHA1)
    }

    /// The app's signing identifier; the hook beside it is signed by the same
    /// certificate.
    public static let appIdentifier = "com.airlock.app"

    /// A Developer ID build is checked by its team, so any Airlock build signed
    /// by the owner passes; a dev-signed one by its exact certificate. Nil for
    /// anything else. The team must be the ten letters and digits Apple gives
    /// out, so nothing odd can reach the requirement's text.
    static func requirement(teamID: String?, leafSHA1: Data?) -> PeerRequirement? {
        if let teamID, teamID.count == 10,
           teamID.unicodeScalars.allSatisfy({ CharacterSet.uppercaseLetters.contains($0) || CharacterSet.decimalDigits.contains($0) }),
           teamID.allSatisfy(\.isASCII) {
            return PeerRequirement(text: "anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\"")
        }
        if let leafSHA1, leafSHA1.count == 20 {
            let hex = leafSHA1.map { String(format: "%02X", $0) }.joined()
            return PeerRequirement(text: "certificate leaf = H\"\(hex)\"")
        }
        return nil
    }

    /// Whether the program on the other end of `fd` meets the requirement.
    /// Any failure to tell is a no: this is only ever asked where an answer of
    /// no costs a card, never a command (the hook fails open).
    func admits(socket fd: Int32) -> Bool {
        var token = audit_token_t()
        var size = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) == 0 else { return false }
        let data = withUnsafeBytes(of: &token) { Data($0) }
        return admits(auditToken: data)
    }

    func admits(auditToken: Data) -> Bool {
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        let attributes = [kSecGuestAttributeAudit: auditToken] as CFDictionary
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess,
              let code else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }
}

/// The few facts about a signature the requirement is built from.
struct SigningFacts: Equatable {
    var identifier: String?
    var teamID: String?
    var leafSHA1: Data?

    static func ofThisProcess() -> SigningFacts? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation),
                                            &info) == errSecSuccess,
              let info = info as? [String: Any] else { return nil }
        let certificates = info[kSecCodeInfoCertificates as String] as? [SecCertificate]
        let leaf = certificates?.first.map { SecCertificateCopyData($0) as Data }
        return SigningFacts(identifier: info[kSecCodeInfoIdentifier as String] as? String,
                            teamID: info[kSecCodeInfoTeamIdentifier as String] as? String,
                            leafSHA1: leaf.map { Data(Insecure.SHA1.hash(data: $0)) })
    }
}
