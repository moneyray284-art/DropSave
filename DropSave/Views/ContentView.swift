import AVKit
import SwiftUI

struct ContentView: View {
    @Binding var incomingURL: String?

    @AppStorage("dropsave.serverURL") private var serverURL = "https://dl.aiorayisguilty.me"
    @AppStorage("dropsave.apiKey") private var apiKey = ""
    @AppStorage("dropsave.defaultQuality") private var defaultQualityRaw = DownloadQuality.best.rawValue
    @AppStorage("dropsave.autoSavePhotos") private var autoSaveToPhotos = true

    @State private var urlInput = ""
    @State private var selectedQuality: DownloadQuality = .best
    @State private var mediaInfo: MediaInfo?
    @State private var isFetchingInfo = false
    @State private var isDownloading = false
    @State private var downloadProgress: Double = 0
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var history: [SavedItem] = DropSaveStorage.loadHistory()
    @State private var activeTab = 0
    @State private var playingItem: SavedItem?
    @State private var shareFileURL: URL?
    @State private var healthStatus: String?
    @State private var isCheckingHealth = false

    var body: some View {
        TabView(selection: $activeTab) {
            downloadTab
                .tabItem { Label("Download", systemImage: "arrow.down.circle.fill") }
                .tag(0)

            libraryTab
                .tabItem { Label("Library", systemImage: "play.rectangle.stack.fill") }
                .tag(1)

            settingsTab
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                .tag(2)
        }
        .tint(.orange)
        .onAppear {
            if let q = DownloadQuality(rawValue: defaultQualityRaw) {
                selectedQuality = q
            }
        }
        .onChange(of: incomingURL) { newValue in
            guard let newValue, !newValue.isEmpty else { return }
            activeTab = 0
            urlInput = newValue
            incomingURL = nil
            Task { await inspectURL() }
        }
        .sheet(item: $playingItem) { item in
            NavigationStack {
                VideoPlayer(player: AVPlayer(url: item.fileURL))
                    .ignoresSafeArea(edges: .bottom)
                    .navigationTitle(item.title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { playingItem = nil }
                        }
                    }
            }
        }
        .sheet(isPresented: Binding(
            get: { shareFileURL != nil },
            set: { if !$0 { shareFileURL = nil } }
        )) {
            if let shareFileURL {
                ActivitySheet(items: [shareFileURL])
            }
        }
    }

    // MARK: - Download Tab

    private var downloadTab: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button {
                            activeTab = 2
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "key.fill")
                                    .foregroundStyle(.orange)
                                Text("Add your DropSave API key in Settings to start downloading.")
                                    .font(.footnote)
                                    .multilineTextAlignment(.leading)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(12)
                            .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Media Link")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Button {
                                if let clip = UIPasteboard.general.string {
                                    urlInput = clip
                                    Task { await inspectURL() }
                                }
                            } label: {
                                Label("Paste", systemImage: "doc.on.clipboard")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        HStack(spacing: 8) {
                            TextField("https://tiktok.com/... or ig / x / reddit", text: $urlInput)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .submitLabel(.go)
                                .onSubmit { Task { await inspectURL() } }

                            if !urlInput.isEmpty {
                                Button {
                                    urlInput = ""
                                    mediaInfo = nil
                                    errorMessage = nil
                                    statusMessage = nil
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(12)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))

                        Button {
                            Task { await inspectURL() }
                        } label: {
                            HStack {
                                if isFetchingInfo {
                                    ProgressView().tint(.white)
                                } else {
                                    Image(systemName: "sparkle.magnifyingglass")
                                }
                                Text(isFetchingInfo ? "Inspecting..." : "Fetch Info")
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isFetchingInfo || isDownloading)
                    }
                    .padding(16)
                    .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 18))

                    if let info = mediaInfo {
                        previewCard(info)
                    }

                    if isDownloading {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Downloading \(selectedQuality.label)...")
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                Text("\(Int(downloadProgress * 100))%")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            ProgressView(value: downloadProgress > 0 ? downloadProgress : nil)
                                .tint(.orange)
                        }
                        .padding(16)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
                    }

                    if let statusMessage {
                        Label(statusMessage, systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.green)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                    }

                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                    }
                }
                .padding()
            }
            .navigationTitle("DropSave")
        }
    }

    private func previewCard(_ info: MediaInfo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let thumb = info.thumbnail, let thumbURL = URL(string: thumb) {
                AsyncImage(url: thumbURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                            .frame(height: 185)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    default:
                        RoundedRectangle(cornerRadius: 14)
                            .fill(Color(.secondarySystemBackground))
                            .frame(height: 120)
                            .overlay { ProgressView() }
                    }
                }
            }

            HStack(spacing: 8) {
                Text(info.extractor.uppercased())
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.orange.opacity(0.18), in: Capsule())
                    .foregroundStyle(.orange)

                if let dur = info.formattedDuration {
                    Text(dur)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }

            Text(info.title)
                .font(.headline)
                .lineLimit(3)

            if !info.uploader.isEmpty {
                Text(info.uploader)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Picker("Quality", selection: $selectedQuality) {
                ForEach(DownloadQuality.allCases) { q in
                    Text(q.label).tag(q)
                }
            }
            .pickerStyle(.segmented)

            Button {
                Task { await startDownload(info: info) }
            } label: {
                Label("Download \(selectedQuality.label)", systemImage: "arrow.down.to.line")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isDownloading)
        }
        .padding(16)
        .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    // MARK: - Library Tab

    private var libraryTab: some View {
        NavigationStack {
            Group {
                if history.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "film.stack")
                            .font(.system(size: 40))
                            .foregroundStyle(.secondary)
                        Text("No downloads yet")
                            .font(.headline)
                        Text("Paste a link or use the iOS Share Sheet to save videos offline.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                } else {
                    List {
                        ForEach(history) { item in
                            HStack(spacing: 12) {
                                Button {
                                    playingItem = item
                                } label: {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 10)
                                            .fill(Color.orange.opacity(0.16))
                                            .frame(width: 48, height: 48)
                                        Image(systemName: item.quality.isAudio ? "waveform" : "play.fill")
                                            .foregroundStyle(.orange)
                                    }
                                }
                                .buttonStyle(.plain)

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(2)
                                    Text("\(item.extractor) · \(item.quality.label) · \(item.formattedSize)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                Menu {
                                    Button {
                                        playingItem = item
                                    } label: {
                                        Label("Play", systemImage: "play.circle")
                                    }

                                    if !item.quality.isAudio {
                                        Button {
                                            Task { await saveExistingToPhotos(item) }
                                        } label: {
                                            Label("Save to Photos", systemImage: "photo.on.rectangle")
                                        }
                                    }

                                    Button {
                                        shareFileURL = item.fileURL
                                    } label: {
                                        Label("Share / Save to Files", systemImage: "square.and.arrow.up")
                                    }

                                    Button(role: .destructive) {
                                        deleteItem(item)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                        .font(.title3)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .onDelete { indexSet in
                            for index in indexSet {
                                deleteItem(history[index])
                            }
                        }
                    }
                }
            }
            .navigationTitle("Library")
        }
    }

    // MARK: - Settings Tab

    private var settingsTab: some View {
        NavigationStack {
            Form {
                Section("Backend Server") {
                    TextField("https://dl.aiorayisguilty.me", text: $serverURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    SecureField("API Key", text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button {
                        Task { await testConnection() }
                    } label: {
                        HStack {
                            Text("Test Server Connection")
                            Spacer()
                            if isCheckingHealth {
                                ProgressView()
                            } else if let healthStatus {
                                Text(healthStatus)
                                    .font(.caption)
                                    .foregroundStyle(healthStatus.hasPrefix("OK") ? .green : .red)
                            }
                        }
                    }
                }

                Section("Defaults") {
                    Picker("Default Quality", selection: $defaultQualityRaw) {
                        ForEach(DownloadQuality.allCases) { q in
                            Text(q.label).tag(q.rawValue)
                        }
                    }

                    Toggle("Auto-Save Videos to Photos", isOn: $autoSaveToPhotos)
                }

                Section("About") {
                    LabeledContent("App", value: "DropSave 0.1.0")
                    Text("Use the iOS Share Sheet inside TikTok, IG, X, Reddit, or other apps and pick DropSave to download in one tap.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
        }
    }

    // MARK: - Actions

    private func inspectURL() async {
        errorMessage = nil
        statusMessage = nil
        isFetchingInfo = true
        defer { isFetchingInfo = false }

        do {
            let info = try await DropSaveAPI.shared.fetchInfo(mediaURL: urlInput, serverURL: serverURL, apiKey: apiKey)
            mediaInfo = info
        } catch {
            mediaInfo = nil
            errorMessage = error.localizedDescription
        }
    }

    private func startDownload(info: MediaInfo) async {
        errorMessage = nil
        statusMessage = nil
        downloadProgress = 0
        isDownloading = true
        defer { isDownloading = false }

        do {
            let (localURL, fileName) = try await DropSaveAPI.shared.downloadMedia(
                mediaURL: info.webpageUrl,
                quality: selectedQuality,
                serverURL: serverURL,
                apiKey: apiKey
            ) { progress in
                downloadProgress = progress
            }

            let attrs = try? FileManager.default.attributesOfItem(atPath: localURL.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

            let item = SavedItem(
                id: UUID(),
                title: info.title,
                extractor: info.extractor,
                quality: selectedQuality,
                fileName: fileName,
                createdAt: Date(),
                fileSizeBytes: size
            )
            history.insert(item, at: 0)
            DropSaveStorage.saveHistory(history)

            if autoSaveToPhotos && !selectedQuality.isAudio {
                try await PhotoSaver.saveVideoToPhotos(fileURL: localURL)
                statusMessage = "Saved to Photos & Library!"
            } else {
                statusMessage = "Saved to Library!"
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveExistingToPhotos(_ item: SavedItem) async {
        do {
            try await PhotoSaver.saveVideoToPhotos(fileURL: item.fileURL)
            statusMessage = "Saved \"\(item.title)\" to Photos."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteItem(_ item: SavedItem) {
        try? FileManager.default.removeItem(at: item.fileURL)
        history.removeAll { $0.id == item.id }
        DropSaveStorage.saveHistory(history)
    }

    private func testConnection() async {
        isCheckingHealth = true
        defer { isCheckingHealth = false }
        do {
            let health = try await DropSaveAPI.shared.checkHealth(serverURL: serverURL)
            healthStatus = health.ok ? "OK (yt-dlp \(health.ytDlp))" : "Unhealthy"
        } catch {
            healthStatus = "Failed"
        }
    }
}

private struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
