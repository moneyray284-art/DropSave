import Combine
import Foundation

@MainActor
final class AppConfig: ObservableObject {
    private static let serverAccount = "serverURL"
    private static let apiKeyAccount = "apiKey"
    private static let overrideFlagKey = "dropsave.useCustomServer"

    @Published var customServerURL: String
    @Published var customAPIKey: String
    @Published var useCustomServer: Bool {
        didSet {
            UserDefaults.standard.set(useCustomServer, forKey: Self.overrideFlagKey)
        }
    }

    init() {
        let defaults = UserDefaults.standard

        // Migrate any legacy plaintext UserDefaults values into Keychain and remove them.
        let legacyURL = defaults.string(forKey: "dropsave.serverURL")
        let legacyKey = defaults.string(forKey: "dropsave.apiKey")
        if legacyURL != nil || legacyKey != nil {
            if !BuildSecrets.serverURL.isEmpty && !BuildSecrets.apiKey.isEmpty {
                // Built-in credentials exist; just purge legacy plaintext storage.
            } else {
                if let legacyURL, !legacyURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    KeychainStore.set(legacyURL, for: Self.serverAccount)
                }
                if let legacyKey, !legacyKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    KeychainStore.set(legacyKey, for: Self.apiKeyAccount)
                }
            }
            defaults.removeObject(forKey: "dropsave.serverURL")
            defaults.removeObject(forKey: "dropsave.apiKey")
        }

        self.customServerURL = KeychainStore.get(Self.serverAccount) ?? ""
        self.customAPIKey = KeychainStore.get(Self.apiKeyAccount) ?? ""
        self.useCustomServer = defaults.bool(forKey: Self.overrideFlagKey)
    }

    var hasBuiltInCredentials: Bool {
        !BuildSecrets.serverURL.isEmpty && !BuildSecrets.apiKey.isEmpty
    }

    var effectiveServerURL: String {
        if hasBuiltInCredentials && !useCustomServer {
            return BuildSecrets.serverURL
        }
        return customServerURL
    }

    var effectiveAPIKey: String {
        if hasBuiltInCredentials && !useCustomServer {
            return BuildSecrets.apiKey
        }
        return customAPIKey
    }

    var isConfigured: Bool {
        !effectiveServerURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !effectiveAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func saveCustomCredentials() {
        KeychainStore.set(customServerURL, for: Self.serverAccount)
        KeychainStore.set(customAPIKey, for: Self.apiKeyAccount)
    }

    func clearCustomCredentials() {
        customServerURL = ""
        customAPIKey = ""
        useCustomServer = false
        KeychainStore.delete(Self.serverAccount)
        KeychainStore.delete(Self.apiKeyAccount)
    }
}
