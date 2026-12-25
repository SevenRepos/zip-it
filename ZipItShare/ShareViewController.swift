import SwiftUI
import UIKit

/// Share extension: receives anything from any app's share sheet, then zips
/// or unzips it with the same core the main app uses.
/// HACK SEAM (removable): no App Group, so extension results live in temp and
/// do not land in the main app's history. App Store version adds the group.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        isModalInPresentation = true // leave through Cancel or Done so temp files are removed

        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        let model = ShareModel(providers: items.flatMap { $0.attachments ?? [] }) { [weak self] error in
            if let error {
                self?.extensionContext?.cancelRequest(withError: error)
            } else {
                self?.extensionContext?.completeRequest(returningItems: nil)
            }
        }

        let host = UIHostingController(rootView: ShareRootView(model: model))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
}
