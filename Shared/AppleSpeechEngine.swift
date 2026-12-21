import AVFAudio
import Speech

enum AppleSpeechError: Error {
    case unavailable, noAudioFormat, badAudio
}

/// Apple's on-device SpeechTranscriber.
@MainActor
final class AppleSpeechEngine: SpeechEngine {
    func prepare() async throws {
        let transcriber = try await Self.makeTranscriber()
        let status = await AssetInventory.status(forModules: [transcriber])
        Diagnostics.log("Speech model status: \(status)")
        // Nil when the model is already installed.
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            Diagnostics.log("Installing speech model")
            try await request.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: Self.options)
        try await analyzer.prepareToAnalyze(in: Self.format(for: transcriber))
        await analyzer.cancelAndFinishNow()
    }

    func makeUtterance(onPartial: @escaping @MainActor (String) -> Void) -> any SpeechUtterance {
        AppleSpeechUtterance(onPartial: onPartial)
    }

    /// Keeps the model loaded between dictations while the process lives.
    fileprivate static let options = SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .processLifetime)

    fileprivate static func makeTranscriber() async throws -> SpeechTranscriber {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US"))
        else { throw AppleSpeechError.unavailable }
        return SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                 reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
    }

    fileprivate static func format(for transcriber: SpeechTranscriber) async throws -> AVAudioFormat {
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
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

    init(onPartial: @escaping @MainActor (String) -> Void) {
        self.onPartial = onPartial
        let (stream, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
        self.input = input
        setup = Task { [weak self] in try await self?.start(reading: stream) }
    }

    private func start(reading stream: AsyncStream<AnalyzerInput>) async throws {
        let transcriber = try await AppleSpeechEngine.makeTranscriber()
        let format = try await AppleSpeechEngine.format(for: transcriber)
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: AppleSpeechEngine.options)
        try Task.checkCancellation()
        self.analyzer = analyzer
        results = Task { [weak self] in
            for try await result in transcriber.results {
                guard let self else { return }
                self.transcript.apply(String(result.text.characters), isFinal: result.isFinal)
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
