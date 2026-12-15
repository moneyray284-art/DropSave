import SwiftUI

@main
struct DropSaveApp: App {
    @State private var incomingURL: String?

    var body: some Scene {
        WindowGroup {
            ContentView(incomingURL: $incomingURL)
                .onOpenURL { url in
                    handleIncomingURL(url)
                }
        }
    }

    private func handleIncomingURL(_ url: URL) {
        guard url.scheme?.lowercased() == "dropsave" else { return }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        if let target = components?.queryItems?.first(where: { $0.name == "url" })?.value,
           !target.isEmpty {
            incomingURL = target
        }
    }
}
