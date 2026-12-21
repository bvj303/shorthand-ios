#if DEBUG
import UIKit

/// Plays a fixed dictation through the real session and keyboard, because the
/// simulator has no speech model. Turn it on with the `scriptedDictation`
/// default in the App Group.
@MainActor
enum ScriptedDictation {
    static var isOn: Bool { Settings.store.bool(forKey: "scriptedDictation") }

    /// Later guesses correct earlier ones, as a recognizer's do.
    fileprivate static let guesses = [
        "Um", "Um, the whether", "Um, the weather is", "Um, the weather is nice too",
        "Um, the weather is nice today", "Um, the weather is nice today, uh, so let's walk",
    ]
    fileprivate static let result = "Um, the weather is nice today, uh, so let's walk."

    static func makeSession() -> DictationSession {
        DictationSession(makeEngine: { _ in Engine() }) { Mic(host: $0) }
    }

    private final class Engine: SpeechEngine {
        func prepare() async throws {}
        func makeUtterance(onPartial: @escaping @MainActor (String) -> Void) -> any SpeechUtterance {
            Utterance(onPartial: onPartial)
        }
    }

    private final class Utterance: SpeechUtterance {
        private(set) var text = ""
        private let onPartial: @MainActor (String) -> Void
        private var chunks = 0

        init(onPartial: @escaping @MainActor (String) -> Void) { self.onPartial = onPartial }

        func append(_ samples: [Float], sampleRate: Double) {
            chunks += 1
            guard chunks.isMultiple(of: 5), chunks / 5 <= guesses.count else { return }
            text = guesses[chunks / 5 - 1]
            onPartial(text)
        }
        func finish() async throws -> String { result }
        func cancel() {}
    }

    private final class Mic: Microphone {
        var onEvent: ((MicrophoneEvent) -> Void)?
        private weak var host: UIView?
        private var task: Task<Void, Never>?

        init(host: UIView) { self.host = host }
        func isHosted(in host: UIView) -> Bool { self.host === host }
        func move(to host: UIView) { self.host = host }
        func start() {
            onEvent?(.started(sampleRate: 48_000, getUserMediaMs: 0))
            task = Task { [weak self] in
                while !Task.isCancelled {
                    self?.onEvent?(.samples([Float.random(in: 0.01...0.2)]))
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }
        func stop() { task?.cancel(); onEvent?(.stopped) }
        func tearDown() { task?.cancel(); onEvent = nil }
    }
}
#endif
