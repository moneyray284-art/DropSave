import Foundation

enum DropSaveError: LocalizedError {
    case invalidServerURL
    case missingAPIKey
    case invalidMediaURL
    case serverError(String)
    case missingOutputFile

    var errorDescription: String? {
        switch self {
        case .invalidServerURL: return "Invalid server configuration. Check Settings."
        case .missingAPIKey: return "API key is missing. Configure it in Settings."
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
        let trimmed = RedditResolver.extractFirstHTTPURL(from: mediaURL)
        guard let target = URL(string: trimmed),
              target.scheme?.hasPrefix("http") == true else {
            throw DropSaveError.invalidMediaURL
        }

        // Resolve Reddit directly on-device (avoids datacenter 403s & supports HD images/galleries).
        if RedditResolver.isRedditURL(trimmed) {
            return try await RedditResolver.resolve(urlString: trimmed)
        }

        // Direct image URLs (wallpapers, pbs.twimg.com, i.imgur.com, etc.) need no VPS roundtrip.
        if RedditResolver.isDirectImageURL(trimmed),
           let directImageInfo = RedditResolver.buildDirectImageInfo(from: trimmed) {
            return directImageInfo
        }

        let base = try normalizedBase(serverURL)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw DropSaveError.missingAPIKey }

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

    func uploadImage(
        data imageData: Data,
        contentType: String,
        serverURL: String,
        apiKey: String
    ) async throws -> UploadedImageResponse {
        let base = try normalizedBase(serverURL)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw DropSaveError.missingAPIKey }

        var req = URLRequest(url: base.appendingPathComponent("upload-image"))
        req.httpMethod = "POST"
        req.timeoutInterval = 90
        req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "X-API-Key")
        req.httpBody = imageData

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw DropSaveError.serverError("No HTTP response.")
        }
        if !(200..<300).contains(http.statusCode) {
            let msg = (try? JSONDecoder().decode(ErrorBody.self, from: data).detail)
                ?? "Upload failed (HTTP \(http.statusCode))."
            throw DropSaveError.serverError(msg)
        }
        return try JSONDecoder().decode(UploadedImageResponse.self, from: data)
    }

    func deleteHostedImage(
        remoteId: String,
        serverURL: String,
        apiKey: String
    ) async throws {
        let base = try normalizedBase(serverURL)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw DropSaveError.missingAPIKey }

        var req = URLRequest(url: base.appendingPathComponent("i").appendingPathComponent(remoteId))
        req.httpMethod = "DELETE"
        req.timeoutInterval = 30
        req.setValue(key, forHTTPHeaderField: "X-API-Key")

        let (_, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) || http.statusCode == 404 else {
            throw DropSaveError.serverError("Could not delete image from server.")
        }
    }

    func downloadImage(
        item: DirectImageItem,
        onProgress: @escaping @MainActor (Double) -> Void
    ) async throws -> (URL, String) {
        guard let imgURL = URL(string: item.url) else {
            throw DropSaveError.invalidMediaURL
        }
        let ext = imgURL.pathExtension.isEmpty ? "jpg" : imgURL.pathExtension.lowercased()
        return try await downloadDirect(
            url: imgURL,
            headers: item.headers ?? [:],
            preferredFilename: item.filename,
            fallbackExt: ext,
            onProgress: onProgress
        )
    }

    func downloadMedia(
        info: MediaInfo,
        quality: DownloadQuality,
        serverURL: String,
        apiKey: String,
        onMode: @escaping @MainActor (DownloadMode) -> Void,
        onProgress: @escaping @MainActor (Double) -> Void
    ) async throws -> (URL, String) {
        if let direct = info.directFormat(for: quality), let directURL = URL(string: direct.url) {
            await onMode(.directCDN)
            do {
                return try await downloadDirect(
                    url: directURL,
                    headers: direct.headers ?? [:],
                    preferredFilename: direct.filename,
                    fallbackExt: direct.ext.isEmpty ? (quality.isAudio ? "m4a" : "mp4") : direct.ext,
                    onProgress: onProgress
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Direct CDN link may be IP-bound or expired; fall back seamlessly to VPS download.
                try Task.checkCancellation()
                await onProgress(0)
            }
        }

        await onMode(.server)
        return try await downloadViaServer(
            mediaURL: info.webpageUrl,
            quality: quality,
            serverURL: serverURL,
            apiKey: apiKey,
            onProgress: onProgress
        )
    }

    private func downloadDirect(
        url: URL,
        headers: [String: String],
        preferredFilename: String?,
        fallbackExt: String,
        onProgress: @escaping @MainActor (Double) -> Void
    ) async throws -> (URL, String) {
        var req = URLRequest(url: url)
        req.timeoutInterval = 180
        for (key, value) in headers {
            req.setValue(value, forHTTPHeaderField: key)
        }
        return try await runDownloadTask(
            request: req,
            preferredFilename: preferredFilename,
            fallbackExt: fallbackExt,
            onProgress: onProgress
        )
    }

    private func downloadViaServer(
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
            URLQueryItem(name: "quality", value: quality.rawValue),
        ]
        guard let finalURL = components?.url else { throw DropSaveError.invalidServerURL }

        var req = URLRequest(url: finalURL)
        req.timeoutInterval = 240
        req.setValue(key, forHTTPHeaderField: "X-API-Key")

        return try await runDownloadTask(
            request: req,
            preferredFilename: nil,
            fallbackExt: quality.isAudio ? "m4a" : "mp4",
            onProgress: onProgress
        )
    }

    private func runDownloadTask(
        request: URLRequest,
        preferredFilename: String?,
        fallbackExt: String,
        onProgress: @escaping @MainActor (Double) -> Void
    ) async throws -> (URL, String) {
        let delegate = DownloadDelegate(
            preferredFilename: preferredFilename,
            fallbackExt: fallbackExt,
            onProgress: onProgress
        )
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        return try await withTaskCancellationHandler {
            try await delegate.start(request: request, session: session)
        } onCancel: {
            delegate.cancel()
        }
    }
}

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let preferredFilename: String?
    private let fallbackExt: String
    private let onProgress: @MainActor (Double) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<(URL, String), Error>?
    private var activeTask: URLSessionDownloadTask?
    private var isCancelled = false

    init(
        preferredFilename: String?,
        fallbackExt: String,
        onProgress: @escaping @MainActor (Double) -> Void
    ) {
        self.preferredFilename = preferredFilename
        self.fallbackExt = fallbackExt
        self.onProgress = onProgress
    }

    func start(request: URLRequest, session: URLSession) async throws -> (URL, String) {
        try await withCheckedThrowingContinuation { cont in
            lock.lock()
            if isCancelled {
                lock.unlock()
                cont.resume(throwing: CancellationError())
                return
            }
            self.continuation = cont
            let task = session.downloadTask(with: request)
            self.activeTask = task
            lock.unlock()
            task.resume()
        }
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        let task = activeTask
        let cont = continuation
        continuation = nil
        activeTask = nil
        lock.unlock()

        task?.cancel()
        cont?.resume(throwing: CancellationError())
    }

    private func finish(with result: Result<(URL, String), Error>) {
        lock.lock()
        let cont = continuation
        continuation = nil
        activeTask = nil
        lock.unlock()

        guard let cont else { return }
        switch result {
        case .success(let value):
            cont.resume(returning: value)
        case .failure(let error):
            cont.resume(throwing: error)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        Task { @MainActor in
            self.onProgress(min(max(fraction, 0), 1))
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let errData = try? Data(contentsOf: location)
            let msg = errData.flatMap { try? JSONDecoder().decode(ErrorBody.self, from: $0).detail }
                ?? "Download failed (HTTP \(http.statusCode))."
            finish(with: .failure(DropSaveError.serverError(msg)))
            return
        }

        let rawName = preferredFilename
            ?? downloadTask.response?.suggestedFilename
            ?? "\(UUID().uuidString).\(fallbackExt)"
        let sanitized = rawName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let safeName = "\(UUID().uuidString.prefix(8))-\(sanitized)"
        let dest = DropSaveStorage.mediaDirectory.appendingPathComponent(safeName)

        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.moveItem(at: location, to: dest)
            finish(with: .success((dest, safeName)))
        } catch {
            finish(with: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        if (error as NSError).code == NSURLErrorCancelled {
            finish(with: .failure(CancellationError()))
        } else {
            finish(with: .failure(error))
        }
    }
}
