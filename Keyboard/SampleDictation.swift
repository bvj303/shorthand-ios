#if DEBUG
import AVFAudio
import UIKit

/// Plays recordings through the real engines, to measure speed and memory in
/// the keyboard without anyone talking. Put `sample-*.wav` files in the App
/// Group's Library/Caches and launch the app with `-playSamples`. That allows
/// one run, so samples never get typed into another app later.
@MainActor
enum SampleDictation {
    private static var next = 0
    private static var hasStarted = false
    private static let files: [URL] = {
        guard Settings.store.bool(forKey: "playSamples") else { return [] }
        Settings.store.removeObject(forKey: "playSamples")
        guard let folder = AppGroup.container?.appendingPathComponent("Library/Caches") else { return [] }
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return all.filter { $0.lastPathComponent.hasPrefix("sample-") && $0.pathExtension == "wav" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }()

    static var isOn: Bool { !files.isEmpty }

    static func makeSession() -> DictationSession {
        DictationSession(makeEngine: { $0.makeKeyboardEngine() }) {
            next < files.count ? Mic(host: $0) as any Microphone : WebMicCapture(host: $0)
        }
    }

    static func run(_ session: DictationSession) {
        // The keyboard can appear again while the model loads.
        guard isOn, !hasStarted else { return }
        hasStarted = true
        Task {
            await session.waitUntilPrepared()
            while next < files.count {
                Diagnostics.log("Sample \(files[next].lastPathComponent)")
                session.start()
                repeat { try? await Task.sleep(for: .milliseconds(200)) } while session.phase != .idle
                next += 1
            }
            // iOS keeps this process for other apps, so it needs the real mic back.
            session.replaceMicrophone()
            Diagnostics.log("Samples done, \(Diagnostics.memory())")
        }
    }

    private final class Mic: Microphone {
        var onEvent: ((MicrophoneEvent) -> Void)?
        private weak var host: UIView?
        private var task: Task<Void, Never>?

        init(host: UIView) { self.host = host }
        func isHosted(in host: UIView) -> Bool { self.host === host }
        func move(to host: UIView) { self.host = host }
        func stop() { task?.cancel(); onEvent?(.stopped) }
        func tearDown() { task?.cancel(); onEvent = nil }

        func start() {
            guard next < files.count, let file = try? AVAudioFile(forReading: files[next]) else { onEvent?(.failed("sample unreadable")); return }
            let rate = file.processingFormat.sampleRate
            onEvent?(.started(sampleRate: rate, getUserMediaMs: 0))
            task = Task { [weak self] in
                let frames = AVAudioFrameCount(rate / 10)
                while !Task.isCancelled,
                      let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames),
                      (try? file.read(into: buffer, frameCount: frames)) != nil, buffer.frameLength > 0,
                      let channel = buffer.floatChannelData?[0] {
                    self?.onEvent?(.samples(Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))))
                    try? await Task.sleep(for: .milliseconds(100))
                }
                if !Task.isCancelled { self?.onEvent?(.stopped) }
            }
        }
    }
}
#endif
