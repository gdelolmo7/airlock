import AVFoundation
import AirlockCore
import CoreML
import CryptoKit
import FluidDiarizer
import Speech

/// The voice model's files on this Mac, and whether call notes use them.
///
/// NVIDIA's Nemotron 3 speaker model, converted for Core ML by Fluid
/// Inference (OpenMDW-1.1, see THIRD-PARTY-LICENSES.txt): about 100 MB, not
/// in the app. It tells up to eight voices apart within one stretch of
/// audio, by sound alone. It knows nobody, and nothing it hears is kept:
/// what it says lives in memory for one call and is gone once the call's
/// lines are numbered (`CallVoices`). Only with "Remember voices" on does a
/// second, smaller model make a voice print of each person, which
/// `VoiceMemory` keeps (`VoicePrints.swift`).
enum CallVoiceModel {
    /// 10.24 s of audio a step, ten and a half seconds behind the call:
    /// the model's best quality for a stream. People are told apart in the
    /// side window ten to twenty seconds after they speak, and the end of a
    /// call waits on its last step.
    static let preset = "c128-split-w8a8"

    static var config: Nemotron3Config {
        // The name is one of the vendored file's own presets.
        Nemotron3Config.preset(named: preset)!
    }

    /// `~/Library/Application Support/Airlock/Models/voices`.
    static var folder: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/Airlock/Models/voices", isDirectory: true)
    }

    /// Every file the model needs, with its size and SHA-256 as Fluid
    /// Inference published them (the compiled program's, which their
    /// listing does not give, measured from the download).
    static let files: [(path: String, size: Int, sha256: String)] = [
        ("Nemotron3Diarizer_c128_split_w8a8.mlmodelc/weights/weight.bin", 99_249_792,
         "9a4c5de6ba011560713206b76c357d99ee596d1f1a58c66368b82834f9e12f95"),
        ("Nemotron3Diarizer_c128_split_w8a8.mlmodelc/model.mil", 759_134,
         "fdc429dae043fd0e10c9c91408a6002df6b90c71ef5c30877c56f7796abb6c53"),
        ("Nemotron3Diarizer_c128_split_w8a8.mlmodelc/coremldata.bin", 605,
         "777c6c6240baef5973b99b6984e9bb3a1f6a4812de28d3c65317be8911491421"),
        ("Nemotron3Diarizer_c128_split_w8a8.mlmodelc/analytics/coremldata.bin", 243,
         "9522ac23edf90deb9bc4d3ef97ca435a90df499d346c4806351784b5a8decb60"),
        ("learnable_sil_emb.bin", 2_048, "d4417b3c0eabdf7c47032fac2b5b5a7ee83d819a6ddda8fd8eaf74e2b5cc4ac7"),
        ("pre_encode_proj_t.bin", 2_097_152, "eb15b89e7af9813331a7d8db02e83e30bf97463d272c748e72086bafd4e81c60"),
    ]

    /// The person's switch. Unset means on once the model is here; it
    /// downloads by itself on every plan (`CallVoiceDownload`).
    static let enabledKey = "meetings.voices.enabled"

    /// Every file present at its size. Cheap; the hashes are `verified`.
    static var isInstalled: Bool {
        files.allSatisfy { file in
            let path = folder.appendingPathComponent(file.path).path
            let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size]) as? Int
            return size == file.size
        }
    }

    static var isOn: Bool { isOn(in: .standard) }

    /// On the notes card of a call that starts before the model has arrived.
    static let notHereYetLine = String(localized: "Voices aren't told apart on this call: the voice model hasn't downloaded yet. Settings › Meeting notes shows how it's going.")

    /// `isOn`, with the switch read from `settings`.
    static func isOn(in settings: UserDefaults) -> Bool {
        isSwitchedOn(in: settings) && isInstalled
    }

    /// The person's switch alone, whether or not the model is here yet.
    static func isSwitchedOn(in settings: UserDefaults = .standard) -> Bool {
        settings.object(forKey: enabledKey) as? Bool ?? true
    }

    /// Whether every file matches its hash, read once per launch: a model
    /// changed on disk is refused rather than run.
    static func verified() async -> Bool {
        await ModelCheck.shared.verified(files.map { ($0.path, $0.sha256) }, in: folder)
    }

    /// A download that just checked every hash itself, so the first call
    /// after it does not read the model again, and a "no" from a broken copy
    /// earlier in this launch no longer stands.
    static func markVerified() async {
        await ModelCheck.shared.set(true, for: folder)
    }
}

/// Whether a downloaded model's files match their hashes, worked out once
/// per launch and per model folder.
actor ModelCheck {
    static let shared = ModelCheck()
    private var results: [String: Bool] = [:]

    func verified(_ files: [(path: String, sha256: String)], in folder: URL) async -> Bool {
        if let known = results[folder.path] { return known }
        let ok = await Task.detached(priority: .utility) {
            files.allSatisfy { file in
                guard let data = try? Data(contentsOf: folder.appendingPathComponent(file.path),
                                           options: .mappedIfSafe) else { return false }
                return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == file.sha256
            }
        }.value
        results[folder.path] = ok
        return ok
    }

    func set(_ ok: Bool, for folder: URL) { results[folder.path] = ok }
}

/// Listens to the other side of a call for who is speaking when, beside
/// the recognisers and on the same audio (`MeetingTrack.voiceInput`).
///
/// It runs ten seconds behind the call in steps of ten, on the Neural
/// Engine where it can, and keeps only stretches of "voice 3 from 12:04.2
/// to 12:09.8" (`CallVoices.Tracker`). The lines are numbered from those
/// stretches as the call goes on, and once more when it ends.
///
/// With "Remember voices" on (`takesPrints`), it also keeps the last minute
/// of audio, in memory only, to make a voice print of each clear turn
/// (`VoicePrinter`, `VoiceBook.clip`): one print per voice for the call,
/// which the meeting hands to `VoiceMemory` once the call is kept. No audio
/// is written anywhere.
actor CallVoiceListener {
    /// What it heard and what that cost, for the numbering and the log.
    struct Report: Sendable {
        var spans: [CallVoices.Span]
        /// How loud it was, a figure every tenth of a second: in the room,
        /// what tells the voice nearest the Mac from the others.
        var loudness: CallVoices.Loudness?
        /// Seconds of call audio the model was given.
        var audioSeconds: Double
        /// Seconds the model spent on it: divided by `audioSeconds`, how
        /// much of one core's time the voices cost (the real-time factor).
        var computeSeconds: Double
        var loadSeconds: Double
        /// Why it stopped early, if it did. For the log only, never shown.
        var stopped: String?
        /// One print per model voice, with the seconds of talk it was made
        /// from. Empty unless asked for.
        var prints: [Int: (print: [Float], seconds: Double)] = [:]
        /// Why no prints were made when they were asked for. Log only.
        var printsStopped: String?
    }

    private let offset: TimeInterval
    private var diarizer: Nemotron3Diarizer?
    private var tracker: CallVoices.Tracker?
    private var loudness: CallVoices.Loudness?
    private var samples = 0
    private var computeSeconds = 0.0
    private var loadSeconds = 0.0
    private var stopped: String?
    private var running: Task<Void, Never>?
    private var converter: AVAudioConverter?

    private let takesPrints: Bool
    private var printer: VoicePrinter?
    private var printsStopped: String?
    /// The last minute or so of audio, and the index of its first sample
    /// since the tracker's origin.
    private var recent: [Float] = []
    private var recentStart = 0
    /// How far into the meeting turns have been looked at for prints.
    private var printedThrough: TimeInterval = 0
    private var clips: [Int: [(print: [Float], seconds: Double)]] = [:]
    private static let rate = 16_000.0
    private static let clipsPerVoice = 20

    /// `offset`: how far into the meeting the stream's start is.
    /// `takesPrints`: whether to make voice prints too.
    init(offset: TimeInterval, takesPrints: Bool = false) {
        self.offset = offset
        self.takesPrints = takesPrints
    }

    /// Loads the model and listens to `input` until it ends.
    func start(_ input: AsyncStream<AnalyzerInput>) {
        running = Task { await self.listen(to: input) }
    }

    /// Waits for the stream's end (the track closing ends it), finishes the
    /// last step, and hands over what was heard. The model is let go.
    func finish() async -> Report {
        await running?.value
        if let diarizer, stopped == nil {
            do {
                try step { try diarizer.finishStream() }
            } catch {
                stopped = "last step: \(String(describing: error))"
            }
        }
        takePrints(final: true)
        tracker?.finish()
        diarizer = nil
        printer = nil
        recent = []
        let prints = clips.compactMapValues(VoiceBook.merged)
        return Report(spans: tracker?.spans ?? [], loudness: loudness, audioSeconds: Double(samples) / Self.rate,
                      computeSeconds: computeSeconds, loadSeconds: loadSeconds, stopped: stopped,
                      prints: prints, printsStopped: printsStopped)
    }

    /// What it has heard so far, and how far into the meeting: for
    /// numbering the lines while the call goes on. Nil before the model
    /// has heard anything.
    func soFar() -> (spans: [CallVoices.Span], through: TimeInterval, loudness: CallVoices.Loudness?)? {
        guard let tracker, tracker.frames > 0 else { return nil }
        let heard = tracker.soFar
        return (heard.spans, heard.through, loudness)
    }

    /// Stops listening and forgets everything: a call too short to keep.
    func cancel() {
        running?.cancel()
        diarizer = nil
        tracker = nil
        loudness = nil
        printer = nil
        recent = []
        clips = [:]
    }

    /// Who speaks when in a whole recording, read from the file five
    /// seconds at a time as fast as the model goes: for a recording written
    /// out on the shelf, which has no call to keep up with. `beat` is
    /// called at every step, for `DropWork.watched` to tell slow from stuck.
    func voices(in url: URL, beat: @Sendable () -> Void) async -> Report {
        if await load() {
            do {
                let file = try AVAudioFile(forReading: url)
                let format = file.processingFormat
                let chunk = AVAudioFrameCount(max(1, format.sampleRate * 5))
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else {
                    throw CocoaError(.fileReadUnknown)
                }
                // Reading at the end throws rather than reading nothing.
                while file.framePosition < file.length, !Task.isCancelled {
                    try file.read(into: buffer, frameCount: chunk)
                    guard buffer.frameLength > 0, hear(buffer, at: 0) else { break }
                    beat()
                }
            } catch {
                stopped = "read: \(String(describing: error))"
            }
        }
        return await finish()
    }

    private func listen(to input: AsyncStream<AnalyzerInput>) async {
        guard await load() else { return }
        for await item in input {
            if Task.isCancelled { return }
            let start = item.bufferStartTime.map(\.seconds).flatMap { $0.isFinite ? $0 : nil } ?? 0
            guard hear(item.buffer, at: start) else { return }
        }
    }

    /// The model, and the print model when prints are asked for. False,
    /// with why in `stopped`, when the voice model can't be used.
    private func load() async -> Bool {
        let started = ContinuousClock.now
        let config = CallVoiceModel.config
        do {
            guard await CallVoiceModel.verified() else {
                stopped = "model files do not match"
                return false
            }
            let models = try await Nemotron3Models.load(config: config, directory: CallVoiceModel.folder)
            diarizer = Nemotron3Diarizer(config: config, models: models)
        } catch {
            stopped = "load: \(String(describing: error))"
            return false
        }
        if takesPrints {
            // Prints are extra: a failure here never stops the voices.
            if await VoicePrintModel.verified() {
                do { printer = try VoicePrinter.load() } catch { printsStopped = "load: \(String(describing: error))" }
            } else {
                printsStopped = "model files do not match"
            }
        }
        loadSeconds = (ContinuousClock.now - started).seconds
        return true
    }

    /// One buffer of audio given to the model. `start`: seconds into the
    /// stream, read from the first buffer only. False once the model has
    /// stopped, with why in `stopped`.
    private func hear(_ buffer: AVAudioPCMBuffer, at start: TimeInterval) -> Bool {
        guard let diarizer else { return false }
        if tracker == nil {
            tracker = CallVoices.Tracker(origin: offset + start)
            loudness = CallVoices.Loudness(origin: offset + start)
        }
        guard let floats = mono16k(buffer), !floats.isEmpty else { return true }
        samples += floats.count
        loudness?.add(floats)
        keep(floats)
        diarizer.appendAudio(floats)
        let before = tracker?.frames
        do {
            try step { try diarizer.processBufferedAudio() }
        } catch {
            stopped = "step: \(String(describing: error))"
            self.diarizer = nil
            return false
        }
        if tracker?.frames != before { takePrints(final: false) }
        return true
    }

    /// Keeps the last minute of audio while prints are being made.
    private func keep(_ floats: [Float]) {
        guard printer != nil else { return }
        recent += floats
        let most = Int(75 * Self.rate), least = Int(60 * Self.rate)
        if recent.count > most {
            recentStart += recent.count - least
            recent.removeFirst(recent.count - least)
        }
    }

    /// A print of every turn that ended since the last look, from the audio
    /// still at hand. `final`: the call is over, so turns still open count.
    private func takePrints(final: Bool) {
        guard let printer, let tracker, !recent.isEmpty else { return }
        let heard = tracker.soFar
        let from = tracker.origin + Double(recentStart) / Self.rate
        let within = from...(from + Double(recent.count) / Self.rate)
        for span in heard.spans where span.end > printedThrough && (final || span.end < heard.through) {
            guard clips[span.voice, default: []].count < Self.clipsPerVoice,
                  let clip = VoiceBook.clip(of: span, among: heard.spans, within: within) else { continue }
            let first = max(0, Int((clip.lowerBound - from) * Self.rate))
            let last = min(recent.count, Int((clip.upperBound - from) * Self.rate))
            guard last > first else { continue }
            let started = ContinuousClock.now
            do {
                let print = try printer.voicePrint(of: Array(recent[first..<last]))
                clips[span.voice, default: []].append((print, clip.upperBound - clip.lowerBound))
            } catch {
                printsStopped = "print: \(String(describing: error))"
                self.printer = nil
                return
            }
            computeSeconds += (ContinuousClock.now - started).seconds
        }
        printedThrough = heard.through
    }

    private func step(_ run: () throws -> [Nemotron3ChunkResult]) throws {
        let started = ContinuousClock.now
        let results = try run()
        computeSeconds += (ContinuousClock.now - started).seconds
        for result in results {
            tracker?.add(result.probabilities, frames: result.frameCount, voices: result.numSpeakers)
        }
    }

    /// The buffer as 16 kHz mono floats, whatever the analyzer's format:
    /// its first channel, resampled only when it is not 16 kHz already.
    private func mono16k(_ buffer: AVAudioPCMBuffer) -> [Float]? {
        let format = buffer.format
        let count = Int(buffer.frameLength)
        guard count > 0 else { return [] }
        let stride = format.isInterleaved ? Int(format.channelCount) : 1
        let samples: [Float]
        if let data = buffer.floatChannelData {
            samples = (0..<count).map { data[0][$0 * stride] }
        } else if let data = buffer.int16ChannelData {
            samples = (0..<count).map { Float(data[0][$0 * stride]) / 32_768 }
        } else {
            return nil
        }
        let rate = format.sampleRate
        guard rate != 16_000 else { return samples }
        guard let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1,
                                         interleaved: false),
              let source = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else { return nil }
        if converter?.inputFormat.sampleRate != rate {
            converter = AVAudioConverter(from: source, to: target)
        }
        guard let converter else { return nil }
        let capacity = AVAudioFrameCount(Double(count) * 16_000 / rate) + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        // The input buffer is made inside the block, from plain samples, as
        // in `CallAudioTap`: the block is imported `@Sendable`.
        let once = OneShot()
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, status in
            guard once.claim(), let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(count)),
                  let channel = input.floatChannelData?[0] else {
                status.pointee = .noDataNow
                return nil
            }
            samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: count) }
            input.frameLength = AVAudioFrameCount(count)
            status.pointee = .haveData
            return input
        }
        guard status == .haveData || status == .inputRanDry, let data = out.floatChannelData else { return nil }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(out.frameLength)))
    }
}

private extension Duration {
    var seconds: Double {
        let (seconds, attoseconds) = components
        return Double(seconds) + Double(attoseconds) / 1e18
    }
}
