import Observation
import UIKit

/// Whether the keyboard (software keyboard, or the shortcut bar of a hardware keyboard) is on screen,
/// from the system's own keyboard notifications: no fixed heights, and interactive dismissal is
/// reported when it finishes. Used only to hide the bottom recorder while someone types.
@MainActor
@Observable
final class KeyboardObserver {
    private(set) var isVisible = false
    @ObservationIgnored private var tokens: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        tokens.append(center.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil,
                                         queue: .main) { [weak self] note in
            let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue ?? .zero
            MainActor.assumeIsolated { self?.update(endFrame: frame) }
        })
        tokens.append(center.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil,
                                         queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setVisible(false) }
        })
    }

    private func update(endFrame: CGRect) {
        let screenHeight = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.screen.bounds.height }
            .first ?? .greatestFiniteMagnitude
        // Off screen (moved below the bottom edge) or empty means hidden.
        setVisible(!endFrame.isEmpty && endFrame.minY < screenHeight - 1)
    }

    private func setVisible(_ visible: Bool) {
        if isVisible != visible { isVisible = visible }
    }
}
