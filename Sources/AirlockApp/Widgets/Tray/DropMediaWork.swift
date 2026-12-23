import AVFoundation
import AirlockCore
import Foundation
import ImageIO
import Speech
import UniformTypeIdentifiers
import os

/// The drop box's work on films and sound, with AVFoundation, and writing out
/// what is said in a recording with the Mac's own speech model. Nothing is
/// sent anywhere.
enum DropMediaWork {
    /// A GIF's frames a second and longest side: smooth enough to read as
    /// motion, small enough to send.
    static let gifFramesPerSecond = 10
    static let gifSide: CGFloat = 480

    /// `progress`, where there is one, hears how far the export has got,
    /// for the tile on the shelf (review WID-04).
    static func mp4(_ url: URL, at destination: URL, progress: ShelfProgress? = nil) async throws {
        try await export(AVURLAsset(url: url), preset: AVAssetExportPresetHighestQuality,
                         as: .mp4, to: destination, progress: progress)
    }

    /// 720p, or a lower bit rate for a film that is already that small. Not
    /// made when it would come out no smaller.
    ///
    /// The 720p copy is the older, less efficient codec, so a film recorded
    /// in HEVC at a modest bit rate (an iPhone's) can come out several times
    /// BIGGER. Then the lower bit rate is tried before giving up.
    static func smaller(_ url: URL, at destination: URL, progress: ShelfProgress? = nil) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw DropWork.Failure.unreadable
        }
        let size = try await track.load(.naturalSize)
        let presets = max(abs(size.width), abs(size.height)) > 1280
            ? [AVAssetExportPreset1280x720, AVAssetExportPresetMediumQuality]
            : [AVAssetExportPresetMediumQuality]
        let before = DropPictureWork.fileSize(url)
        for preset in presets {
            try? FileManager.default.removeItem(at: destination)
            try await export(asset, preset: preset, as: fileType(destination), to: destination,
                             progress: progress)
            guard let before, let after = DropPictureWork.fileSize(destination), after >= before else { return }
        }
        throw DropWork.Failure.alreadySmall
    }

    /// The film with its sound left out. The picture is copied as it is, not
    /// encoded again, so it loses nothing and takes a moment.
    static func withoutSound(_ url: URL, at destination: URL, progress: ShelfProgress? = nil) async throws {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        let composition = AVMutableComposition()
        for track in try await asset.loadTracks(withMediaType: .video) {
            guard let copy = composition.addMutableTrack(withMediaType: .video,
                                                         preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw DropWork.Failure.unwritable
            }
            try copy.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: track, at: .zero)
            copy.preferredTransform = try await track.load(.preferredTransform)
        }
        guard !composition.tracks.isEmpty else { throw DropWork.Failure.unreadable }
        do {
            try await export(composition, preset: AVAssetExportPresetPassthrough, as: fileType(destination),
                             to: destination, progress: progress)
        } catch is CancellationError {
            // Stopped from the shelf: not a film to try another way.
            throw CancellationError()
        } catch {
            // Some films can't be copied into another container as they are.
            try? FileManager.default.removeItem(at: destination)
            try await export(composition, preset: AVAssetExportPresetHighestQuality, as: fileType(destination),
                             to: destination, progress: progress)
        }
    }

    /// The sound alone, or a sound file, as an M4A.
    static func m4a(_ url: URL, at destination: URL, progress: ShelfProgress? = nil) async throws {
        let asset = AVURLAsset(url: url)
        guard try await !asset.loadTracks(withMediaType: .audio).isEmpty else { throw DropWork.Failure.noSound }
        try await export(asset, preset: AVAssetExportPresetAppleM4A, as: .m4a, to: destination, progress: progress)
    }

    /// The first `DropChoice.gifSeconds` of a film as a looping GIF.
    static func gif(of url: URL, at destination: URL, progress: ShelfProgress? = nil) async throws {
        let asset = AVURLAsset(url: url)
        let seconds = min(try await asset.load(.duration).seconds, Double(DropChoice.gifSeconds))
        guard seconds > 0 else { throw DropWork.Failure.unreadable }
        let step = 1 / Double(gifFramesPerSecond)
        let times = stride(from: 0.0, to: seconds, by: step).map { CMTime(seconds: $0, preferredTimescale: 600) }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: gifSide, height: gifSide)
        let tolerance = CMTime(seconds: step / 2, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        guard let writer = CGImageDestinationCreateWithURL(destination as CFURL, UTType.gif.identifier as CFString,
                                                           times.count, nil) else { throw DropWork.Failure.unwritable }
        CGImageDestinationSetProperties(writer, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0],
        ] as CFDictionary)
        let frame = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: step]] as CFDictionary
        var added = 0
        for await result in generator.images(for: times) {
            guard let image = try? result.image else { continue }
            CGImageDestinationAddImage(writer, image, frame)
            added += 1
            progress?.reached(Double(added) / Double(times.count))
            try Task.checkCancellation()
        }
        guard added > 0 else { throw DropWork.Failure.unreadable }
        guard CGImageDestinationFinalize(writer) else { throw DropWork.Failure.unwritable }
    }

    /// A sound file as WAV or AIFF: 16-bit, at its own rate and channels,
    /// which is what every program that asks for one of these expects.
    static func pcm(_ url: URL, as format: AudioFormat, at destination: URL) throws {
        let input: AVAudioFile
        do { input = try AVAudioFile(forReading: url) } catch { throw DropWork.Failure.unreadable }
        let source = input.processingFormat
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: source.sampleRate,
            AVNumberOfChannelsKey: source.channelCount,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: format == .aiff,
        ]
        let output = try AVAudioFile(forWriting: destination, settings: settings,
                                     commonFormat: source.commonFormat, interleaved: source.isInterleaved)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 65_536) else {
            throw DropWork.Failure.unwritable
        }
        while input.framePosition < input.length {
            try input.read(into: buffer)
            guard buffer.frameLength > 0 else { break }
            try output.write(from: buffer)
        }
    }

    /// What is said in a recording, as plain text a paragraph per pause,
    /// in the language it is spoken in.
    ///
    /// Apple's recogniser cannot tell a language by ear, so the recording is
    /// heard in the call languages (dictation's when none are picked) and
    /// the recogniser's own confidence picks the take (`TranscriptRace`).
    /// When the words of that take read as another language this Mac knows,
    /// as a Spanish voice message heard in English does, it is heard again
    /// in that one and the two races again (`CallLanguage.hearAgain`).
    ///
    /// With the voice model on and two people or more told apart, it reads
    /// as a meeting, "Person 1: …" a turn a paragraph, no times.
    ///
    /// `beat` is called at each sign of progress, a step of the setup or a
    /// line heard, for `DropWork.watched` to tell slow from stuck.
    static func writtenOut(_ url: URL, beat: @escaping @Sendable () -> Void) async throws -> String {
        guard let (picked, _, listeners) = await MeetingNotesModel.speechSetup(
            settings: .standard, log: { line in log.info("drop box: \(line, privacy: .public)") })
        else { throw DropWork.Failure.noSpeech }
        beat()
        // A recording with a person on each side is heard whole: the
        // recogniser and the voice model would each keep the first side.
        let mixed = oneChannel(url)
        defer { if let mixed { try? FileManager.default.removeItem(at: mixed) } }
        let sound = mixed ?? url
        // Who speaks when is heard beside the words, not after them.
        async let voices = CallVoiceModel.isOn(in: .standard)
            ? CallVoiceListener(offset: 0).voices(in: sound, beat: beat) : nil
        let primary = picked[0].identifier
        var takes = try await heard(sound, by: picked, beat: beat)
        guard var best = TranscriptRace.winner(among: takes.map(\.candidate), primary: primary) else {
            throw DropWork.Failure.noSpeech
        }
        let reading = CallLanguage.reading(of: best.text)
        if let code = CallLanguage.hearAgain(heardIn: best.localeIdentifier, reading: reading,
                                             known: listeners.codes),
           let again = await CallListening.resolved(Locale(identifier: code)),
           !picked.contains(again), await CallListening.prepare(again) {
            takes += try await heard(sound, by: [again], beat: beat)
            // The first hearing keeps the tie: the words' language is a
            // guess, the recogniser's confidence is a measurement.
            best = TranscriptRace.winner(among: takes.map(\.candidate), primary: best.localeIdentifier) ?? best
            log.info("drop box: heard again in \(again.identifier, privacy: .public), \(takes.map { "\($0.candidate.localeIdentifier) \(String(format: "%.2f", $0.candidate.confidence))" }.joined(separator: " · "), privacy: .public) → \(best.localeIdentifier, privacy: .public)")
        }
        guard let take = takes.first(where: { $0.candidate.localeIdentifier == best.localeIdentifier }),
              !take.lines.isEmpty else { throw DropWork.Failure.noSpeech }
        let plain = take.lines.joined(separator: "\n\n")
        guard let report = await voices else { return plain }
        log.info("drop box: voices heard \(String(format: "%.0f s, model %.1f s + load %.1f s", report.audioSeconds, report.computeSeconds, report.loadSeconds), privacy: .public)\(report.stopped.map { ", stopped: \($0)" } ?? "", privacy: .public)")
        return byPerson(take.heard, report.spans) ?? plain
    }

    /// The recording's lines numbered by voice, as the end of a call does
    /// (`CallVoices.number`), and written out a turn each: nil when fewer
    /// than two people were told apart, or a line has no times to place.
    private static func byPerson(_ heard: [CallListening.Heard], _ spans: [CallVoices.Span]) -> String? {
        var segments: [MeetingSegment] = []
        for line in heard {
            guard let start = line.start, let end = line.end else { return nil }
            let text = line.text.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            segments.append(MeetingSegment(speaker: .them, start: start, end: end, text: text))
        }
        // A recording is a meeting in the room, as Calls reads one.
        let room = OngoingCall.inPerson(at: Date())
        var record = MeetingRecord(bundleID: room.bundleID, appName: room.appName, startedAt: Date(),
                                   segments: segments)
        let outcome = CallVoices.number(&record, spans: spans, words: heard.flatMap(\.words))
        log.info("drop box: \(outcome.heard) voices, \(outcome.people) people, \(outcome.split) lines split\(outcome.reason.map { ", \($0)" } ?? "", privacy: .public)")
        guard outcome.people >= 2 else { return nil }
        // Turns as the call transcript has them, without the times.
        return MeetingFiles.turns(record.segments).map { turn in
            "\(MeetingRecord.shownLabel(record.voiceLabel(for: turn))): \(turn.text)"
        }.joined(separator: "\n\n")
    }

    private static let log = Logger(subsystem: "com.airlock.app", category: "shelf")

    /// `url` with every side mixed into one channel at 16 kHz, in a file of
    /// its own in the temporary folder for the caller to remove; nil when
    /// it has one channel already, or can't be read that way (the
    /// recording is then heard as it is).
    private static func oneChannel(_ url: URL) -> URL? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let source = file.processingFormat
        guard source.channelCount > 1,
              let mono = AVAudioFormat(standardFormatWithSampleRate: source.sampleRate, channels: 1),
              let target = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
              let converter = AVAudioConverter(from: mono, to: target),
              let read = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(source.sampleRate * 5))
        else { return nil }
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).caf")
        do {
            // 16-bit on disk: an hour is about 115 MB.
            let out = try AVAudioFile(forWriting: copy, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: target.sampleRate, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            ], commonFormat: .pcmFormatFloat32, interleaved: false)
            while file.framePosition < file.length, !Task.isCancelled {
                try file.read(into: read, frameCount: read.frameCapacity)
                guard read.frameLength > 0, let samples = CallAudioTap.mixedDown(read) else { break }
                if let buffer = CallAudioTap.convert(samples, rate: source.sampleRate, with: converter, to: target) {
                    try out.write(from: buffer)
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: copy)
            return nil
        }
        return copy
    }

    /// One recogniser's hearing of a recording: its lines and its score,
    /// and the same words timed, as calls keep them, for the voices.
    private struct Take {
        var candidate: TranscriptRace.Candidate
        var lines: [String]
        var heard: [CallListening.Heard]
    }

    /// The recording heard by each of `listeners` at once, on one analyzer.
    private static func heard(_ url: URL, by listeners: [CallLanguageFollow.Listener],
                              beat: @escaping @Sendable () -> Void) async throws -> [Take] {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch { throw DropWork.Failure.unreadable }
        let modules = listeners.map { CallListening.module(for: $0) }
        let analyzer = SpeechAnalyzer(modules: modules)
        let collecting = zip(listeners, modules).map { listener, module in
            Task { () throws -> Take in
                var lines: [String] = []
                var heard: [CallListening.Heard] = []
                var weighted = 0.0
                var scored = 0
                func keep(_ text: AttributedString, range: CMTimeRange, cut: Bool) {
                    heard += CallListening.lines(of: text, range: range, cut: cut)
                    let line = String(text.characters).trimmingCharacters(in: .whitespaces)
                    beat()
                    guard !line.isEmpty else { return }
                    lines.append(line)
                    let score = CallListening.confidence(of: text)
                    weighted += score.weighted
                    scored += score.scored
                }
                // Cut as a call's are: dictation's long results where the
                // speaker paused, so a turn can end inside one.
                if let speech = module as? SpeechTranscriber {
                    for try await result in speech.results where result.isFinal {
                        keep(result.text, range: result.range, cut: false)
                    }
                } else if let dictation = module as? DictationTranscriber {
                    for try await result in dictation.results where result.isFinal {
                        keep(result.text, range: result.range, cut: true)
                    }
                }
                let confidence = scored > 0 ? weighted / Double(scored) : 0
                return Take(candidate: .init(localeIdentifier: listener.identifier,
                                             text: lines.joined(separator: " "),
                                             confidence: CallLanguageFollow.lifted(confidence, listener.module)),
                            lines: lines, heard: heard)
            }
        }
        // Given up as stuck (`DropWork.watched`): ask the engine to let go,
        // as dictation and calls do, rather than hold it until Airlock quits.
        return try await withTaskCancellationHandler {
            if let end = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: end)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            var takes: [Take] = []
            for task in collecting { takes.append(try await task.value) }
            return takes
        } onCancel: {
            for task in collecting { task.cancel() }
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    // MARK: -

    /// Stopped from the shelf, the export is cancelled with the task that
    /// runs it, and whatever it had written is thrown away with its scratch
    /// folder (`DropWork.write`).
    private static func export(_ asset: AVAsset, preset: String, as type: AVFileType,
                               to destination: URL, progress: ShelfProgress? = nil) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw DropWork.Failure.unwritable
        }
        let states = session.states(updateInterval: 0.1)
        let following = progress.map { progress in
            Task {
                for await state in states {
                    if case .exporting(let done) = state { progress.reached(done.fractionCompleted) }
                }
            }
        }
        defer { following?.cancel() }
        try await session.export(to: destination, as: type)
    }

    private static func fileType(_ destination: URL) -> AVFileType {
        switch destination.pathExtension.lowercased() {
        case "mov": return .mov
        case "m4v": return .m4v
        default: return .mp4
        }
    }
}
