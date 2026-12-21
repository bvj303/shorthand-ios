import AVFAudio
import SwiftUI

@main
struct ShorthandApp: App {
    var body: some Scene {
        WindowGroup { SetupView() }
    }
}

/// Grants the microphone permission the keyboard borrows, installs the speech
/// model, and gives a place to try the keyboard.
struct SetupView: View {
    @State private var microphone = "Checking…"
    @State private var model = "Checking…"
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Status") {
                    LabeledContent("Microphone", value: microphone)
                    LabeledContent("Speech model", value: model)
                }
                Section("Turn on the keyboard") {
                    Text("In Settings, go to General › Keyboard › Keyboards › Add New Keyboard and choose Shorthand. Then tap Shorthand in that list and turn on Allow Full Access.")
                }
                Section("Try it") {
                    TextField("Tap here, then switch to Shorthand", text: $text, axis: .vertical)
                        .lineLimit(4...)
                }
            }
            .navigationTitle("Shorthand")
        }
        .task {
            microphone = await AVAudioApplication.requestRecordPermission() ? "Allowed" : "Off. Allow it in Settings"
            do {
                try await AppleSpeechEngine().prepare()
                model = "Ready"
            } catch {
                model = "Not available"
                Diagnostics.log("Speech model failed: \(error)")
            }
        }
    }
}
