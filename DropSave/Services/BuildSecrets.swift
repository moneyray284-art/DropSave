import Foundation

/// Populated at CI build time from GitHub Actions secrets.
/// Default values in git are intentionally empty.
enum BuildSecrets {
    private static let mask: UInt8 = 0x5A
    private static let serverURLBytes: [UInt8] = []
    private static let apiKeyBytes: [UInt8] = []

    static var serverURL: String { decode(serverURLBytes) }
    static var apiKey: String { decode(apiKeyBytes) }

    private static func decode(_ bytes: [UInt8]) -> String {
        guard !bytes.isEmpty else { return "" }
        let unmasked = bytes.map { $0 ^ mask }
        return String(bytes: unmasked, encoding: .utf8) ?? ""
    }
}
