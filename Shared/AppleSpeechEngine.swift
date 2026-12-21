import AVFAudio
import Speech

enum AppleSpeechError: Error {
    case unavailable, noAudioFormat, badAudio
}

/// Apple's on-device recognizers. Both run through SpeechAnalyzer.
@MainActor
final class AppleSpeechEngine: SpeechEngine {
    enum Kind { case speech, dictation }

    private let kind: Kind

    init(kind: Kind) { self.kind = kind }

    func prepare() async throws {
        let recognizer = try await Recognizer.make(kind)
        // Nil when the model is already installed.
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [recognizer.module]) {
            Diagnostics.log("Installing speech model for \(kind)")
            try await request.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [recognizer.module], options: Recognizer.options)
        try await analyzer.prepareToAnalyze(in: recognizer.format())
        await analyzer.cancelAndFinishNow()
    }

    func makeUtterance(onPartial: @escaping @MainActor (String) -> Void) -> any SpeechUtterance {
        AppleSpeechUtterance(kind: kind, onPartial: onPartial)
    }
}

/// Hides the two recognizers' separate result types.
@MainActor
private struct Recognizer {
    /// Keeps the model loaded between dictations while the process lives.
    static let options = SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .processLifetime)

    let module: any SpeechModule
    /// Reports each result's text and whether it's final, until the end.
    let read: @MainActor (@MainActor (String, Bool) -> Void) async throws -> Void

    static func make(_ kind: AppleSpeechEngine.Kind) async throws -> Recognizer {
        let english = Locale(identifier: "en-US")
        switch kind {
        case .speech:
            guard SpeechTranscriber.isAvailable,
                  let locale = await SpeechTranscriber.supportedLocale(equivalentTo: english)
            else { throw AppleSpeechError.unavailable }
            let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                                reportingOptions: [.volatileResults, .fastResults],
                                                attributeOptions: [])
            return Recognizer(module: transcriber) { report in
                for try await result in transcriber.results { report(String(result.text.characters), result.isFinal) }
            }
        case .dictation:
            guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: english)
            else { throw AppleSpeechError.unavailable }
            let transcriber = DictationTranscriber(locale: locale, contentHints: [],
                                                   transcriptionOptions: [.punctuation],
                                                   reportingOptions: [.volatileResults], attributeOptions: [])
            return Recognizer(module: transcriber) { report in
                for try await result in transcriber.results { report(String(result.text.characters), result.isFinal) }
            }
        }
    }

    func format() async throws -> AVAudioFormat {
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])
        else { throw AppleSpeechError.noAudioFormat }
        return format
    }
}

@MainActor
private final class AppleSpeechUtterance: SpeechUtterance {
    var text: String { transcript.text }

    private let onPartial: @MainActor (String) -> Void
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private var transcript = Transcript()
    private var analyzer: SpeechAnalyzer?
    private var converter: AnalyzerInputConverter?
    private var results: Task<Void, Error>?
    private var setup: Task<Void, Error>?
    /// Audio that arrived before the analyzer was ready.
    private var pending: [(samples: [Float], sampleRate: Double)] = []
    private var conversionError: Error?

    init(kind: AppleSpeechEngine.Kind, onPartial: @escaping @MainActor (String) -> Void) {
        self.onPartial = onPartial
        let (stream, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
        self.input = input
        setup = Task { [weak self] in try await self?.start(kind, reading: stream) }
    }

    private func start(_ kind: AppleSpeechEngine.Kind, reading stream: AsyncStream<AnalyzerInput>) async throws {
        let recognizer = try await Recognizer.make(kind)
        let format = try await recognizer.format()
        try Task.checkCancellation()
        let analyzer = SpeechAnalyzer(modules: [recognizer.module], options: Recognizer.options)
        self.analyzer = analyzer
        results = Task { [weak self] in
            try await recognizer.read { text, isFinal in
                guard let self else { return }
                self.transcript.apply(text, isFinal: isFinal)
                self.onPartial(self.transcript.text)
            }
        }
        try await analyzer.start(inputSequence: stream)
        converter = AnalyzerInputConverter(analyzerFormat: format)
        let waiting = pending
        pending = []
        for chunk in waiting { convert(chunk.samples, sampleRate: chunk.sampleRate) }
    }

    func append(_ samples: [Float], sampleRate: Double) {
        if converter == nil {
            pending.append((samples, sampleRate))
        } else {
            convert(samples, sampleRate: sampleRate)
        }
    }

    private func convert(_ samples: [Float], sampleRate: Double) {
        do {
            guard let converter,
                  let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
                  let channel = buffer.floatChannelData?[0]
            else { throw AppleSpeechError.badAudio }
            samples.withUnsafeBufferPointer { source in
                if let base = source.baseAddress { channel.update(from: base, count: source.count) }
            }
            buffer.frameLength = AVAudioFrameCount(samples.count)
            for piece in try converter.convert(buffer, at: nil) { input.yield(piece) }
        } catch {
            if conversionError == nil { Diagnostics.log("Audio conversion failed: \(error)") }
            conversionError = error
        }
    }

    func finish() async throws -> String {
        try await setup?.value
        for piece in try converter?.flush() ?? [] { input.yield(piece) }
        input.finish()
        try await analyzer?.finalizeAndFinishThroughEndOfInput()
        try await results?.value
        if transcript.text.isEmpty, let conversionError { throw conversionError }
        return transcript.text
    }

    func cancel() {
        setup?.cancel()
        results?.cancel()
        input.finish()
        pending = []
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
    }
}
