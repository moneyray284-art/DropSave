import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        extractSharedURL { [weak self] shared in
            guard let self else { return }
            if let shared,
               let encoded = shared.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
               let appURL = URL(string: "dropsave://download?url=\(encoded)") {
                self.openHostApp(appURL)
            }
            self.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
        }
    }

    private func extractSharedURL(completion: @escaping (String?) -> Void) {
        guard let item = extensionContext?.inputItems.first as? NSExtensionItem,
              let attachments = item.attachments else {
            completion(nil)
            return
        }

        let urlType = UTType.url.identifier
        let textType = UTType.plainText.identifier

        for provider in attachments {
            if provider.hasItemConformingToTypeIdentifier(urlType) {
                provider.loadItem(forTypeIdentifier: urlType, options: nil) { value, _ in
                    DispatchQueue.main.async {
                        if let url = value as? URL {
                            completion(url.absoluteString)
                        } else if let str = value as? String {
                            completion(str)
                        } else {
                            completion(nil)
                        }
                    }
                }
                return
            }
            if provider.hasItemConformingToTypeIdentifier(textType) {
                provider.loadItem(forTypeIdentifier: textType, options: nil) { value, _ in
                    DispatchQueue.main.async {
                        completion(value as? String)
                    }
                }
                return
            }
        }
        completion(nil)
    }

    private func openHostApp(_ url: URL) {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                application.open(url, options: [:], completionHandler: nil)
                return
            }
            responder = current.next
        }
    }
}
