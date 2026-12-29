import SwiftUI
import UIKit

/// Keeps swipe-to-go-back working with the navigation bar hidden.
///
/// UIKit ties that gesture to the bar's back button and refuses it when there
/// is no bar. Taking over as the gesture's delegate leaves one condition:
/// there has to be a page to go back to.
struct SwipeBackEnabler: UIViewControllerRepresentable {
    /// Hands over the view holding the pages, for taking their picture.
    var onAppear: (UIView) -> Void = { _ in }

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.onAppear = onAppear
    }

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        var onAppear: (UIView) -> Void = { _ in }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let navigation = navigationController else { return }
            onAppear(navigation.view)
            navigation.interactivePopGestureRecognizer?.delegate = self
            navigation.interactivePopGestureRecognizer?.isEnabled = true
            if #available(iOS 26.0, *) {
                // The swipe that starts anywhere on the page.
                navigation.interactiveContentPopGestureRecognizer?.delegate = self
                navigation.interactiveContentPopGestureRecognizer?.isEnabled = true
            }
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let navigation = navigationController,
                  navigation.viewControllers.count > 1,
                  navigation.transitionCoordinator == nil else { return false }
            guard let pan = gesture as? UIPanGestureRecognizer else { return true }
            // Sideways only, so scrolling a paper never drags the page away.
            let velocity = pan.velocity(in: pan.view)
            return velocity.x > abs(velocity.y)
        }

        /// A page's scroll view would otherwise claim the touch first. The wait
        /// is unnoticeable: an up-or-down drag is turned away immediately.
        func gestureRecognizer(_ gesture: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView && other is UIPanGestureRecognizer
        }
    }
}
