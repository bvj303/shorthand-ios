import UIKit

/// Runs one dictation at a time: microphone in, text out.
///
/// Shared by the whole process, because iOS can rebuild the keyboard's view
/// controller (folding the phone, switching apps) while the process lives.
@MainActor
final class DictationSession {
    static let shared = DictationSession()

    enum Phase: Equatable { case idle, starting, recording, transcribing }

    private(set) var phase: Phase = .idle {
        didSet { if phase != oldValue { onPhase?(phase) } }
    }
    var onPhase: ((Phase) -> Void)?
    var onPartial: ((String) -> Void)?
    var onText: ((String) -> Void)?
    var onMessage: ((String) -> Void)?

    private static let maxSeconds = 180.0
    private static let micTimeout = Duration.milliseconds(2500)
    private static let stopTimeout = Duration.seconds(2)
    private static let finishTimeout = Duration.seconds(8)

    private let engine: any SpeechEngine = AppleSpeechEngine()
    private var prepared: Task<Void, Never>?
    private var utterance: (any SpeechUtterance)?
    private var capture: WebMicCapture?
    private weak var host: UIView?
    private var watchdog: Task<Void, Never>?
    private var attempt = 1
    private var stopping = false
    private var tappedAt = Date()
    private var stoppedAt = Date()
    private var sampleRate = 48_000.0
    private var sampleCount = 0
    private var heardPartial = false
    private var unhealthyRebuilds = 0

    // MARK: - Getting ready

    /// Call when the keyboard appears, so the first tap waits for neither the
    /// speech model nor WebKit.
    func prepare(in host: UIView) {
        guard phase == .idle else {
            Diagnostics.log("Keyboard view appeared during \(phase)")
            return
        }
        self.host = host
        if capture?.isHosted(in: host) != true { rebuildCapture(in: host) }
        guard prepared == nil else { return }
        let began = Date()
        prepared = Task { [engine] in
            do {
                try await engine.prepare()
                Diagnostics.log("Speech model ready in \(Self.ms(since: began)) ms, \(Diagnostics.memory())")
            } catch {
                Diagnostics.log("Speech model failed: \(error)")
                self.onMessage?("Speech model isn't ready. Open Shorthand once.")
                self.prepared = nil
            }
        }
    }

    private func rebuildCapture(in host: UIView) {
        capture?.tearDown()
        let fresh = WebMicCapture(host: host)
        fresh.onEvent = { [weak self] in self?.handle($0) }
        capture = fresh
    }

    // MARK: - Start and stop

    func start(in host: UIView) {
        guard phase == .idle else { return }
        tappedAt = Date()
        self.host = host
        if capture?.isHosted(in: host) != true { rebuildCapture(in: host) }
        attempt = 1
        stopping = false
        sampleCount = 0
        heardPartial = false
        phase = .starting
        utterance = engine.makeUtterance { [weak self] text in self?.partial(text) }
        capture?.start()
        armMicWatchdog()
    }

    func stop() {
        guard phase == .starting || phase == .recording, !stopping else { return }
        stopping = true
        stoppedAt = Date()
        watchdog?.cancel()
        capture?.stop()
        guard phase == .recording else {
            abandon("Stopped before the mic opened")
            return
        }
        // The page sends its last audio, then "stopped". Don't wait forever.
        watchdog = after(Self.stopTimeout) { session in
            Diagnostics.log("No stop confirmation from the page")
            session.transcribe()
        }
    }

    private func abandon(_ message: String) {
        watchdog?.cancel()
        utterance?.cancel()
        utterance = nil
        phase = .idle
        Diagnostics.log("\(message), \(Diagnostics.memory())")
        onMessage?(message)
    }

    // MARK: - Microphone

    /// getUserMedia can hang without an error, or open and deliver nothing.
    private func armMicWatchdog() {
        watchdog?.cancel()
        watchdog = after(Self.micTimeout) { session in
            guard session.phase == .starting else { return }
            session.micFailed("No audio in 2.5 s")
        }
    }

    /// One retry with a fresh web view, then give up.
    private func micFailed(_ reason: String) {
        guard attempt == 1, let host else {
            capture?.stop()
            abandon("Mic didn't start. Tap to try again.")
            return
        }
        Diagnostics.log("\(reason); retrying with a fresh web view")
        attempt = 2
        rebuildCapture(in: host)
        capture?.start()
        armMicWatchdog()
    }

    private func handle(_ event: WebMicCapture.Event) {
        switch event {
        case .started(let rate, let getUserMediaMs):
            guard phase == .starting else { return }
            guard rate > 0 else { micFailed("Mic opened at 0 Hz"); return }
            sampleRate = rate
            Diagnostics.log("Mic granted at \(Int(rate)) Hz, getUserMedia \(Int(getUserMediaMs)) ms")
        case .info(let message):
            Diagnostics.log("Page: \(message)")
        case .healthy:
            unhealthyRebuilds = 0
            Diagnostics.log("Recording page ready, \(Diagnostics.memory())")
        case .unhealthy:
            // In the reference project, a page like this later hung on start.
            guard phase == .idle, unhealthyRebuilds < 3, let host else { return }
            unhealthyRebuilds += 1
            Diagnostics.log("Page failed its health check; rebuild \(unhealthyRebuilds)")
            rebuildCapture(in: host)
        case .samples(let chunk):
            receive(chunk)
        case .interrupted(let reason):
            Diagnostics.log("Mic interrupted: \(reason)")
            if phase == .starting, !stopping { micFailed("Mic ended before any audio") }
        case .stopped:
            transcribe()
        case .failed(let message):
            guard phase == .starting || phase == .recording else { return }
            Diagnostics.log("getUserMedia failed: \(message)")
            abandon("Mic error. Tap to try again.")
        case .processTerminated:
            Diagnostics.log("WebKit process ended during \(phase)")
            capture?.tearDown()
            capture = nil
            if phase == .recording {
                transcribe()
            } else if phase == .starting {
                micFailed("WebKit process ended")
            }
        }
    }

    private func receive(_ chunk: [Float]) {
        guard phase == .starting || phase == .recording else { return }
        if phase == .starting {
            // All zeros is a dead microphone, not a quiet room.
            guard !stopping, chunk.contains(where: { $0 != 0 }) else { return }
            watchdog?.cancel()
            phase = .recording
            Diagnostics.log("First audio \(Self.ms(since: tappedAt)) ms after tap, attempt \(attempt)")
        }
        utterance?.append(chunk, sampleRate: sampleRate)
        sampleCount += chunk.count
        if Double(sampleCount) >= Self.maxSeconds * sampleRate { stop() }
    }

    // MARK: - Text

    private func partial(_ text: String) {
        guard phase == .recording || phase == .transcribing else { return }
        if !heardPartial {
            heardPartial = true
            Diagnostics.log("First words \(Self.ms(since: tappedAt)) ms after tap")
        }
        onPartial?(text)
    }

    private func transcribe() {
        guard phase == .recording, let utterance else { return }
        // The page also stops by itself, when the microphone goes away.
        if !stopping { stoppedAt = Date() }
        phase = .transcribing
        watchdog?.cancel()
        watchdog = after(Self.finishTimeout) { session in
            Diagnostics.log("Transcriber didn't finish in 8 s; using what it had")
            session.complete(utterance, with: utterance.text)
        }
        Task {
            do {
                complete(utterance, with: try await utterance.finish())
            } catch {
                Diagnostics.log("Transcription failed: \(error)")
                complete(utterance, with: utterance.text)
            }
        }
    }

    /// The first caller wins: the transcriber, or the timeout.
    private func complete(_ finished: any SpeechUtterance, with text: String) {
        guard utterance === finished else { return }
        watchdog?.cancel()
        finished.cancel()
        utterance = nil
        phase = .idle
        Diagnostics.log(String(format: "Finished: %.1f s audio, %d characters, %d ms after stop, %@",
                               Double(sampleCount) / sampleRate, text.count, Self.ms(since: stoppedAt),
                               Diagnostics.memory()))
        if text.isEmpty { onMessage?("No speech heard") } else { onText?(text) }
    }

    // MARK: - Helpers

    private static func ms(since date: Date) -> Int { Int(Date().timeIntervalSince(date) * 1000) }

    private func after(_ delay: Duration, _ action: @escaping @MainActor (DictationSession) -> Void) -> Task<Void, Never> {
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled else { return }
            action(self)
        }
    }
}
