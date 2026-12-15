import Foundation

enum DropSaveError: LocalizedError {
    case invalidServerURL
    case missingAPIKey
    case invalidMediaURL
    case serverError(String)
    case missingOutputFile

    var errorDescription: String? {
        switch self {
        case .invalidServerURL: return "Invalid server URL. Check Settings."
        case .missingAPIKey: return "API key is empty. Add your server key in Settings."
        case .invalidMediaURL: return "Enter a valid http(s) link."
        case .serverError(let msg): return msg
        case .missingOutputFile: return "Download finished without an output file."
        }
    }
}

private struct ErrorBody: Decodable {
    let detail: String?
}

final class DropSaveAPI {
    static let shared = DropSaveAPI()
    private init() {}

    private func normalizedBase(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: trimmed), let scheme = url.scheme, scheme.hasPrefix("http") else {
            throw DropSaveError.invalidServerURL
        }
        return url
    }

    func checkHealth(serverURL: String) async throws -> HealthResponse {
        let base = try normalizedBase(serverURL)
        let url = base.appendingPathComponent("health")
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw DropSaveError.serverError("Server returned an unexpected status.")
        }
        return try JSONDecoder().decode(HealthResponse.self, from: data)
    }

    func fetchInfo(mediaURL: String, serverURL: String, apiKey: String) async throws -> MediaInfo {
        let base = try normalizedBase(serverURL)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw DropSaveError.missingAPIKey }
        guard let target = URL(string: mediaURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              target.scheme?.hasPrefix("http") == true else {
            throw DropSaveError.invalidMediaURL
        }

        var req = URLRequest(url: base.appendingPathComponent("info"))
        req.httpMethod = "POST"
        req.timeoutInterval = 50
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "X-API-Key")
        req.httpBody = try JSONEncoder().encode(["url": target.absoluteString])

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw DropSaveError.serverError("No HTTP response.")
        }
        if !(200..<300).contains(http.statusCode) {
            let msg = (try? JSONDecoder().decode(ErrorBody.self, from: data).detail) ?? "Request failed (HTTP \(http.statusCode))."
            throw DropSaveError.serverError(msg)
        }
        return try JSONDecoder().decode(MediaInfo.self, from: data)
    }

    func downloadMedia(
        mediaURL: String,
        quality: DownloadQuality,
        serverURL: String,
        apiKey: String,
        onProgress: @escaping @MainActor (Double) -> Void
    ) async throws -> (URL, String) {
        let base = try normalizedBase(serverURL)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw DropSaveError.missingAPIKey }
        guard let target = URL(string: mediaURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              target.scheme?.hasPrefix("http") == true else {
            throw DropSaveError.invalidMediaURL
        }

        var components = URLComponents(url: base.appendingPathComponent("download"), resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "url", value: target.absoluteString),
            URLQueryItem(name: "quality", value: quality.rawValue)
        ]
        guard let finalURL = components?.url else { throw DropSaveError.invalidServerURL }

        var req = URLRequest(url: finalURL)
        req.timeoutInterval = 240
        req.setValue(key, forHTTPHeaderField: "X-API-Key")

        let delegate = DownloadDelegate(onProgress: onProgress)
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        return try await delegate.start(request: req, session: session, fallbackExt: quality.isAudio ? "m4a" : "mp4")
    }
}

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private let onProgress: @MainActor (Double) -> Void
    private var continuation: CheckedContinuation<(URL, String), Error>?
    private var fallbackExt = "mp4"

    init(onProgress: @escaping @MainActor (Double) -> Void) {
        self.onProgress = onProgress
    }

    func start(request: URLRequest, session: URLSession, fallbackExt: String) async throws -> (URL, String) {
        self.fallbackExt = fallbackExt
        return try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            let task = session.downloadTask(with: request)
            task.resume()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        Task { @MainActor in
            self.onProgress(min(max(fraction, 0), 1))
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let errData = try? Data(contentsOf: location)
            let msg = errData.flatMap { try? JSONDecoder().decode(ErrorBody.self, from: $0).detail } ?? "Download failed (HTTP \(http.statusCode))."
            continuation?.resume(throwing: DropSaveError.serverError(msg))
            continuation = nil
            return
        }

        let suggested = downloadTask.response?.suggestedFilename ?? "\(UUID().uuidString).\(fallbackExt)"
        let safeName = "\(UUID().uuidString.prefix(8))-\(suggested.replacingOccurrences(of: "/", with: "-"))"
        let dest = DropSaveStorage.mediaDirectory.appendingPathComponent(safeName)

        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.moveItem(at: location, to: dest)
            continuation?.resume(returning: (dest, safeName))
        } catch {
            continuation?.resume(throwing: error)
        }
        continuation = nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let continuation else { return }
        self.continuation = nil
        continuation.resume(throwing: error)
    }
}
