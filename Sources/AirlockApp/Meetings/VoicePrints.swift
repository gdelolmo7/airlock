import AirlockCore
import CoreML
import Foundation
import Observation

/// The small voice-print model, and whether calls use it: "Remember
/// voices", off until the person turns it on, on Plus and Pro, and only
/// while voices are told apart at all (`CallVoiceModel`).
///
/// WeSpeaker's ResNet34 speaker model (pyannote), converted for Core ML by
/// Fluid Inference (CC-BY-4.0, see THIRD-PARTY-LICENSES.txt): about 8 MB,
/// not in the app. From up to ten seconds of one person talking it makes
/// 256 numbers, a voice print, that `VoiceBook` keeps and compares. A print
/// cannot be played back or turned into words.
enum VoicePrintModel {
    /// `~/Library/Application Support/Airlock/Models/voiceprints`.
    static var folder: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/Airlock/Models/voiceprints", isDirectory: true)
    }

    /// Every file the model needs, with its size and SHA-256 as measured
    /// from Fluid Inference's published copy.
    static let files: [(path: String, size: Int, sha256: String)] = [
        ("wespeaker_int8.mlmodelc/weights/weight.bin", 7_243_904,
         "34004f6798d35cad7071e2fdc67e63faaa782f53697e1cb49bcb452cf81ae151"),
        ("wespeaker_int8.mlmodelc/model.mil", 706_900,
         "2850f775d6ba659f01f616fed77ce6a45a25de3eb7e4bf3a4b07b658be4e13dd"),
        ("wespeaker_int8.mlmodelc/coremldata.bin", 359,
         "6feb2472a71fa9d8a84020c85206138a4f6261c565c9884bf518d59dd5838da7"),
        ("wespeaker_int8.mlmodelc/analytics/coremldata.bin", 243,
         "d2b1fcde6121aea3ff0e14c1dc50d09dacb0314a2e89156353c31804230a422f"),
    ]

    /// The person's switch, off until they turn it on.
    static let rememberKey = "meetings.voices.remember"
    /// Who's who asked once whether to remember voices.
    static let offeredKey = "meetings.voices.rememberOffered"

    static var isInstalled: Bool {
        CallVoiceDownload.isInstalled(files.map(CallVoiceDownload.File.init), in: folder)
    }

    static func isSwitchedOn(in settings: UserDefaults = .standard) -> Bool {
        settings.bool(forKey: rememberKey)
    }

    /// Whether a call under `plan` takes prints: voices told apart, the
    /// switch on and the model here.
    static func isOn(for plan: PlanSnapshot, in settings: UserDefaults = .standard) -> Bool {
        CallVoiceModel.isOn(for: plan, in: settings) && isSwitchedOn(in: settings) && isInstalled
    }

    static func verified() async -> Bool {
        await ModelCheck.shared.verified(files.map { ($0.path, $0.sha256) }, in: folder)
    }

    static func markVerified() async {
        await ModelCheck.shared.set(true, for: folder)
    }
}

extension CallVoiceDownload.File {
    init(_ file: (path: String, size: Int, sha256: String)) {
        self.init(path: file.path, size: file.size, sha256: file.sha256)
    }
}

/// Makes voice prints from 16 kHz mono audio. Lives inside the call's
/// `CallVoiceListener`, which is its only user.
struct VoicePrinter {
    /// The model reads ten seconds at most.
    static let longest = 160_000
    private static let frames = 589
    private let model: MLModel

    struct NoPrint: Error {}

    static func load() throws -> VoicePrinter {
        let config = MLModelConfiguration()
        config.computeUnits = .all
        let url = VoicePrintModel.folder.appendingPathComponent("wespeaker_int8.mlmodelc")
        return VoicePrinter(model: try MLModel(contentsOf: url, configuration: config))
    }

    /// The print of `clip`, unit length. The model takes three clips at
    /// once; the one clip fills all three, as it was measured.
    func voicePrint(of clip: [Float]) throws -> [Float] {
        let count = min(clip.count, Self.longest)
        let wave = try MLMultiArray(shape: [3, NSNumber(value: Self.longest)], dataType: .float32)
        let mask = try MLMultiArray(shape: [3, NSNumber(value: Self.frames)], dataType: .float32)
        let samples = wave.dataPointer.assumingMemoryBound(to: Float.self)
        let heard = mask.dataPointer.assumingMemoryBound(to: Float.self)
        samples.update(repeating: 0, count: 3 * Self.longest)
        let filled = Int(Double(count) / Double(Self.longest) * Double(Self.frames))
        clip.withUnsafeBufferPointer { source in
            for slot in 0..<3 {
                (samples + slot * Self.longest).update(from: source.baseAddress!, count: count)
                for frame in 0..<Self.frames { heard[slot * Self.frames + frame] = frame < filled ? 1 : 0 }
            }
        }
        let out = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["waveform": wave, "mask": mask]))
        guard let embedding = out.featureValue(for: "embedding")?.multiArrayValue else { throw NoPrint() }
        return VoiceBook.normalised((0..<256).map { embedding[$0].floatValue })
    }
}

/// The voices this Mac remembers (`VoiceBook`), kept in
/// `~/Library/Application Support/Airlock/Voices/voices.json`, readable by
/// this user alone. Only ever written while "Remember voices" is on;
/// switching it off forgets everyone.
@MainActor @Observable
final class VoiceMemory {
    static let shared = VoiceMemory()

    static var defaultFile: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/Airlock/Voices/voices.json")
    }

    private(set) var book: VoiceBook
    @ObservationIgnored private let file: URL
    @ObservationIgnored private var saving: Task<Void, Never>?

    init(file: URL = VoiceMemory.defaultFile) {
        self.file = file
        book = VoiceBook.load(from: file)
    }

    /// A kept call's prints, by person: the voices it recognises are given
    /// their guessed names in `record`, then the call's voices are learnt
    /// with the names given by hand. Returns what it named, for the log.
    func callEnded(_ prints: [Int: (print: [Float], seconds: Double)], in record: inout MeetingRecord,
                   meeting: String) -> (named: [Int: VoiceBook.Who], maybe: Int) {
        guard VoicePrintModel.isSwitchedOn() else { return ([:], 0) }
        let matches = book.recognise(prints.mapValues(\.print), in: meeting)
        let named = VoiceBook.name(&record, as: matches)
        book.hear(prints, in: meeting, names: record.names, at: Date())
        save()
        return (named, matches.values.filter { if case .maybe = $0 { true } else { false } }.count)
    }

    /// Names given by hand in Who's who, learnt for the voices this book
    /// holds from that meeting.
    func named(_ names: [MeetingVoiceName], in meeting: String) {
        if VoicePrintModel.isSwitchedOn(), book.name(names, in: meeting) { save() }
    }

    /// Who each voice of `meeting` sounds like, for Who's who to ask about.
    func matches(in meeting: String) -> [Int: VoiceBook.Match] {
        book.recognise(book.voices(of: meeting), in: meeting)
    }

    func forget(_ who: VoiceBook.Who) {
        book.forget(who)
        save()
    }

    func forgetEveryone() {
        book.forgetEveryone()
        save()
    }

    /// Written off the main thread, one save after another.
    private func save() {
        let book = book, file = file, previous = saving
        saving = Task {
            await previous?.value
            if case .failure(let error) = await BlockingWork.run({ Result { try book.save(to: file) } }) {
                MeetingDiagnostics.log("voices: remembered voices not saved (\(error.localizedDescription))")
            }
        }
    }
}
