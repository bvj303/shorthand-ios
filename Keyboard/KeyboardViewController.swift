import UIKit

/// The recording proof: one mic button and a status line. The agreed 50 pt
/// strip replaces this once recording is proven on the phone.
final class KeyboardViewController: UIInputViewController {
    private let session = DictationSession.shared
    private let status = UILabel()
    private let mic = UIButton(configuration: .filled())
    private let globe = UIButton(configuration: .gray())
    private var startedThisPress = false
    private var loggedLayout = ""

    override func viewDidLoad() {
        super.viewDidLoad()
        buildLayout()
        session.onPhase = { [weak self] in self?.show($0) }
        session.onPartial = { [weak self] in self?.status.text = $0 }
        session.onMessage = { [weak self] in self?.status.text = $0 }
        session.onText = { [weak self] in self?.insert($0) }
        show(session.phase)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        Diagnostics.log("Keyboard appeared, full access \(hasFullAccess), \(Diagnostics.memory())")
        guard hasFullAccess else {
            status.text = "Turn on Allow Full Access in Settings"
            return
        }
        session.prepare(in: view)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        Diagnostics.log("Keyboard disappearing during \(session.phase)")
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        globe.isHidden = !needsInputModeSwitchKey
        let layout = "Layout \(Int(view.bounds.width))x\(Int(view.bounds.height)), "
            + "width class \(traitCollection.horizontalSizeClass.rawValue), "
            + "height class \(traitCollection.verticalSizeClass.rawValue), needs globe \(needsInputModeSwitchKey), "
            + "safe area \(view.safeAreaInsets)"
        if layout != loggedLayout {
            loggedLayout = layout
            Diagnostics.log(layout)
        }
    }

    // Recording starts on touch-down, which saves the length of the press.
    // That press's touch-up is ignored; the next tap stops.
    @objc private func pressDown() {
        guard session.phase == .idle, hasFullAccess else { return }
        startedThisPress = true
        session.start(in: view)
    }

    @objc private func pressUp() {
        if startedThisPress { startedThisPress = false } else { session.stop() }
    }

    @objc private func pressCancelled() { startedThisPress = false }

    private func insert(_ text: String) {
        let before = textDocumentProxy.documentContextBeforeInput?.last
        textDocumentProxy.insertText(before.map { !$0.isWhitespace } == true ? " " + text : text)
        status.text = "Inserted"
    }

    private func show(_ phase: DictationSession.Phase) {
        let (title, color): (String, UIColor) = switch phase {
        case .idle: ("Tap to dictate", .systemBlue)
        case .starting: ("Starting mic…", .systemOrange)
        case .recording: ("Listening. Tap to stop", .systemRed)
        case .transcribing: ("Finishing…", .systemGray)
        }
        mic.configuration?.title = title
        mic.configuration?.baseBackgroundColor = color
        if phase == .starting { status.text = "" }
    }

    private func buildLayout() {
        status.text = "Shorthand recording test"
        status.font = .preferredFont(forTextStyle: .footnote)
        status.textColor = .secondaryLabel
        status.lineBreakMode = .byTruncatingHead
        mic.configuration?.image = UIImage(systemName: "mic.fill")
        mic.configuration?.imagePadding = 8
        mic.addTarget(self, action: #selector(pressDown), for: .touchDown)
        mic.addTarget(self, action: #selector(pressUp), for: .touchUpInside)
        mic.addTarget(self, action: #selector(pressCancelled), for: [.touchUpOutside, .touchCancel])
        globe.configuration?.image = UIImage(systemName: "globe")
        globe.accessibilityLabel = "Next keyboard"
        globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        globe.setContentHuggingPriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [globe, mic])
        row.spacing = 8
        let column = UIStackView(arrangedSubviews: [status, row])
        column.axis = .vertical
        column.spacing = 8
        column.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(column)
        let height = view.heightAnchor.constraint(equalToConstant: 110)
        height.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            height,
            mic.heightAnchor.constraint(equalToConstant: 56),
            // Clear of the globe and mic that iOS draws over the bottom corners.
            column.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 64),
            column.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -64),
            column.topAnchor.constraint(equalTo: view.topAnchor, constant: 10),
        ])
    }
}
