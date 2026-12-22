import Foundation

enum EngineChoice: String, CaseIterable, Identifiable {
    case speech, dictation, fluid, cohere

    var id: Self { self }
    var name: String {
        switch self {
        case .speech: "Apple Speech"
        case .dictation: "Apple Dictation"
        case .fluid: "Fluid Speech Mini"
        case .cohere: "Cohere Nano"
        }
    }

    /// Which of Apple's recognizers types while the owner talks.
    var live: AppleSpeechEngine.Kind { self == .dictation ? .dictation : .speech }

    /// The downloaded model that corrects the live text on stop.
    var model: LocalModel? {
        switch self {
        case .speech, .dictation: nil
        case .fluid: .fluid
        case .cohere: .cohere
        }
    }
}

/// Choices shared by the app and the keyboard, through the App Group.
struct Settings {
    enum Key {
        static let controlsOnLeft = "controlsOnLeft"
        static let removesFillers = "removesFillers"
        static let engine = "engine"
        static let keyboardReady = "keyboardReady"
    }

    /// UserDefaults is documented as thread-safe.
    nonisolated(unsafe) static let store = UserDefaults(suiteName: AppGroup.id) ?? .standard

    var store = Self.store

    var controlsOnLeft: Bool {
        get { store.bool(forKey: Key.controlsOnLeft) }
        nonmutating set { store.set(newValue, forKey: Key.controlsOnLeft) }
    }
    var removesFillers: Bool { store.object(forKey: Key.removesFillers) as? Bool ?? true }
    var engine: EngineChoice { store.string(forKey: Key.engine).flatMap(EngineChoice.init) ?? .speech }

    /// Applies the cleanup setting.
    func clean(_ text: String) -> String {
        removesFillers ? DictatedText.removingFillers(from: text) : text
    }
}
