// An app's App Store page over Duskcode (`SKStoreProductViewController`), so installing
// a-Shell does not leave the setup. Falls back to the App Store link when nothing is on
// screen to present from.
import StoreKit
import UIKit

@MainActor enum StoreProduct {
    /// a-Shell by Nicolas Holzschuch.
    static let aShell = 1473805438
    /// Apple's TestFlight, where Duskcode's test builds come from.
    static let testFlight = 899247664

    static func show(_ id: Int) {
        guard let top = topController() else {
            if let url = URL(string: "https://apps.apple.com/app/id\(id)") { UIApplication.shared.open(url) }
            return
        }
        let store = SKStoreProductViewController()
        store.delegate = Dismisser.shared
        store.loadProduct(withParameters: [SKStoreProductParameterITunesItemIdentifier: NSNumber(value: id)], completionBlock: nil)
        top.present(store, animated: true)
    }

    private static func topController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var top = scene?.keyWindow?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }

    // Stateless, so sharing it across threads is safe.
    private final class Dismisser: NSObject, SKStoreProductViewControllerDelegate, @unchecked Sendable {
        static let shared = Dismisser()

        func productViewControllerDidFinish(_ controller: SKStoreProductViewController) {
            MainActor.assumeIsolated { controller.dismiss(animated: true) }
        }
    }
}
