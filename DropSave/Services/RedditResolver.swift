import Foundation

/// Resolves Reddit links directly from the iPhone's network so Reddit never blocks VPS datacenter IPs.
/// Supports single HD images, multi-image galleries, crossposts, mobile `/s/` share links, and `v.redd.it` videos.
enum RedditResolver {
    private static let userAgent = "ios:com.ray.DropSave:0.3.0 (by /u/dropsave)"
    private static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "webp", "heic", "gif"]

    static func isRedditURL(_ raw: String) -> Bool {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = url.host?.lowercased() else {
            return false
        }
        return host == "reddit.com"
            || host.hasSuffix(".reddit.com")
            || host == "redd.it"
            || host == "i.redd.it"
            || host == "v.redd.it"
    }

    static func isDirectImageURL(_ raw: String) -> Bool {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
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
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else { return nil }
        let upgraded = upgradeTwitterImageIfNeeded(url)
        let ext = guessExtension(from: upgraded, mime: nil)
        let stem = upgraded.deletingPathExtension().lastPathComponent
        let title = stem.isEmpty ? "Wallpaper" : stem
        let host = (upgraded.host ?? "Image").replacingOccurrences(of: "www.", with: "")
        let item = DirectImageItem(
            url: upgraded.absoluteString,
            filename: sanitizeFilename(title, ext: ext),
            width: nil,
            height: nil,
            headers: ["User-Agent": userAgent]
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
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let initialURL = URL(string: trimmed),
              let host = initialURL.host?.lowercased() else {
            throw DropSaveError.invalidMediaURL
        }

        // Direct i.redd.it image link
        if host == "i.redd.it" {
            if let direct = buildDirectImageInfo(from: trimmed) {
                return direct
            }
        }

        // Direct v.redd.it video link — let VPS yt-dlp handle merging audio
        if host == "v.redd.it" {
            return MediaInfo(
                title: "Reddit Video",
                uploader: "Reddit",
                duration: nil,
                thumbnail: nil,
                extractor: "Reddit",
                webpageUrl: trimmed,
                qualities: ["best", "720p", "audio"],
                direct: nil,
                mediaType: "video",
                images: nil
            )
        }

        // Follow redirects for mobile share links (/r/.../s/...) or redd.it short links
        let canonicalURL = try await resolveFinalURL(initialURL)
        let jsonURL = try makePostJSONURL(from: canonicalURL)

        var req = URLRequest(url: jsonURL)
        req.timeoutInterval = 25
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw DropSaveError.serverError("No response from Reddit.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw DropSaveError.serverError("Reddit returned HTTP \(http.statusCode).")
        }

        guard let post = extractPostDict(from: data) else {
            throw DropSaveError.serverError("Could not read Reddit post data.")
        }

        return try parsePost(post, originalURL: canonicalURL.absoluteString)
    }

    // MARK: - Helpers

    private static func resolveFinalURL(_ url: URL) async throws -> URL {
        let path = url.path
        let host = url.host?.lowercased() ?? ""
        let needsRedirect = host == "redd.it" || path.contains("/s/")
        guard needsRedirect else { return url }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 20
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (_, response) = try await URLSession.shared.data(for: req)
        return response.url ?? url
    }

    private static func makePostJSONURL(from url: URL) throws -> URL {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw DropSaveError.invalidMediaURL
        }
        comps.host = "www.reddit.com"
        comps.fragment = nil
        var path = comps.path
        while path.hasSuffix("/") {
            path.removeLast()
        }
        if !path.hasSuffix(".json") {
            path += ".json"
        }
        comps.path = path
        comps.queryItems = [URLQueryItem(name: "raw_json", value: "1")]
        guard let finalURL = comps.url else {
            throw DropSaveError.invalidMediaURL
        }
        return finalURL
    }

    private static func extractPostDict(from data: Data) -> [String: Any]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return nil }
        if let arr = root as? [[String: Any]],
           let first = arr.first,
           let listingData = first["data"] as? [String: Any],
           let children = listingData["children"] as? [[String: Any]],
           let post = children.first?["data"] as? [String: Any] {
            return post
        }
        if let dict = root as? [String: Any],
           let listingData = dict["data"] as? [String: Any],
           let children = listingData["children"] as? [[String: Any]],
           let post = children.first?["data"] as? [String: Any] {
            return post
        }
        return nil
    }

    private static func parsePost(_ rawPost: [String: Any], originalURL: String) throws -> MediaInfo {
        // Unwrap crosspost if the outer post is just a wrapper
        let post: [String: Any]
        if let crossposts = rawPost["crosspost_parent_list"] as? [[String: Any]],
           let parent = crossposts.first {
            post = parent
        } else {
            post = rawPost
        }

        let title = (rawPost["title"] as? String) ?? (post["title"] as? String) ?? "Reddit Post"
        let subreddit = (rawPost["subreddit_name_prefixed"] as? String) ?? (post["subreddit_name_prefixed"] as? String) ?? "Reddit"
        let author = (rawPost["author"] as? String).map { "u/\($0)" } ?? ""
        let uploader = author.isEmpty ? subreddit : "\(subreddit) · \(author)"

        // 1. Multi-image Gallery
        if let isGallery = post["is_gallery"] as? Bool, isGallery,
           let metadata = post["media_metadata"] as? [String: Any] {
            var orderedIds: [String] = []
            if let galleryData = post["gallery_data"] as? [String: Any],
               let items = galleryData["items"] as? [[String: Any]] {
                orderedIds = items.compactMap { $0["media_id"] as? String }
            }
            if orderedIds.isEmpty {
                orderedIds = Array(metadata.keys)
            }

            var images: [DirectImageItem] = []
            for (idx, mediaId) in orderedIds.enumerated() {
                guard let entry = metadata[mediaId] as? [String: Any],
                      let source = entry["s"] as? [String: Any],
                      let rawImgURL = (source["u"] as? String) ?? (source["gif"] as? String) else {
                    continue
                }
                let imgURL = rawImgURL.replacingOccurrences(of: "&amp;", with: "&")
                let mime = entry["m"] as? String
                let ext = guessExtension(from: URL(string: imgURL), mime: mime)
                let fname = sanitizeFilename(orderedIds.count > 1 ? "\(title)_\(idx + 1)" : title, ext: ext)
                images.append(
                    DirectImageItem(
                        url: imgURL,
                        filename: fname,
                        width: source["x"] as? Int,
                        height: source["y"] as? Int,
                        headers: ["User-Agent": userAgent]
                    )
                )
            }

            if !images.isEmpty {
                return MediaInfo(
                    title: title,
                    uploader: uploader,
                    duration: nil,
                    thumbnail: images.first?.url,
                    extractor: "Reddit",
                    webpageUrl: originalURL,
                    qualities: ["best"],
                    direct: nil,
                    mediaType: "image",
                    images: images
                )
            }
        }

        // 2. Reddit Video (v.redd.it)
        let secureMedia = post["secure_media"] as? [String: Any]
        let media = post["media"] as? [String: Any]
        if let redditVideo = (secureMedia?["reddit_video"] as? [String: Any])
            ?? (media?["reddit_video"] as? [String: Any]) {
            let dashURL = redditVideo["dash_url"] as? String
            let hlsURL = redditVideo["hls_url"] as? String
            let fallbackURL = redditVideo["fallback_url"] as? String
            let duration = (redditVideo["duration"] as? NSNumber)?.doubleValue
            let hasAudio = (redditVideo["has_audio"] as? Bool) ?? true
            let thumb = extractPreviewThumbnail(from: post)

            if !hasAudio, let fallbackURL {
                let directEntry = DirectMediaFormat(
                    url: fallbackURL,
                    headers: ["User-Agent": userAgent],
                    ext: "mp4",
                    filename: sanitizeFilename(title, ext: "mp4"),
                    filesize: nil
                )
                return MediaInfo(
                    title: title,
                    uploader: uploader,
                    duration: duration,
                    thumbnail: thumb,
                    extractor: "Reddit",
                    webpageUrl: fallbackURL,
                    qualities: ["best", "720p"],
                    direct: ["best": directEntry, "720p": directEntry],
                    mediaType: "video",
                    images: nil
                )
            }

            // Video with audio: hand v.redd.it DASH/HLS URL to VPS yt-dlp for fast audio+video merge
            if let streamURL = dashURL ?? hlsURL ?? fallbackURL {
                return MediaInfo(
                    title: title,
                    uploader: uploader,
                    duration: duration,
                    thumbnail: thumb,
                    extractor: "Reddit",
                    webpageUrl: streamURL,
                    qualities: ["best", "720p", "audio"],
                    direct: nil,
                    mediaType: "video",
                    images: nil
                )
            }
        }

        // 3. Single HD Image / Wallpaper
        let destURL = (post["url_overridden_by_dest"] as? String) ?? (post["url"] as? String)
        if let destURL, isDirectImageURL(destURL) {
            let previewDims = extractPreviewSource(from: post)
            let ext = guessExtension(from: URL(string: destURL), mime: nil)
            let item = DirectImageItem(
                url: destURL,
                filename: sanitizeFilename(title, ext: ext),
                width: previewDims?.width,
                height: previewDims?.height,
                headers: ["User-Agent": userAgent]
            )
            return MediaInfo(
                title: title,
                uploader: uploader,
                duration: nil,
                thumbnail: destURL,
                extractor: "Reddit",
                webpageUrl: originalURL,
                qualities: ["best"],
                direct: nil,
                mediaType: "image",
                images: [item]
            )
        }

        if let preview = extractPreviewSource(from: post) {
            let ext = guessExtension(from: URL(string: preview.url), mime: nil)
            let item = DirectImageItem(
                url: preview.url,
                filename: sanitizeFilename(title, ext: ext),
                width: preview.width,
                height: preview.height,
                headers: ["User-Agent": userAgent]
            )
            return MediaInfo(
                title: title,
                uploader: uploader,
                duration: nil,
                thumbnail: preview.url,
                extractor: "Reddit",
                webpageUrl: originalURL,
                qualities: ["best"],
                direct: nil,
                mediaType: "image",
                images: [item]
            )
        }

        throw DropSaveError.serverError("This Reddit post doesn't contain a downloadable video or image.")
    }

    private static func extractPreviewSource(from post: [String: Any]) -> (url: String, width: Int?, height: Int?)? {
        guard let preview = post["preview"] as? [String: Any],
              let images = preview["images"] as? [[String: Any]],
              let first = images.first,
              let source = first["source"] as? [String: Any],
              let rawURL = source["url"] as? String else {
            return nil
        }
        let cleaned = rawURL.replacingOccurrences(of: "&amp;", with: "&")
        return (cleaned, source["width"] as? Int, source["height"] as? Int)
    }

    private static func extractPreviewThumbnail(from post: [String: Any]) -> String? {
        if let preview = extractPreviewSource(from: post) {
            return preview.url
        }
        if let thumb = post["thumbnail"] as? String, thumb.hasPrefix("http") {
            return thumb
        }
        return nil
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

    private static func guessExtension(from url: URL?, mime: String?) -> String {
        if let mime = mime?.lowercased() {
            if mime.contains("png") { return "png" }
            if mime.contains("webp") { return "webp" }
            if mime.contains("heic") { return "heic" }
            if mime.contains("gif") { return "gif" }
            if mime.contains("jpeg") || mime.contains("jpg") { return "jpg" }
        }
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
