import UIKit

/// Whatever is showing the current dictation.
@MainActor
protocol DictationDisplay: AnyObject {
    func dictationChanged(to phase: DictationSession.Phase)
    /// The dictation so far. Replaces the text from the previous call.
    func dictationHeard(_ text: String)
    func dictationLevel(_ level: Float)
    /// The settled text. Replaces the text from the last `dictationHeard`.
    func dictationFinished(_ text: String)
    /// Leave the typed text as it is; nothing more will replace it.
    func dictationKeepTyped()
    func dictationMessage(_ message: String)
}

/// Runs one dictation at a time: microphone in, text out.
///
/// Outlives any one keyboard view, because iOS can rebuild the view while the
/// process lives, for example when the phone folds.
@MainActor
final class DictationSession {
    enum Phase: Equatable { case idle, starting, recording, transcribing }

    struct Limits {
        var recording = 180.0
        var mic = Duration.milliseconds(2500)
        var stop = Duration.seconds(2)
        var finish = Duration.seconds(8)
        /// How long a dictation survives with no keyboard on screen.
        var hidden = Duration.seconds(5)
    }

    private(set) var phase: Phase = .idle {
        didSet { if phase != oldValue { display?.dictationChanged(to: phase) } }
    }

    private let makeMicrophone: (UIView) -> any Microphone
    private let makeEngine: (EngineChoice) -> any SpeechEngine
    private let limits: Limits
    private let settings: Settings

    private weak var display: (any DictationDisplay)?
    private weak var host: UIView?
    private var engine: (any SpeechEngine)?
    private var engineChoice: EngineChoice?
    private var preparation: Task<Void, Never>?
    private var utterance: (any SpeechUtterance)?
    private var microphone: (any Microphone)?
    private var watchdog: Task<Void, Never>?
    private var hiddenTimer: Task<Void, Never>?
    /// Finished while no keyboard was showing, for example mid-fold.
    private var undelivered: String?
    /// What the current display has typed for this dictation.
    private var typed = ""
    /// Words of this dictation that an earlier display typed and kept.
    private var kept = ""
    private var attempt = 1
    private var stopping = false
    private var tappedAt = Date()
    private var stoppedAt = Date()
    private var sampleRate = 48_000.0
    private var sampleCount = 0
    private var heardWords = false
    private var unhealthyRebuilds = 0

    init(settings: Settings = Settings(), limits: Limits = Limits(),
         makeEngine: @escaping (EngineChoice) -> any SpeechEngine,
         makeMicrophone: @escaping (UIView) -> any Microphone) {
        self.settings = settings
        self.limits = limits
        self.makeEngine = makeEngine
        self.makeMicrophone = makeMicrophone
    }

    // MARK: - Showing and hiding

    /// Call when a keyboard appears. Gets WebKit and the speech model ready, so
    /// the first tap waits for neither.
    func attach(_ display: any DictationDisplay, host: UIView) {
        if self.display !== display {
            keepTyped()
            // The app can still hold the old view's words as unsettled, where
            // the new view's first words would replace them.
            if !kept.isEmpty { display.dictationKeepTyped() }
        }
        self.display = display
        self.host = host
        hiddenTimer?.cancel()
        display.dictationChanged(to: phase)
        if let text = undelivered {
            undelivered = nil
            display.dictationFinished(text)
        }
        if phase == .idle {
            readyMicrophone(in: host)
            prepareEngine()
        } else if let microphone, !microphone.isHosted(in: host) {
            Diagnostics.log("Keyboard view replaced during \(phase); moving the recorder")
            microphone.move(to: host)
        }
        if phase != .idle, typed.isEmpty, let utterance { type(utterance.text) }
    }

    /// Call when a keyboard goes away. The microphone never stays on for long
    /// with nothing on screen.
    func detach(_ display: any DictationDisplay) {
        guard self.display === display else { return }
        keepTyped()
        self.display = nil
        guard phase != .idle else { return }
        hiddenTimer?.cancel()
        hiddenTimer = after(limits.hidden) { session in
            session.undelivered = nil
            guard session.phase != .idle else { return }
            session.microphone?.stop()
            session.abandon("Dictation dropped because the keyboard closed")
        }
    }

    private func prepareEngine() {
        let choice = settings.engine
        if choice != engineChoice {
            preparation?.cancel()
            preparation = nil
            engine = makeEngine(choice)
            engineChoice = choice
        }
        guard preparation == nil, let engine else { return }
        let began = Date()
        preparation = Task {
            do {
                try await engine.prepare()
                Diagnostics.log("Engine \(choice.rawValue) ready in \(Self.ms(since: began)) ms, \(Diagnostics.memory())")
            } catch {
                guard choice == engineChoice, !Task.isCancelled else { return }
                Diagnostics.log("Engine \(choice.rawValue) failed: \(error)")
                preparation = nil
                if phase == .idle { display?.dictationMessage("Speech isn't ready. Open the Shorthand app") }
            }
        }
    }

    #if DEBUG
    func waitUntilPrepared() async { await preparation?.value }

    /// Asks `makeMicrophone` for a new one, now or when a keyboard next appears.
    func replaceMicrophone() {
        guard phase == .idle else { return }
        microphone?.tearDown()
        microphone = nil
        if display != nil, let host { readyMicrophone(in: host) }
    }
    #endif

    private func readyMicrophone(in host: UIView) {
        if microphone?.isHosted(in: host) != true { rebuildMicrophone(in: host) }
    }

    private func rebuildMicrophone(in host: UIView) {
        microphone?.tearDown()
        let fresh = makeMicrophone(host)
        fresh.onEvent = { [weak self] in self?.handle($0) }
        microphone = fresh
    }

    // MARK: - Start and stop

    func start() {
        guard phase == .idle, let host else { return }
        tappedAt = Date()
        prepareEngine()
        readyMicrophone(in: host)
        guard let engine else { return }
        attempt = 1
        stopping = false
        sampleCount = 0
        heardWords = false
        undelivered = nil
        typed = ""
        kept = ""
        phase = .starting
        utterance = engine.makeUtterance { [weak self] in self?.heard($0) }
        microphone?.start()
        watchForAudio()
    }

    func stop() {
        guard phase == .starting || phase == .recording, !stopping else { return }
        stopping = true
        stoppedAt = Date()
        watchdog?.cancel()
        guard phase == .recording else {
            microphone?.stop()
            abandon("Stopped before the mic opened")
            return
        }
        // The page sends its last audio, then "stopped". Don't wait forever.
        watchdog = after(limits.stop) { session in
            Diagnostics.log("No stop confirmation from the page")
            session.transcribe()
        }
        microphone?.stop()
    }

    private func abandon(_ reason: String, message: String? = nil) {
        watchdog?.cancel()
        utterance?.cancel()
        utterance = nil
        keepTyped()
        phase = .idle
        Diagnostics.log("\(reason), \(Diagnostics.memory())")
        if let message { display?.dictationMessage(message) }
    }

    // MARK: - Microphone

    /// getUserMedia can hang without an error, or open and deliver nothing.
    private func watchForAudio() {
        watchdog?.cancel()
        watchdog = after(limits.mic) { $0.micFailed("No audio in time") }
    }

    /// One retry with a fresh web view, then give up.
    private func micFailed(_ reason: String) {
        guard phase == .starting else { return }
        guard attempt == 1, let host else {
            microphone?.stop()
            abandon("Mic failed twice: \(reason)", message: "Mic didn't start. Tap to try again")
            return
        }
        Diagnostics.log("\(reason); retrying with a fresh web view")
        attempt = 2
        rebuildMicrophone(in: host)
        microphone?.start()
        watchForAudio()
    }

    private func handle(_ event: MicrophoneEvent) {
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
        case .unhealthy:
            // In the reference project, a page like this later hung on start.
            guard phase == .idle, unhealthyRebuilds < 3, let host else { return }
            unhealthyRebuilds += 1
            Diagnostics.log("Page failed its health check; rebuild \(unhealthyRebuilds)")
            rebuildMicrophone(in: host)
        case .samples(let chunk):
            receive(chunk)
        case .interrupted(let reason):
            // Once audio has arrived, "stopped" follows and keeps the text.
            Diagnostics.log("Mic interrupted: \(reason)")
            if !stopping { micFailed("Mic ended before any audio") }
        case .stopped:
            transcribe()
        case .failed(let message):
            guard phase == .starting || phase == .recording else { return }
            abandon("getUserMedia failed: \(message)", message: "Mic error. Tap to try again")
        case .processTerminated:
            Diagnostics.log("WebKit process ended during \(phase)")
            microphone?.tearDown()
            microphone = nil
            if phase == .recording { transcribe() } else { micFailed("WebKit process ended") }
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
        display?.dictationLevel(AudioLevel.normalized(chunk))
        sampleCount += chunk.count
        if Double(sampleCount) >= limits.recording * sampleRate { stop() }
    }

    // MARK: - Text

    private func heard(_ text: String) {
        guard phase == .recording || phase == .transcribing else { return }
        if !heardWords {
            heardWords = true
            Diagnostics.log("First words \(Self.ms(since: tappedAt)) ms after tap")
        }
        type(text)
    }

    private func type(_ raw: String) {
        let text = DictatedText.remainder(of: settings.clean(raw), after: kept)
        // Apple's recognizer can report silence as "..".
        guard let display, text != typed, DictatedText.hasWords(text) else { return }
        typed = text
        display.dictationHeard(text)
    }

    /// Hands the typed text over to the app for good, so that whatever types
    /// next carries on after it.
    private func keepTyped() {
        guard !typed.isEmpty else { return }
        kept += " " + typed
        typed = ""
        display?.dictationKeepTyped()
    }

    private func transcribe() {
        guard phase == .recording, let utterance else { return }
        // The page also stops by itself, when the microphone goes away.
        if !stopping { stoppedAt = Date() }
        phase = .transcribing
        watchdog?.cancel()
        watchdog = after(limits.finish) { session in
            Diagnostics.log("Recognizer didn't finish in time; using what it had")
            session.complete(utterance, with: utterance.text)
        }
        Task {
            do {
                complete(utterance, with: try await utterance.finish())
            } catch {
                Diagnostics.log("Recognizer failed: \(error)")
                complete(utterance, with: utterance.text)
            }
        }
    }

    /// The first caller wins: the recognizer, or the timeout.
    private func complete(_ finished: any SpeechUtterance, with raw: String) {
        guard utterance === finished else { return }
        watchdog?.cancel()
        finished.cancel()
        utterance = nil
        var text = settings.clean(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        if !DictatedText.hasWords(text) { text = "" }
        let heardNothing = text.isEmpty && typed.isEmpty && kept.isEmpty
        text = DictatedText.remainder(of: text, after: kept)
        if text.isEmpty { text = typed }
        typed = ""
        phase = .idle
        Diagnostics.log(String(format: "Finished: %.1f s audio, %d characters, %d ms after stop, %@",
                               Double(sampleCount) / sampleRate, text.count, Self.ms(since: stoppedAt),
                               Diagnostics.memory()))
        if heardNothing {
            display?.dictationMessage("No speech heard")
        } else if !text.isEmpty {
            if let display { display.dictationFinished(text) } else { undelivered = text }
        }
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
