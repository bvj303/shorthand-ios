/// A recognizer the keyboard can use. Swapping engines means adding one of these.
@MainActor
protocol SpeechEngine: AnyObject {
    /// Gets the model ready, so the first dictation doesn't wait for it.
    func prepare() async throws
    /// Begins one dictation. Audio may be appended right away.
    func makeUtterance(onPartial: @escaping @MainActor (String) -> Void) -> any SpeechUtterance
}

/// One dictation, from tap to tap.
@MainActor
protocol SpeechUtterance: AnyObject {
    /// Everything recognized so far, settled or not.
    var text: String { get }
    func append(_ samples: [Float], sampleRate: Double)
    func finish() async throws -> String
    func cancel()
}
