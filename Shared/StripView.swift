import UIKit

/// The whole keyboard: a preview line with delete, return and the mic grouped
/// at one side. Nothing sits in the center, which is the fold on an open
/// iPhone Duo in landscape.
final class StripView: UIView {
    static let height: CGFloat = 50

    let mic = MicButton()
    let delete = StripView.key("delete.left", label: "Delete")
    let returnKey = StripView.key("return", label: "Return")
    let globe = StripView.key("globe", label: "Next keyboard")
    let preview = UILabel()

    var controlsOnLeft = false { didSet { if controlsOnLeft != oldValue { setNeedsLayout() } } }
    var showsGlobe = true { didSet { if showsGlobe != oldValue { setNeedsLayout() } } }
    /// True when iOS draws its own globe and mic over the strip's ends.
    var avoidsSystemButtons = false {
        didSet { if avoidsSystemButtons != oldValue { setNeedsLayout() } }
    }

    private static let keyWidth: CGFloat = 44
    private static let micWidth: CGFloat = 64
    private static let gap: CGFloat = 4
    private static let edge: CGFloat = 6
    /// Clears the system's globe and mic, which the safe area leaves out.
    private static let systemButtonInset: CGFloat = 54

    override init(frame: CGRect) {
        super.init(frame: frame)
        preview.font = .systemFont(ofSize: 17)
        preview.lineBreakMode = .byTruncatingHead
        [preview, delete, returnKey, globe, mic].forEach(addSubview)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func showHint(_ text: String) {
        preview.text = text
        preview.textColor = .secondaryLabel
    }

    func showWords(_ text: String) {
        preview.text = text
        preview.textColor = .label
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        globe.isHidden = !showsGlobe
        let inset = avoidsSystemButtons ? Self.systemButtonInset : Self.edge
        // Placed from the controls' outer edge inward, then mirrored for the right.
        var x = inset
        func place(_ view: UIView, width: CGFloat) {
            view.frame = frame(from: x, width: width)
            x += width + Self.gap
        }
        place(mic, width: Self.micWidth)
        place(returnKey, width: Self.keyWidth)
        place(delete, width: Self.keyWidth)
        var end = bounds.width - inset
        if showsGlobe {
            globe.frame = frame(from: end - Self.keyWidth, width: Self.keyWidth)
            end -= Self.keyWidth + Self.gap
        }
        x += Self.gap
        preview.frame = frame(from: x, width: max(0, end - x - Self.gap))
    }

    private func frame(from start: CGFloat, width: CGFloat) -> CGRect {
        CGRect(x: controlsOnLeft ? start : bounds.width - start - width, y: 3, width: width, height: bounds.height - 6)
    }

    private static func key(_ symbol: String, label: String) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: symbol)
        configuration.preferredSymbolConfigurationForImage = .init(pointSize: 19)
        configuration.baseForegroundColor = .label
        configuration.contentInsets = .zero
        let button = UIButton(configuration: configuration)
        button.accessibilityLabel = label
        return button
    }
}

/// Blue with a mic when idle, red with a moving level while listening.
final class MicButton: UIControl {
    var phase: DictationSession.Phase = .idle { didSet { update() } }

    private let icon = UIImageView(image: UIImage(systemName: "mic.fill"))
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let bars = (0..<5).map { _ in UIView() }
    private var levels = [CGFloat](repeating: 0, count: 5)

    override init(frame: CGRect) {
        super.init(frame: frame)
        icon.tintColor = .white
        icon.contentMode = .scaleAspectFit
        spinner.color = .white
        for bar in bars {
            bar.backgroundColor = .white
            bar.layer.cornerRadius = 2
        }
        (bars + [icon, spinner]).forEach {
            $0.isUserInteractionEnabled = false
            addSubview($0)
        }
        isAccessibilityElement = true
        accessibilityTraits = .button
        update()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.7 : 1 } }

    func push(level: Float) {
        levels.removeFirst()
        levels.append(CGFloat(level))
        UIView.animate(withDuration: 0.08) { self.layoutBars() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        icon.frame = CGRect(x: bounds.midX - 12, y: bounds.midY - 12, width: 24, height: 24)
        spinner.center = CGPoint(x: bounds.midX, y: bounds.midY)
        layoutBars()
    }

    private func layoutBars() {
        for (index, bar) in bars.enumerated() {
            let height = 4 + levels[index] * (bounds.height - 18)
            bar.frame = CGRect(x: bounds.midX - 18 + CGFloat(index) * 8, y: bounds.midY - height / 2,
                               width: 4, height: height)
        }
    }

    private func update() {
        let busy = phase == .starting || phase == .transcribing
        icon.isHidden = phase != .idle
        bars.forEach { $0.isHidden = phase != .recording }
        if phase != .recording { levels = levels.map { _ in 0 } }
        busy ? spinner.startAnimating() : spinner.stopAnimating()
        backgroundColor = switch phase {
        case .idle: .systemBlue
        case .recording: .systemRed
        case .starting, .transcribing: .systemGray
        }
        accessibilityLabel = switch phase {
        case .idle: "Dictate"
        case .starting: "Starting microphone"
        case .recording: "Stop dictating"
        case .transcribing: "Finishing"
        }
        setNeedsLayout()
    }
}
