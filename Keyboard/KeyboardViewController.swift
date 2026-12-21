import UIKit

final class KeyboardViewController: UIInputViewController {
    /// One per process, so it survives iOS rebuilding this view controller.
    private static let session = DictationSession { WebMicCapture(host: $0) }

    private let strip = StripView()
    private let settings = Settings()
    private let haptic = UIImpactFeedbackGenerator(style: .medium)
    private var session: DictationSession { Self.session }
    private var startedThisPress = false
    private var deleteTimer: Timer?
    private var loggedLayout = ""

    private static let hint = "Tap the mic and talk"

    override func viewDidLoad() {
        super.viewDidLoad()
        strip.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(strip)
        let height = view.heightAnchor.constraint(equalToConstant: StripView.height)
        height.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            height,
            strip.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            strip.topAnchor.constraint(equalTo: view.topAnchor),
            strip.heightAnchor.constraint(equalToConstant: StripView.height),
        ])
        strip.mic.addTarget(self, action: #selector(micDown), for: .touchDown)
        strip.mic.addTarget(self, action: #selector(micUp), for: .touchUpInside)
        strip.mic.addTarget(self, action: #selector(micCancelled), for: [.touchUpOutside, .touchCancel])
        strip.delete.addTarget(self, action: #selector(deleteDown), for: .touchDown)
        strip.delete.addTarget(self, action: #selector(deleteUp),
                               for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        strip.returnKey.addTarget(self, action: #selector(insertReturn), for: .touchUpInside)
        strip.globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        strip.showHint(Self.hint)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        strip.controlsOnLeft = settings.controlsOnLeft
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        Diagnostics.log("Keyboard appeared, full access \(hasFullAccess), \(Diagnostics.memory())")
        guard hasFullAccess else {
            strip.showHint("Turn on Full Access in Settings")
            return
        }
        settings.store.set(true, forKey: Settings.Key.keyboardReady)
        session.attach(self, host: view)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        deleteUp()
        session.detach(self)
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        strip.showsGlobe = needsInputModeSwitchKey
        // Without our globe, iOS draws its own, plus a mic. They land on the
        // strip when the phone is closed, and below or beside it when open.
        strip.avoidsSystemButtons = !needsInputModeSwitchKey && traitCollection.horizontalSizeClass == .compact
        let layout = "Layout \(Int(view.bounds.width))x\(Int(view.bounds.height)), "
            + "needs globe \(needsInputModeSwitchKey), classes \(traitCollection.horizontalSizeClass.rawValue)"
            + "/\(traitCollection.verticalSizeClass.rawValue)"
        if layout != loggedLayout {
            loggedLayout = layout
            Diagnostics.log(layout)
        }
    }

    // MARK: - Mic

    // Recording starts on touch-down, which saves the length of the press.
    // That press's touch-up is ignored; the next tap stops.
    @objc private func micDown() {
        guard session.phase == .idle, hasFullAccess else { return }
        startedThisPress = true
        haptic.prepare()
        session.start()
    }

    @objc private func micUp() {
        if startedThisPress { startedThisPress = false } else { session.stop() }
    }

    @objc private func micCancelled() { startedThisPress = false }

    // MARK: - Delete and return

    @objc private func deleteDown() {
        textDocumentProxy.deleteBackward()
        deleteTimer?.invalidate()
        let timer = Timer(fire: Date() + 0.4, interval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.textDocumentProxy.deleteBackward() }
        }
        RunLoop.main.add(timer, forMode: .common)
        deleteTimer = timer
    }

    @objc private func deleteUp() {
        deleteTimer?.invalidate()
        deleteTimer = nil
    }

    @objc private func insertReturn() { textDocumentProxy.insertText("\n") }
}

extension KeyboardViewController: DictationDisplay {
    func dictationChanged(to phase: DictationSession.Phase) {
        strip.mic.phase = phase
        switch phase {
        case .idle: strip.showHint(Self.hint)
        case .starting: strip.showHint("Starting…")
        case .recording:
            haptic.impactOccurred()
            strip.showHint("Listening…")
        case .transcribing: break
        }
    }

    func dictationHeard(_ text: String) { strip.showWords(text) }
    func dictationLevel(_ level: Float) { strip.mic.push(level: level) }
    func dictationMessage(_ message: String) { strip.showHint(message) }

    func dictationFinished(_ text: String) {
        textDocumentProxy.insertText(DictatedText.spaced(text, after: textDocumentProxy.documentContextBeforeInput))
    }
}
