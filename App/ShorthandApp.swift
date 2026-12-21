import AVFAudio
import SwiftUI

@main
struct ShorthandApp: App {
    var body: some Scene {
        WindowGroup { SetupView() }
    }
}

/// Setup, settings and somewhere to try the keyboard.
struct SetupView: View {
    private enum Model: Equatable { case checking, ready, failed }

    @AppStorage(Settings.Key.controlsOnLeft, store: Settings.store) private var controlsOnLeft = false
    @AppStorage(Settings.Key.removesFillers, store: Settings.store) private var removesFillers = true
    @AppStorage(Settings.Key.engine, store: Settings.store) private var engine = EngineChoice.speech
    @AppStorage(Settings.Key.keyboardReady, store: Settings.store) private var keyboardReady = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var microphone = AVAudioApplication.shared.recordPermission
    @State private var model = Model.checking
    @State private var downloads = ModelDownloads()
    @State private var text = ""
    @FocusState private var testing: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section("Try it") {
                    TextField("Tap here, then switch to Shorthand", text: $text, axis: .vertical)
                        .lineLimit(3...6)
                        .focused($testing)
                }
                Section {
                    LabeledContent("Microphone", value: microphoneStatus)
                    LabeledContent("Speech model", value: modelStatus)
                    if model == .failed {
                        Button("Try Again") { Task { await prepareModel() } }
                    }
                    LabeledContent("Keyboard", value: keyboardReady ? "Ready" : "Not used yet")
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                } header: {
                    Text("Setup")
                } footer: {
                    Text("In Settings, tap Keyboards, then turn on Shorthand and Allow Full Access. The keyboard needs Full Access to use the microphone. Audio and text stay on this iPhone.")
                }
                Section {
                    Picker("Controls", selection: $controlsOnLeft) {
                        Text("Left").tag(true)
                        Text("Right").tag(false)
                    }
                    Toggle("Remove “um” and “uh”", isOn: $removesFillers)
                    Picker("Speech engine", selection: $engine) {
                        ForEach(EngineChoice.allCases) { Text($0.name).tag($0) }
                    }
                    if let choice = engine.model { ModelRow(model: choice, downloads: downloads) }
                } header: {
                    Text("Settings")
                } footer: {
                    Text(engineNote)
                }
            }
            .navigationTitle("Shorthand")
        }
        .task {
            _ = await AVAudioApplication.requestRecordPermission()
            microphone = AVAudioApplication.shared.recordPermission
        }
        .task(id: engine) { await prepareModel() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { microphone = AVAudioApplication.shared.recordPermission }
        }
        #if DEBUG
        // Opens straight to the keyboard for layout checks.
        .onAppear {
            let arguments = ProcessInfo.processInfo.arguments
            // Picks and downloads an engine, for measuring one on a phone.
            if let flag = arguments.firstIndex(of: "-useEngine"), flag + 1 < arguments.count,
               let choice = EngineChoice(rawValue: arguments[flag + 1]) {
                engine = choice
                if let model = choice.model, downloads.state(of: model) != .installed { downloads.start(model) }
            }
            Settings.store.set(arguments.contains("-playSamples"), forKey: "playSamples")
            if arguments.contains("-focusTestBox") { testing = true }
        }
        #endif
    }

    private var microphoneStatus: String {
        switch microphone {
        case .granted: "Allowed"
        case .denied: "Off. Turn it on in Settings"
        default: "Not asked yet"
        }
    }

    private var engineNote: String {
        let applies = "Changes apply the next time the keyboard opens."
        let correction = "Apple's engine types while you talk, then this one corrects the text when you stop. The first use after a download can take a while to get ready."
        return switch engine {
        case .speech, .dictation: applies
        case .fluid: "\(correction) \(applies)\n\nFluid Speech Mini by FluidVoice, CC BY 4.0. Built on Parakeet by NVIDIA and Parakeet Ultra by Moondream."
        case .cohere: "\(correction) \(applies)\n\nCohere Transcribe 2.0 Nano by Cohere Labs, Apache 2.0."
        }
    }

    private var modelStatus: String {
        switch model {
        case .checking: "Getting ready…"
        case .ready: "Ready"
        case .failed: "Not available"
        }
    }

    private func prepareModel() async {
        model = .checking
        do {
            try await AppleSpeechEngine(kind: engine.live).prepare()
            model = .ready
        } catch {
            guard !Task.isCancelled else { return }
            Diagnostics.log("App couldn't prepare \(engine.rawValue): \(error)")
            model = .failed
        }
    }
}
