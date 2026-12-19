import AirlockCore
import AppKit
import CoreAudio

/// CoreAudio's list of processes making or taking sound, and which app each
/// belongs to. Shared by per-app volume (who is playing) and the call pill
/// (who is on the microphone). Reading it needs no permission: it is a
/// property read, not a tap.
enum AudioProcesses {
    /// Every process CoreAudio knows about right now.
    static func objects() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject),
                                             &address, 0, nil, &size) == noErr else { return [] }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        guard count > 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),
                                         &address, 0, nil, &size, &objects) == noErr else { return [] }
        return objects
    }

    /// The pid's parent, for walking a helper back to the app that spawned it.
    static func parentPID(_ pid: pid_t) -> pid_t? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let parent = info.kp_eproc.e_ppid
        return parent > 0 ? parent : nil
    }

    /// Which app a sound-making process belongs to.
    ///
    /// Four attempts, cheapest and most certain first. The second is what
    /// makes Chromium browsers work: a Chrome tab's audio comes from a helper
    /// whose pid is not an application at all, but whose parent is Chrome.
    /// Verified — every `Google Chrome Helper` on this machine has the main
    /// Chrome process as its direct parent.
    ///
    /// A process that IS an application but not a regular one is not the
    /// answer yet: Discord's voice helper registers itself as a background
    /// app, and stopping there lost every Discord call. The parents and the
    /// name are asked too, and a regular app among them wins (`pickOwner`).
    ///
    /// The fourth is what makes Safari work, and every app that shows a web
    /// page of its own. WebKit plays and records in helpers
    /// (`com.apple.WebKit.GPU`) that are children of `launchd`, not of
    /// Safari, and whose name shares nothing with `com.apple.Safari`, so the
    /// first three find nobody. macOS knows which app it started each one
    /// for (`ResponsibleProcess`), and that app is the owner when it is a
    /// regular running app. Measured 2026-12-18: the helper playing a Safari
    /// tab's sound is itself listed as a background app, with Safari
    /// responsible for it. It is asked only when the first three found no
    /// regular app, never for the system's own sound processes
    /// (`AppMix.mayAskResponsible`), and when macOS has no answer there is
    /// no owner, as before: no row beats somebody else's row.
    static func owner(of pid: pid_t,
                      bundleID: String?,
                      running: [NSRunningApplication],
                      bundleIDs: [String],
                      responsiblePID: (pid_t) -> pid_t? = ResponsibleProcess.pid(for:)) -> NSRunningApplication? {
        let isRegular: (NSRunningApplication) -> Bool = { $0.activationPolicy == .regular }
        let own = running.first { $0.processIdentifier == pid }
        if let own, isRegular(own) { return own }

        var ancestors: [NSRunningApplication] = []
        var walker = pid
        // Bounded: a cycle here would hang the enumeration on the main actor,
        // and no real process tree needs more than a couple of hops.
        for _ in 0..<6 {
            guard let parent = parentPID(walker), parent > 1 else { break }
            if let app = running.first(where: { $0.processIdentifier == parent }) {
                ancestors.append(app)
                if isRegular(app) { break }
            }
            walker = parent
        }

        let named = (bundleID.map { AppMix.owningBundleIDs(forHelper: $0, among: bundleIDs) } ?? [])
            .compactMap { id in running.first { $0.bundleIdentifier == id } }
        let responsible: () -> NSRunningApplication? = {
            guard AppMix.mayAskResponsible(forHelper: bundleID),
                  let answer = responsiblePID(pid), answer != pid else { return nil }
            return running.first { $0.processIdentifier == answer }
        }
        return AppMix.pickOwner(own: own, ancestors: ancestors, named: named,
                                responsible: responsible, isRegular: isRegular)
    }

    static func string(_ object: AudioObjectID,
                       _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr
        else { return nil }
        return value as String?
    }

    static func bool(_ object: AudioObjectID,
                     _ selector: AudioObjectPropertySelector) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: selector,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr
        else { return false }
        return value != 0
    }

    static func pid(_ object: AudioObjectID) -> pid_t? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyPID,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: pid_t = -1
        var size = UInt32(MemoryLayout<pid_t>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr,
              value > 0 else { return nil }
        return value
    }
}

/// The process macOS holds responsible for another: the app a helper was
/// started on behalf of, which is how the system itself decides whose
/// microphone permission a WebKit helper is using.
///
/// The function is in libSystem but not in its public headers, so it is
/// looked up by name when first needed and never linked: on a macOS that no
/// longer has it the lookup finds nothing and every answer is nil, which
/// leaves a helper without an owner exactly as it was before this existed.
/// Reading it needs no permission.
enum ResponsibleProcess {
    private typealias Lookup = @convention(c) (pid_t) -> pid_t

    private static let lookup: Lookup? = {
        // RTLD_DEFAULT, which Swift does not import: search every loaded image.
        let everywhere = UnsafeMutableRawPointer(bitPattern: -2)
        guard let symbol = dlsym(everywhere, "responsibility_get_pid_responsible_for_pid")
        else { return nil }
        return unsafeBitCast(symbol, to: Lookup.self)
    }()

    /// The responsible process's pid, or nil when macOS has none to give
    /// (it answers below 1 for a process it does not know or may not see).
    static func pid(for pid: pid_t) -> pid_t? {
        guard let lookup else { return nil }
        let answer = lookup(pid)
        return answer > 0 ? answer : nil
    }
}
