import AVFAudio

/// A recognizer that works on a whole recording at once.
protocol Corrector: Sendable {
    func load() async throws
    /// Takes 16 kHz mono audio.
    func transcribe(_ samples: [Float]) async throws -> String
}

/// Shows one engine's words live, then lets a more accurate one, which can't
/// work live, have the last word. If the second isn't loaded or fails, the live
/// text stands.
@MainActor
final class CorrectingEngine: SpeechEngine {
    private let live: any SpeechEngine
    private let corrector: any Corrector
    private var isLoaded = false

    init(live: any SpeechEngine, corrector: any Corrector) {
        self.live = live
        self.corrector = corrector
    }

    func prepare() async throws {
        var liveError: Error?
        do { try await live.prepare() } catch {
            Diagnostics.log("Live engine failed: \(error)")
            liveError = error
        }
        do {
            let began = Date()
            try await corrector.load()
            isLoaded = true
            Diagnostics.log("Corrector loaded in \(Int(Date().timeIntervalSince(began) * 1000)) ms, \(Diagnostics.memory())")
        } catch {
            Diagnostics.log("Corrector failed to load: \(error)")
            if let liveError { throw liveError }
        }
    }

    func makeUtterance(onPartial: @escaping @MainActor (String) -> Void) -> any SpeechUtterance {
        CorrectingUtterance(live: live.makeUtterance(onPartial: onPartial)) { [weak self] samples in
            guard let self, self.isLoaded else {
                Diagnostics.log("Corrector isn't loaded; keeping the live text")
                return nil
            }
            let began = Date()
            let text = try await self.corrector.transcribe(samples)
            Diagnostics.log("Corrected in \(Int(Date().timeIntervalSince(began) * 1000)) ms, \(Diagnostics.memory())")
            return text
        }
    }
}

@MainActor
private final class CorrectingUtterance: SpeechUtterance {
    var text: String { live.text }

    private let live: any SpeechUtterance
    private let correct: @MainActor ([Float]) async throws -> String?
    private let audio = SpeechAudio()

    init(live: any SpeechUtterance, correct: @escaping @MainActor ([Float]) async throws -> String?) {
        self.live = live
        self.correct = correct
    }

    func append(_ samples: [Float], sampleRate: Double) {
        live.append(samples, sampleRate: sampleRate)
        audio.append(samples, sampleRate: sampleRate)
    }

    func finish() async throws -> String {
        let liveText = Task { try await live.finish() }
        var corrected: String?
        do { corrected = try await correct(audio.finish()) } catch {
            Diagnostics.log("Correction failed: \(error)")
        }
        if let corrected, DictatedText.hasWords(corrected) { return corrected }
        do {
            let text = try await liveText.value
            return DictatedText.hasWords(text) ? text : ""
        } catch {
            if corrected != nil { return "" }
            throw error
        }
    }

    func cancel() { live.cancel() }
}

/// Collects a dictation as 16 kHz audio. Converting as it arrives keeps a long
/// one to a third of the memory.
@MainActor
final class SpeechAudio {
    static let sampleRate = 16_000.0
    private var samples: [Float] = []
    private var converter: AVAudioConverter?

    func append(_ chunk: [Float], sampleRate: Double) {
        guard sampleRate != Self.sampleRate else { samples += chunk; return }
        if converter?.inputFormat.sampleRate != sampleRate {
            flush()
            guard let input = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
                  let output = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 1)
            else { return }
            converter = AVAudioConverter(from: input, to: output)
        }
        guard let converter, !chunk.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: converter.inputFormat, frameCapacity: AVAudioFrameCount(chunk.count)),
              let channel = buffer.floatChannelData?[0]
        else { return }
        chunk.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: $0.count) }
        buffer.frameLength = AVAudioFrameCount(chunk.count)
        convert(buffer)
    }

    /// Everything so far. Nothing can be added afterwards.
    func finish() -> [Float] {
        flush()
        defer { samples = [] }
        return samples
    }

    private func flush() {
        if converter != nil { convert(nil) }
        converter = nil
    }

    /// Pass nil to get the last few samples the converter is holding.
    private func convert(_ input: AVAudioPCMBuffer?) {
        guard let converter else { return }
        nonisolated(unsafe) var waiting = input
        let isLast = input == nil
        while true {
            guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: 4096) else { return }
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, status in
                guard let next = waiting else { status.pointee = isLast ? .endOfStream : .noDataNow; return nil }
                waiting = nil
                status.pointee = .haveData
                return next
            }
            if let channel = output.floatChannelData?[0] {
                samples += UnsafeBufferPointer(start: channel, count: Int(output.frameLength))
            }
            guard status == .haveData, output.frameLength > 0 else { return }
        }
    }
}
