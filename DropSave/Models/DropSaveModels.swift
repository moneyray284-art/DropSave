import Foundation

enum DownloadQuality: String, CaseIterable, Codable, Identifiable {
    case best
    case p720 = "720p"
    case audio

    var id: String { rawValue }

    var label: String {
        switch self {
        case .best: return "Best MP4"
        case .p720: return "720p MP4"
        case .audio: return "Audio (M4A)"
        }
    }

    var isAudio: Bool { self == .audio }
}

enum DownloadMode: Equatable {
    case directCDN
    case server

    var badgeTitle: String {
        switch self {
        case .directCDN: return "Direct"
        case .server: return "Server"
        }
    }

    var systemImage: String {
        switch self {
        case .directCDN: return "bolt.fill"
        case .server: return "server.rack"
        }
    }
}

struct DirectMediaFormat: Codable, Equatable {
    let url: String
    let headers: [String: String]?
    let ext: String
    let filename: String?
    let filesize: Int64?
}

struct DirectImageItem: Codable, Equatable, Identifiable {
    let url: String
    let filename: String?
    let width: Int?
    let height: Int?
    let headers: [String: String]?

    var id: String { url }

    var resolutionLabel: String? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return "\(width)×\(height)"
    }
}

struct MediaInfo: Codable, Equatable {
    let title: String
    let uploader: String
    let duration: Double?
    let thumbnail: String?
    let extractor: String
    let webpageUrl: String
    let qualities: [String]
    let direct: [String: DirectMediaFormat]?
    let mediaType: String?
    let images: [DirectImageItem]?

    enum CodingKeys: String, CodingKey {
        case title, uploader, duration, thumbnail, extractor, qualities, direct, images
        case webpageUrl = "webpage_url"
        case mediaType = "media_type"
    }

    init(
        title: String,
        uploader: String,
        duration: Double?,
        thumbnail: String?,
        extractor: String,
        webpageUrl: String,
        qualities: [String],
        direct: [String: DirectMediaFormat]?,
        mediaType: String? = "video",
        images: [DirectImageItem]? = nil
    ) {
        self.title = title
        self.uploader = uploader
        self.duration = duration
        self.thumbnail = thumbnail
        self.extractor = extractor
        self.webpageUrl = webpageUrl
        self.qualities = qualities
        self.direct = direct
        self.mediaType = mediaType
        self.images = images
    }

    var isImage: Bool {
        mediaType == "image" && !(images ?? []).isEmpty
    }

    var imageItems: [DirectImageItem] {
        images ?? []
    }

    func directFormat(for quality: DownloadQuality) -> DirectMediaFormat? {
        direct?[quality.rawValue]
    }

    var formattedDuration: String? {
        guard let duration, duration > 0 else { return nil }
        let total = Int(duration)
        let hours = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, mins, secs)
        }
        return String(format: "%d:%02d", mins, secs)
    }
}

struct SavedItem: Identifiable, Codable, Equatable {
    let id: UUID
    let title: String
    let extractor: String
    let quality: DownloadQuality
    let fileName: String
    let createdAt: Date
    let fileSizeBytes: Int64
    let thumbnailURL: String?
    let isImage: Bool?

    init(
        id: UUID,
        title: String,
        extractor: String,
        quality: DownloadQuality,
        fileName: String,
        createdAt: Date,
        fileSizeBytes: Int64,
        thumbnailURL: String? = nil,
        isImage: Bool = false
    ) {
        self.id = id
        self.title = title
        self.extractor = extractor
        self.quality = quality
        self.fileName = fileName
        self.createdAt = createdAt
        self.fileSizeBytes = fileSizeBytes
        self.thumbnailURL = thumbnailURL
        self.isImage = isImage
    }

    var isImageItem: Bool {
        if let isImage { return isImage }
        let ext = fileURL.pathExtension.lowercased()
        return ["jpg", "jpeg", "png", "webp", "heic", "gif"].contains(ext)
    }

    var badgeLabel: String {
        if isImageItem { return "HD Image" }
        return quality.label
    }

    var fileURL: URL {
        DropSaveStorage.mediaDirectory.appendingPathComponent(fileName)
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }
}

struct UploadedImageResponse: Codable {
    let id: String
    let url: String
    let size: Int64
    let contentType: String

    enum CodingKeys: String, CodingKey {
        case id, url, size
        case contentType = "content_type"
    }
}

struct HostedImageItem: Identifiable, Codable, Equatable {
    let id: UUID
    let remoteId: String
    let url: String
    let sizeBytes: Int64
    let createdAt: Date

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
}

struct HealthResponse: Codable {
    let ok: Bool
    let ytDlp: String
    let version: String?

    enum CodingKeys: String, CodingKey {
        case ok, version
        case ytDlp = "yt_dlp"
    }
}

enum DropSaveStorage {
    static var mediaDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("DropSaveMedia", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var historyFile: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("DropSave", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("history.json")
    }

    static func loadHistory() -> [SavedItem] {
        guard let data = try? Data(contentsOf: historyFile),
              let items = try? JSONDecoder().decode([SavedItem].self, from: data) else {
            return []
        }
        return items.filter { FileManager.default.fileExists(atPath: $0.fileURL.path) }
    }

    static func saveHistory(_ items: [SavedItem]) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: historyFile, options: .atomic)
    }

    static var hostedImagesFile: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("DropSave", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("hosted_images.json")
    }

    static func loadHostedImages() -> [HostedImageItem] {
        guard let data = try? Data(contentsOf: hostedImagesFile),
              let items = try? JSONDecoder().decode([HostedImageItem].self, from: data) else {
            return []
        }
        return items
    }

    static func saveHostedImages(_ items: [HostedImageItem]) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: hostedImagesFile, options: .atomic)
    }
}
