import CoreML
import FluidAudio
import Foundation

/// Runs a downloaded speech model on this device. Loads only from the folder
/// it's given, and never uses the network.
public actor LocalRecognizer {
    public enum Model: Sendable { case fluidSpeechMini, cohereNano }

    private enum Loaded {
        case parakeet(AsrManager)
        case cohere(CoherePipeline, CoherePipeline.LoadedModels)
    }

    private let model: Model
    private let folder: URL
    private var loaded: Loaded?

    public init(_ model: Model, folder: URL) {
        self.model = model
        self.folder = folder
        // FluidAudio's debug log includes transcripts. Dictated text is never logged.
        AppLogger.minimumLevel = .fault
        AppLogger.mirrorsToConsole = false
    }

    public func load() async throws {
        guard loaded == nil else { return }
        switch model {
        case .fluidSpeechMini:
            // Same layout as Parakeet v3, which it was made from.
            let manager = AsrManager()
            try await manager.loadModels(AsrModels.loadLocal(from: folder, version: .v3))
            loaded = .parakeet(manager)
        case .cohereNano:
            let models = try await CoherePipeline.loadModels(
                encoderDir: folder, decoderDir: folder, vocabDir: folder, model: .transcribe2Nano,
                computeUnits: .cpuAndNeuralEngine, wordTimestamps: false)
            loaded = .cohere(CoherePipeline(), models)
        }
    }

    /// Takes 16 kHz mono audio.
    public func transcribe(_ samples: [Float]) async throws -> String {
        try await load()
        switch loaded {
        case .parakeet(let manager):
            var state = TdtDecoderState.make()
            return try await manager.transcribe(samples, decoderState: &state).text
        case .cohere(let pipeline, let models):
            return try await pipeline.transcribeLong(audio: samples, models: models).text
        case nil:
            return ""
        }
    }
}
