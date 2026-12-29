import UIKit

/// A passive recognizer used only to timestamp a real finger touch before WebKit asks
/// the WKUIDelegate to create a target=_blank / window.open web view.
final class EarlyTouchGestureRecognizer: UIGestureRecognizer {
    private let onTouch: () -> Void

    init(onTouch: @escaping () -> Void) {
        self.onTouch = onTouch
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        requiresExclusiveTouchType = false
    }

    required init?(coder: NSCoder) {
        self.onTouch = {}
        super.init(coder: coder)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if touches.contains(where: { $0.type == .direct }) {
            onTouch()
        }
        state = .failed
    }
}
