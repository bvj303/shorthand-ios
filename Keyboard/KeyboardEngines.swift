import LocalSpeech

extension LocalRecognizer: Corrector {}

extension EngineChoice {
    /// The engine for this choice, or Apple's alone until its model is downloaded.
    @MainActor func makeKeyboardEngine() -> any SpeechEngine {
        let live = AppleSpeechEngine(kind: live)
        guard let model else { return live }
        guard let folder = ModelStore.shared?.folder(for: model) else {
            Diagnostics.log("\(rawValue) isn't downloaded; using Apple's text")
            return live
        }
        let kind: LocalRecognizer.Model = switch model {
        case .fluid: .fluidSpeechMini
        case .cohere: .cohereNano
        }
        return CorrectingEngine(live: live, corrector: LocalRecognizer(kind, folder: folder))
    }
}
