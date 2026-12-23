import Foundation
import Darwin

/// One process and the ones above it, read straight from the kernel.
///
/// The hook used to run `ps` over every process on the Mac, on every event, to
/// find three things about its own parents (AGT-23): its terminal, the agent
/// that ran it, and the app hosting that agent. Two runs a tool call, about a
/// tenth of a second each. Asking the kernel about the handful of processes on
/// the way up costs a few system calls instead, and gives the same fields `ps`
/// printed: parent, controlling terminal and the command line.
///
/// The bridge uses the same reading for the other side of a connection: which
/// processes the program that connected descends from (`PeerIdentity`).
public enum ProcessLineage {
    /// A process's parent, or nil when it is gone or cannot be read.
    public static func parent(of pid: Int32) -> Int32? {
        info(pid).map { $0.kp_eproc.e_ppid }
    }

    /// The processes above `pid`, nearest first, stopping before launchd.
    /// Bounded, and cycle-safe by the bound.
    public static func ancestors(of pid: Int32, maxHops: Int = 32) -> [Int32] {
        var chain: [Int32] = []
        var current = pid
        for _ in 0..<maxHops {
            guard let up = parent(of: current), up > 1, !chain.contains(up), up != pid else { break }
            chain.append(up)
            current = up
        }
        return chain
    }

    /// Whether a process with this number is running. A process of another
    /// user still counts (`EPERM`): it exists.
    public static func isAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    /// What `ps -o pid,ppid,tty,command` printed for one process.
    public static func entry(_ pid: Int32) -> ProcessSnapshot.Entry? {
        guard let info = info(pid) else { return nil }
        let ppid = info.kp_eproc.e_ppid
        let tty = terminal(info.kp_eproc.e_tdev)
        let command = commandLine(pid) ?? shortName(info)
        return ProcessSnapshot.Entry(pid: pid, ppid: ppid, tty: tty, command: command)
    }

    // MARK: - Kernel reads

    private static func info(_ pid: Int32) -> kinfo_proc? {
        guard pid > 0 else { return nil }
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
    }

    /// "/dev/ttys002", or nil for a process with no terminal, as `ps`'s "??".
    private static func terminal(_ device: dev_t) -> String? {
        guard device != dev_t(bitPattern: UInt32.max), device != 0,
              let name = devname(device, S_IFCHR) else { return nil }
        let text = String(cString: name)
        guard !text.isEmpty, text != "??" else { return nil }
        return "/dev/\(text)"
    }

    private static func shortName(_ info: kinfo_proc) -> String {
        var comm = info.kp_proc.p_comm
        return withUnsafeBytes(of: &comm) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    /// The arguments joined by spaces, as `ps`'s command column. Nil when the
    /// kernel will not say (another user's process), so the caller falls back
    /// to the short name, as `ps` does.
    private static func commandLine(_ pid: Int32) -> String? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        // The size asked for first is the system's whole argument limit; the
        // second call says how much this process actually has.
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        return parseArguments(Array(buffer.prefix(size)))
    }

    /// `KERN_PROCARGS2`'s layout: the argument count, the executable's path,
    /// padding, then that many NUL-ended arguments (the environment after
    /// them is left alone). Pure, so the parsing is tested without a process.
    static func parseArguments(_ bytes: [UInt8]) -> String? {
        let countSize = MemoryLayout<Int32>.size
        guard bytes.count > countSize else { return nil }
        let argc = bytes.prefix(countSize).withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        guard argc > 0 else { return nil }
        var index = countSize
        // The executable's path, then the NULs that pad it.
        while index < bytes.count, bytes[index] != 0 { index += 1 }
        while index < bytes.count, bytes[index] == 0 { index += 1 }
        var arguments: [String] = []
        while arguments.count < argc, index < bytes.count {
            let start = index
            while index < bytes.count, bytes[index] != 0 { index += 1 }
            arguments.append(String(decoding: bytes[start..<index], as: UTF8.self))
            index += 1
        }
        return arguments.isEmpty ? nil : arguments.joined(separator: " ")
    }
}

extension ProcessSnapshot {
    /// `pid` and the processes above it, and nothing else, read in-process:
    /// all the hook ever looked at in a full `capture()`. Nil when `pid` itself
    /// cannot be read — "no information", as `capture()`'s nil.
    public static func lineage(of pid: Int32, maxHops: Int = 16) -> ProcessSnapshot? {
        guard let first = ProcessLineage.entry(pid) else { return nil }
        var entries = [first]
        var current = first.ppid
        for _ in 0..<maxHops {
            guard current > 1, !entries.contains(where: { $0.pid == current }),
                  let next = ProcessLineage.entry(current) else { break }
            entries.append(next)
            current = next.ppid
        }
        return ProcessSnapshot(entries: entries)
    }
}
