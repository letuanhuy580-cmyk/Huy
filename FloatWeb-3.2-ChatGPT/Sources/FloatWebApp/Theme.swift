import UIKit

/// Design tokens: navy surfaces with electric blue and cyan accents.
enum FloatWebTheme {
    static let ink = UIColor(red: 0.018, green: 0.035, blue: 0.075, alpha: 1)
    static let navy = UIColor(red: 0.035, green: 0.075, blue: 0.145, alpha: 1)
    static let surface = UIColor(red: 0.070, green: 0.120, blue: 0.210, alpha: 1)
    static let cyan = UIColor(red: 0.22, green: 0.78, blue: 0.98, alpha: 1)
    static let muted = UIColor(red: 0.66, green: 0.73, blue: 0.84, alpha: 1)
    static let glassStroke = UIColor.white.withAlphaComponent(0.13)
    static let glassFill = UIColor.white.withAlphaComponent(0.065)
}

/// Translucent panel. Falls back to an opaque surface when Reduce Transparency is on.
final class GlassView: UIView {
    var contentView: UIView { effectView.contentView }

    private let effectView = UIVisualEffectView(effect: nil)
    private let cornerRadius: CGFloat

    init(cornerRadius: CGFloat) {
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        overrideUserInterfaceStyle = .dark
        layer.cornerRadius = cornerRadius
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = FloatWebTheme.glassStroke.cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.22
        layer.shadowRadius = 10
        layer.shadowOffset = CGSize(width: 0, height: 5)

        effectView.translatesAutoresizingMaskIntoConstraints = false
        effectView.clipsToBounds = true
        effectView.layer.cornerRadius = cornerRadius
        effectView.layer.cornerCurve = .continuous
        addSubview(effectView)
        NSLayoutConstraint.activate([
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        applyTransparencyPreference()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applyTransparencyPreference),
            name: UIAccessibility.reduceTransparencyStatusDidChangeNotification,
            object: nil
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: cornerRadius).cgPath
    }

    @objc private func applyTransparencyPreference() {
        if UIAccessibility.isReduceTransparencyEnabled {
            effectView.effect = nil
            effectView.backgroundColor = FloatWebTheme.surface
        } else {
            effectView.effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
            effectView.backgroundColor = FloatWebTheme.glassFill
        }
    }
}

/// Padded label used for short status messages over the page.
final class ToastLabel: UILabel {
    private let inset = UIEdgeInsets(top: 9, left: 14, bottom: 9, right: 14)

    init() {
        super.init(frame: .zero)
        font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 13, weight: .medium), maximumPointSize: 20)
        adjustsFontForContentSizeCategory = true
        textColor = .white
        textAlignment = .center
        numberOfLines = 3
        backgroundColor = FloatWebTheme.surface.withAlphaComponent(0.96)
        layer.cornerRadius = 14
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = FloatWebTheme.glassStroke.cgColor
        layer.masksToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func textRect(forBounds bounds: CGRect, limitedToNumberOfLines numberOfLines: Int) -> CGRect {
        let text = super.textRect(forBounds: bounds.inset(by: inset), limitedToNumberOfLines: numberOfLines)
        return text.inset(by: UIEdgeInsets(top: -inset.top, left: -inset.left, bottom: -inset.bottom, right: -inset.right))
    }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: inset))
    }
}
