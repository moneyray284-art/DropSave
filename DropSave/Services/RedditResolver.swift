import Foundation

/// Resolves Reddit links via vxreddit.com (since Reddit blocks unauthenticated .json with 403),
/// supporting /r/.../s/... mobile share links, redd.it short links, single HD images,
/// multi-image galleries, and merged MP4 videos.
enum RedditResolver {
    private static let botUA = "Discordbot/2.0"
    private static let browserUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
    private static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "webp", "heic", "gif"]

    static func extractFirstHTTPURL(from raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let direct = URL(string: trimmed), direct.scheme?.hasPrefix("http") == true {
            return trimmed
        }
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let range = NSRange(trimmed.startIndex..., in: trimmed)
            if let match = detector.firstMatch(in: trimmed, options: [], range: range),
               let url = match.url,
               url.scheme?.hasPrefix("http") == true {
                return url.absoluteString
            }
        }
        return trimmed
    }

    static func isRedditURL(_ raw: String) -> Bool {
        let cleaned = extractFirstHTTPURL(from: raw)
        guard let url = URL(string: cleaned),
              let host = url.host?.lowercased() else {
            return false
        }
        return host == "reddit.com"
            || host.hasSuffix(".reddit.com")
            || host == "redd.it"
            || host == "i.redd.it"
            || host == "v.redd.it"
            || host == "vxreddit.com"
            || host == "rxddit.com"
    }

    static func isDirectImageURL(_ raw: String) -> Bool {
        let cleaned = extractFirstHTTPURL(from: raw)
        guard let url = URL(string: cleaned),
              url.scheme?.hasPrefix("http") == true else {
            return false
        }
        let ext = url.pathExtension.lowercased()
        if imageExtensions.contains(ext) {
            return true
        }
        if let host = url.host?.lowercased(), host == "pbs.twimg.com" {
            return true
        }
        return false
    }

    static func buildDirectImageInfo(from raw: String) -> MediaInfo? {
        let cleaned = extractFirstHTTPURL(from: raw)
        guard let url = URL(string: cleaned) else { return nil }
        let upgraded = upgradeTwitterImageIfNeeded(url)
        let ext = guessExtension(from: upgraded)
        let stem = upgraded.deletingPathExtension().lastPathComponent
        let title = stem.isEmpty ? "Wallpaper" : stem
        let host = (upgraded.host ?? "Image").replacingOccurrences(of: "www.", with: "")
        let item = DirectImageItem(
            url: upgraded.absoluteString,
            filename: sanitizeFilename(title, ext: ext),
            width: nil,
            height: nil,
            headers: ["User-Agent": browserUA]
        )
        return MediaInfo(
            title: title,
            uploader: host,
            duration: nil,
            thumbnail: upgraded.absoluteString,
            extractor: "Image",
            webpageUrl: upgraded.absoluteString,
            qualities: ["best"],
            direct: nil,
            mediaType: "image",
            images: [item]
        )
    }

    static func resolve(urlString: String) async throws -> MediaInfo {
        let cleaned = extractFirstHTTPURL(from: urlString)
        guard let initialURL = URL(string: cleaned),
              let host = initialURL.host?.lowercased() else {
            throw DropSaveError.invalidMediaURL
        }

        if host == "i.redd.it", let direct = buildDirectImageInfo(from: cleaned) {
            return direct
        }

        if host == "v.redd.it" {
            return MediaInfo(
                title: "Reddit Video",
                uploader: "Reddit",
                duration: nil,
                thumbnail: nil,
                extractor: "Reddit",
                webpageUrl: cleaned,
                qualities: ["best", "720p", "audio"],
                direct: nil,
                mediaType: "video",
                images: nil
            )
        }

        // Rewrite host to vxreddit.com while preserving path (handles /r/.../comments/..., /r/.../s/..., /comments/..., etc.)
        guard var comps = URLComponents(url: initialURL, resolvingAgainstBaseURL: false) else {
            throw DropSaveError.invalidMediaURL
        }
        comps.scheme = "https"
        comps.host = "vxreddit.com"
        comps.query = nil
        comps.fragment = nil
        guard let vxURL = comps.url else {
            throw DropSaveError.invalidMediaURL
        }

        var req = URLRequest(url: vxURL)
        req.timeoutInterval = 25
        req.setValue(botUA, forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw DropSaveError.serverError("No response while resolving Reddit link.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw DropSaveError.serverError("Could not load Reddit post (HTTP \(http.statusCode)).")
        }
        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw DropSaveError.serverError("Could not decode Reddit post page.")
        }

        return try parseVxRedditHTML(html, originalURL: cleaned)
    }

    // MARK: - HTML Meta Parsing

    private static func parseVxRedditHTML(_ html: String, originalURL: String) throws -> MediaInfo {
        let title = firstMeta(in: html, attr: "property", name: "og:title") ?? "Reddit Post"
        let siteName = firstMeta(in: html, attr: "property", name: "og:site_name") ?? "Reddit"
        let canonical = firstMeta(in: html, attr: "property", name: "og:url") ?? originalURL

        // Clean uploader text like "u/name on r/wallpapers - ⬆️ 123 | 💬 45"
        let uploader = siteName.components(separatedBy: " - ").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Reddit"

        // 1. Video post (vxReddit provides merged MP4 stream with audio!)
        let videoURL = firstMeta(in: html, attr: "property", name: "og:video:secure_url")
            ?? firstMeta(in: html, attr: "property", name: "og:video")
            ?? firstMeta(in: html, attr: "name", name: "twitter:player:stream")

        if let videoURL, videoURL.hasPrefix("http") {
            let thumb = firstMeta(in: html, attr: "property", name: "og:image")
            let directEntry = DirectMediaFormat(
                url: videoURL,
                headers: ["User-Agent": browserUA],
                ext: "mp4",
                filename: sanitizeFilename(title, ext: "mp4"),
                filesize: nil
            )
            return MediaInfo(
                title: title,
                uploader: uploader,
                duration: nil,
                thumbnail: thumb,
                extractor: "Reddit",
                webpageUrl: canonical,
                qualities: ["best", "720p", "audio"],
                direct: ["best": directEntry, "720p": directEntry],
                mediaType: "video",
                images: nil
            )
        }

        // 2. Single HD image or multi-image gallery
        let rawImages = allMetas(in: html, attr: "property", name: "og:image")
            .filter { $0.hasPrefix("http") }

        var uniqueImages: [String] = []
        var seen = Set<String>()
        for img in rawImages {
            let upgraded = upgradeRedditImageURL(img)
            if !seen.contains(upgraded) {
                seen.insert(upgraded)
                uniqueImages.append(upgraded)
            }
        }

        if !uniqueImages.isEmpty {
            let items: [DirectImageItem] = uniqueImages.enumerated().map { idx, imgURL in
                let ext = guessExtension(from: URL(string: imgURL))
                let fname = sanitizeFilename(uniqueImages.count > 1 ? "\(title)_\(idx + 1)" : title, ext: ext)
                return DirectImageItem(
                    url: imgURL,
                    filename: fname,
                    width: nil,
                    height: nil,
                    headers: ["User-Agent": browserUA]
                )
            }
            return MediaInfo(
                title: title,
                uploader: uploader,
                duration: nil,
                thumbnail: items.first?.url,
                extractor: "Reddit",
                webpageUrl: canonical,
                qualities: ["best"],
                direct: nil,
                mediaType: "image",
                images: items
            )
        }

        throw DropSaveError.serverError("This Reddit post doesn't contain a downloadable video or image.")
    }

    private static func upgradeRedditImageURL(_ raw: String) -> String {
        // If vxreddit returned a preview.redd.it URL with resize query params, keep it as-is when signed,
        // or decode HTML entities.
        decodeHTMLEntities(raw)
    }

    private static func firstMeta(in html: String, attr: String, name: String) -> String? {
        allMetas(in: html, attr: attr, name: name).first
    }

    private static func allMetas(in html: String, attr: String, name: String) -> [String] {
        let escapedName = NSRegularExpression.escapedPattern(for: name)
        let patterns = [
            "<meta[^>]+\\b\(attr)\\s*=\\s*[\"']\(escapedName)[\"'][^>]+\\bcontent\\s*=\\s*[\"']([^\"']+)[\"']",
            "<meta[^>]+\\bcontent\\s*=\\s*[\"']([^\"']+)[\"'][^>]+\\b\(attr)\\s*=\\s*[\"']\(escapedName)[\"']"
        ]
        var results: [String] = []
        let nsHTML = html as NSString
        let fullRange = NSRange(location: 0, length: nsHTML.length)

        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            for match in regex.matches(in: html, options: [], range: fullRange) {
                if match.numberOfRanges > 1 {
                    let val = nsHTML.substring(with: match.range(at: 1))
                    let decoded = decodeHTMLEntities(val).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !decoded.isEmpty {
                        results.append(decoded)
                    }
                }
            }
            if !results.isEmpty { break }
        }
        return results
    }

    private static func decodeHTMLEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }

    private static func upgradeTwitterImageIfNeeded(_ url: URL) -> URL {
        guard let host = url.host?.lowercased(), host == "pbs.twimg.com",
              var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        var items = comps.queryItems ?? []
        items.removeAll { $0.name == "name" }
        items.append(URLQueryItem(name: "name", value: "orig"))
        comps.queryItems = items
        return comps.url ?? url
    }

    private static func guessExtension(from url: URL?) -> String {
        if let url {
            let ext = url.pathExtension.lowercased()
            if imageExtensions.contains(ext) {
                return ext == "jpeg" ? "jpg" : ext
            }
            if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let fmt = comps.queryItems?.first(where: { $0.name == "format" })?.value?.lowercased(),
               imageExtensions.contains(fmt) {
                return fmt == "jpeg" ? "jpg" : fmt
            }
        }
        return "jpg"
    }

    private static func sanitizeFilename(_ title: String, ext: String) -> String {
        let invalid = CharacterSet(charactersIn: "\\/:*?\"<>|\r\n")
        let parts = title.components(separatedBy: invalid).filter { !$0.isEmpty }
        let joined = parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let clipped = String(joined.prefix(70)).trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        let base = clipped.isEmpty ? "image" : clipped
        return "\(base).\(ext)"
    }
}
