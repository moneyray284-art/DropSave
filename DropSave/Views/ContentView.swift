import AVKit
import SwiftUI
import UIKit

struct ContentView: View {
    @Binding var incomingURL: String?

    @StateObject private var config = AppConfig()
    @AppStorage("dropsave.defaultQuality") private var defaultQualityRaw = DownloadQuality.best.rawValue
    @AppStorage("dropsave.autoSavePhotos") private var autoSaveToPhotos = true

    @FocusState private var isURLFieldFocused: Bool

    @State private var urlInput = ""
    @State private var selectedQuality: DownloadQuality = .best
    @State private var mediaInfo: MediaInfo?
    @State private var isFetchingInfo = false
    @State private var isDownloading = false
    @State private var downloadProgress: Double = 0
    @State private var downloadMode: DownloadMode = .server
    @State private var downloadTask: Task<Void, Never>?
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var libraryToast: String?
    @State private var history: [SavedItem] = DropSaveStorage.loadHistory()
    @State private var hostedImages: [HostedImageItem] = DropSaveStorage.loadHostedImages()
    @State private var activeTab = 0
    @State private var playingItem: SavedItem?
    @State private var shareFileURL: URL?
    @State private var healthStatus: String?
    @State private var isCheckingHealth = false
    @State private var savedCredentialsNotice = false

    var body: some View {
        TabView(selection: $activeTab) {
            downloadTab
                .tabItem { Label("Download", systemImage: "arrow.down.circle.fill") }
                .tag(0)

            ImageHostView(
                config: config,
                hostedImages: $hostedImages,
                onOpenSettings: { activeTab = 3 }
            )
            .tabItem { Label("Host", systemImage: "link.circle.fill") }
            .tag(1)

            libraryTab
                .tabItem { Label("Library", systemImage: "play.square.stack.fill") }
                .tag(2)

            settingsTab
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                .tag(3)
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
                Group {
                    if item.isImageItem {
                        SavedImageViewer(fileURL: item.fileURL)
                    } else {
                        VideoPlayer(player: AVPlayer(url: item.fileURL))
                            .ignoresSafeArea(edges: .bottom)
                    }
                }
                .navigationTitle(item.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if item.isImageItem {
                        ToolbarItem(placement: .topBarLeading) {
                            Button {
                                shareFileURL = item.fileURL
                            } label: {
                                Image(systemName: "square.and.arrow.up")
                            }
                        }
                    }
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
                    if !config.isConfigured {
                        Button {
                            activeTab = 3
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "key.fill")
                                    .foregroundStyle(.orange)
                                Text("Configure your DropSave server in Settings to start downloading.")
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

                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Media Link")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            if !urlInput.isEmpty || mediaInfo != nil {
                                Button("Clear") {
                                    clearCurrentLink()
                                }
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(isDownloading)
                            }
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                if let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                                   !clip.isEmpty {
                                    urlInput = RedditResolver.extractFirstHTTPURL(from: clip)
                                    isURLFieldFocused = false
                                    Task { await inspectURL() }
                                }
                            } label: {
                                Label("Paste & Fetch", systemImage: "doc.on.clipboard")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(isFetchingInfo || isDownloading)
                        }

                        HStack(spacing: 8) {
                            Image(systemName: "link")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)

                            TextField("TikTok, Instagram, X, Reddit, YouTube...", text: $urlInput)
                                .focused($isURLFieldFocused)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .submitLabel(.go)
                                .onSubmit { Task { await inspectURL() } }

                            if !urlInput.isEmpty {
                                Button {
                                    clearCurrentLink()
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .accessibilityLabel("Clear link")
                            }
                        }
                        .padding(12)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))

                        Button {
                            isURLFieldFocused = false
                            Task { await inspectURL() }
                        } label: {
                            HStack(spacing: 8) {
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
                    .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20)
                            .stroke(Color.primary.opacity(0.06), lineWidth: 1)
                    )
                    .zIndex(2)

                    if let info = mediaInfo {
                        previewCard(info)
                            .zIndex(1)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    if isDownloading {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Text(mediaInfo?.isImage == true ? "Saving HD Image..." : "Downloading \(selectedQuality.label)")
                                    .font(.subheadline.weight(.semibold))
                                Label(downloadMode.badgeTitle, systemImage: downloadMode.systemImage)
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(.orange.opacity(0.16), in: Capsule())
                                    .foregroundStyle(.orange)
                                Spacer()
                                if downloadProgress > 0 {
                                    Text("\(Int(downloadProgress * 100))%")
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text(downloadMode == .server ? "Preparing..." : "Connecting...")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            ProgressView(value: downloadProgress > 0 ? downloadProgress : nil)
                                .tint(.orange)

                            HStack {
                                Spacer()
                                Button(role: .destructive) {
                                    downloadTask?.cancel()
                                } label: {
                                    Label("Cancel", systemImage: "xmark.circle")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(16)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
                    }

                    if let statusMessage {
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            Text(statusMessage)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.green)
                            Spacer()
                            Button {
                                self.statusMessage = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.green.opacity(0.75))
                            }
                        }
                        .padding(14)
                        .background(.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                    }

                    if let errorMessage {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                            Text(errorMessage)
                                .font(.subheadline)
                                .foregroundStyle(.red)
                            Spacer()
                            Button {
                                self.errorMessage = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.red.opacity(0.75))
                            }
                        }
                        .padding(14)
                        .background(.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                    }
                }
                .padding()
                .animation(.easeInOut(duration: 0.2), value: mediaInfo != nil)
                .animation(.easeInOut(duration: 0.2), value: isDownloading)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("DropSave")
        }
    }

    private func previewCard(_ info: MediaInfo) -> some View {
        let isDirectAvailable = info.isImage || info.directFormat(for: selectedQuality) != nil
        let images = info.imageItems

        return VStack(alignment: .leading, spacing: 12) {
            if info.isImage && images.count > 1 {
                TabView {
                    ForEach(Array(images.enumerated()), id: \.element.id) { idx, img in
                        ZStack(alignment: .bottomTrailing) {
                            Color(.secondarySystemBackground)
                                .frame(height: 220)
                                .overlay {
                                    AsyncImage(url: URL(string: img.url)) { phase in
                                        switch phase {
                                        case .success(let image):
                                            image
                                                .resizable()
                                                .scaledToFill()
                                        case .failure:
                                            Image(systemName: "photo")
                                                .font(.title2)
                                                .foregroundStyle(.secondary)
                                        default:
                                            ProgressView()
                                        }
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .contentShape(RoundedRectangle(cornerRadius: 14))
                                .allowsHitTesting(false)

                            HStack(spacing: 6) {
                                if let res = img.resolutionLabel {
                                    Text(res)
                                }
                                Text("\(idx + 1)/\(images.count)")
                            }
                            .font(.caption2.monospacedDigit().weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.72), in: Capsule())
                            .padding(10)
                            .allowsHitTesting(false)
                        }
                    }
                }
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .contentShape(RoundedRectangle(cornerRadius: 14))
                .tabViewStyle(.page(indexDisplayMode: .automatic))
            } else if let thumb = info.thumbnail, let thumbURL = URL(string: thumb) {
                ZStack(alignment: .bottomTrailing) {
                    Color(.secondarySystemBackground)
                        .frame(height: info.isImage ? 220 : 190)
                        .overlay {
                            AsyncImage(url: thumbURL) { phase in
                                switch phase {
                                case .success(let image):
                                    image
                                        .resizable()
                                        .scaledToFill()
                                case .failure:
                                    Image(systemName: info.isImage ? "photo" : "film")
                                        .font(.title2)
                                        .foregroundStyle(.secondary)
                                default:
                                    ProgressView()
                                }
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .contentShape(RoundedRectangle(cornerRadius: 14))
                        .allowsHitTesting(false)

                    if let dur = info.formattedDuration {
                        Text(dur)
                            .font(.caption2.monospacedDigit().weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.72), in: Capsule())
                            .padding(10)
                            .allowsHitTesting(false)
                    } else if let res = images.first?.resolutionLabel {
                        Text(res)
                            .font(.caption2.monospacedDigit().weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.72), in: Capsule())
                            .padding(10)
                            .allowsHitTesting(false)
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

                if info.isImage {
                    Label(images.count > 1 ? "\(images.count) HD Images" : "HD Image", systemImage: "photo.fill")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.blue.opacity(0.15), in: Capsule())
                        .foregroundStyle(.blue)
                } else if isDirectAvailable {
                    Label("Instant Direct", systemImage: "bolt.fill")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.green.opacity(0.15), in: Capsule())
                        .foregroundStyle(.green)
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

            if !info.isImage {
                Picker("Quality", selection: $selectedQuality) {
                    ForEach(DownloadQuality.allCases) { q in
                        Text(q.label).tag(q)
                    }
                }
                .pickerStyle(.segmented)
            }

            Button {
                isURLFieldFocused = false
                downloadTask?.cancel()
                downloadTask = Task {
                    if info.isImage {
                        await startImageDownload(info: info)
                    } else {
                        await startDownload(info: info)
                    }
                }
            } label: {
                let buttonTitle: String = {
                    if info.isImage {
                        return images.count > 1 ? "Save All \(images.count) HD Images" : "Save HD Image"
                    }
                    return "Download \(selectedQuality.label)"
                }()
                Label(buttonTitle, systemImage: info.isImage ? "square.and.arrow.down" : "arrow.down.to.line")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isDownloading)
        }
        .padding(16)
        .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    // MARK: - Library Tab

    private var totalLibrarySize: String {
        let bytes = history.reduce(Int64(0)) { $0 + $1.fileSizeBytes }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private var libraryTab: some View {
        NavigationStack {
            Group {
                if history.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "play.square.stack")
                            .font(.system(size: 44))
                            .foregroundStyle(.orange.opacity(0.8))
                        Text("No downloads yet")
                            .font(.headline)
                        Text("Paste a link or use the iOS Share Sheet to save videos offline.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 36)
                    }
                } else {
                    List {
                        Section {
                            ForEach(history) { item in
                                HStack(spacing: 12) {
                                    Button {
                                        playingItem = item
                                    } label: {
                                        HStack(spacing: 12) {
                                            libraryThumbnail(for: item)

                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(item.title)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(2)
                                                Text("\(item.extractor) · \(item.badgeLabel) · \(item.formattedSize)")
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    Spacer(minLength: 4)

                                    Menu {
                                        Button {
                                            playingItem = item
                                        } label: {
                                            Label(item.isImageItem ? "View" : "Play", systemImage: item.isImageItem ? "photo" : "play.circle")
                                        }

                                        if item.isImageItem || !item.quality.isAudio {
                                            Button {
                                                Task { await saveExistingToPhotos(item) }
                                            } label: {
                                                Label("Save to Photos", systemImage: "photo.on.rectangle")
                                            }
                                        }

                                        if item.isImageItem {
                                            Button {
                                                Task { await hostSavedImage(item) }
                                            } label: {
                                                Label("Create Image URL", systemImage: "link.circle")
                                            }
                                        }

                                        Button {
                                            shareFileURL = item.fileURL
                                        } label: {
                                            Label("Share / Save to Files", systemImage: "square.and.arrow.up")
                                        }

                                        Divider()

                                        Button(role: .destructive) {
                                            deleteItem(item)
                                        } label: {
                                            Label("Delete", systemImage: "trash")
                                        }
                                    } label: {
                                        Image(systemName: "ellipsis.circle")
                                            .font(.title3)
                                            .foregroundStyle(.secondary)
                                            .padding(.leading, 4)
                                    }
                                }
                                .padding(.vertical, 4)
                                .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                    if item.isImageItem || !item.quality.isAudio {
                                        Button {
                                            Task { await saveExistingToPhotos(item) }
                                        } label: {
                                            Label("Photos", systemImage: "photo.on.rectangle")
                                        }
                                        .tint(.orange)
                                    }
                                    Button {
                                        shareFileURL = item.fileURL
                                    } label: {
                                        Label("Share", systemImage: "square.and.arrow.up")
                                    }
                                    .tint(.blue)
                                }
                            }
                            .onDelete { indexSet in
                                for index in indexSet {
                                    deleteItem(history[index])
                                }
                            }
                        } header: {
                            Text("\(history.count) \(history.count == 1 ? "item" : "items") · \(totalLibrarySize)")
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .overlay(alignment: .bottom) {
                if let libraryToast {
                    Label(libraryToast, systemImage: "checkmark.circle.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.black.opacity(0.82), in: Capsule())
                        .padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: libraryToast)
            .navigationTitle("Library")
        }
    }

    @ViewBuilder
    private func libraryThumbnail(for item: SavedItem) -> some View {
        let iconName = item.isImageItem ? "photo.fill" : (item.quality.isAudio ? "waveform" : "play.fill")
        ZStack {
            if item.isImageItem, let uiImage = UIImage(contentsOfFile: item.fileURL.path) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            } else if let thumb = item.thumbnailURL, let url = URL(string: thumb) {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image
                            .resizable()
                            .scaledToFill()
                    } else {
                        Color.orange.opacity(0.16)
                    }
                }
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay {
                    Image(systemName: iconName)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(6)
                        .background(.black.opacity(0.5), in: Circle())
                }
            } else {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.orange.opacity(0.16))
                    .frame(width: 56, height: 56)
                Image(systemName: iconName)
                    .foregroundStyle(.orange)
            }
        }
    }

    // MARK: - Settings Tab

    private var settingsTab: some View {
        NavigationStack {
            Form {
                Section {
                    if config.hasBuiltInCredentials {
                        HStack {
                            Label("Server", systemImage: "lock.shield.fill")
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(config.useCustomServer ? "Custom Override" : "Built-in (Secured)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(config.useCustomServer ? .orange : .green)
                        }
                    }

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

                    if config.hasBuiltInCredentials {
                        Toggle("Use Custom Server", isOn: $config.useCustomServer)
                    }

                    if !config.hasBuiltInCredentials || config.useCustomServer {
                        TextField("Server URL (https://...)", text: $config.customServerURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)

                        SecureField("API Key", text: $config.customAPIKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        Button {
                            config.saveCustomCredentials()
                            savedCredentialsNotice = true
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            Task {
                                try? await Task.sleep(nanoseconds: 2_000_000_000)
                                savedCredentialsNotice = false
                            }
                        } label: {
                            HStack {
                                Text("Save to Keychain")
                                Spacer()
                                if savedCredentialsNotice {
                                    Text("Saved")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.green)
                                }
                            }
                        }

                        if config.hasBuiltInCredentials {
                            Button("Reset to Built-in Server", role: .destructive) {
                                config.clearCustomCredentials()
                                healthStatus = nil
                            }
                        }
                    }
                } header: {
                    Text("Backend")
                } footer: {
                    if config.hasBuiltInCredentials && !config.useCustomServer {
                        Text("Server URL and API key are securely bundled in this build and hidden from Settings.")
                    } else {
                        Text("Custom credentials are stored securely in the iOS Keychain.")
                    }
                }

                Section("Defaults") {
                    Picker("Default Quality", selection: $defaultQualityRaw) {
                        ForEach(DownloadQuality.allCases) { q in
                            Text(q.label).tag(q.rawValue)
                        }
                    }

                    Toggle("Auto-Save to Photos", isOn: $autoSaveToPhotos)
                }

                Section("About") {
                    LabeledContent("App", value: "DropSave 0.4.0")
                    Text("Use the iOS Share Sheet inside TikTok, IG, X, Reddit, or other apps to save videos and HD wallpapers in one tap.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
        }
    }

    // MARK: - Actions

    private func clearCurrentLink() {
        isURLFieldFocused = false
        urlInput = ""
        mediaInfo = nil
        errorMessage = nil
        statusMessage = nil
    }

    private func inspectURL() async {
        errorMessage = nil
        statusMessage = nil
        isFetchingInfo = true
        defer { isFetchingInfo = false }

        do {
            let info = try await DropSaveAPI.shared.fetchInfo(
                mediaURL: urlInput,
                serverURL: config.effectiveServerURL,
                apiKey: config.effectiveAPIKey
            )
            mediaInfo = info
        } catch {
            mediaInfo = nil
            errorMessage = error.localizedDescription
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    private func startDownload(info: MediaInfo) async {
        errorMessage = nil
        statusMessage = nil
        downloadProgress = 0
        isDownloading = true
        defer {
            isDownloading = false
            downloadTask = nil
        }

        do {
            let (localURL, fileName) = try await DropSaveAPI.shared.downloadMedia(
                info: info,
                quality: selectedQuality,
                serverURL: config.effectiveServerURL,
                apiKey: config.effectiveAPIKey,
                onMode: { mode in
                    downloadMode = mode
                },
                onProgress: { progress in
                    downloadProgress = progress
                }
            )

            let attrs = try? FileManager.default.attributesOfItem(atPath: localURL.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

            let item = SavedItem(
                id: UUID(),
                title: info.title,
                extractor: info.extractor,
                quality: selectedQuality,
                fileName: fileName,
                createdAt: Date(),
                fileSizeBytes: size,
                thumbnailURL: info.thumbnail
            )
            history.insert(item, at: 0)
            DropSaveStorage.saveHistory(history)

            if autoSaveToPhotos && !selectedQuality.isAudio {
                try await PhotoSaver.saveVideoToPhotos(fileURL: localURL)
                statusMessage = "Saved to Photos & Library!"
            } else {
                statusMessage = "Saved to Library!"
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch is CancellationError {
            statusMessage = nil
            errorMessage = "Download cancelled."
        } catch {
            errorMessage = error.localizedDescription
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    private func startImageDownload(info: MediaInfo) async {
        let images = info.imageItems
        guard !images.isEmpty else { return }

        errorMessage = nil
        statusMessage = nil
        downloadProgress = 0
        downloadMode = .directCDN
        isDownloading = true
        defer {
            isDownloading = false
            downloadTask = nil
        }

        do {
            let total = Double(images.count)
            for (index, img) in images.enumerated() {
                try Task.checkCancellation()
                let (localURL, fileName) = try await DropSaveAPI.shared.downloadImage(item: img) { fraction in
                    downloadProgress = (Double(index) + fraction) / total
                }

                let attrs = try? FileManager.default.attributesOfItem(atPath: localURL.path)
                let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

                let displayTitle = images.count > 1 ? "\(info.title) (\(index + 1)/\(images.count))" : info.title
                let saved = SavedItem(
                    id: UUID(),
                    title: displayTitle,
                    extractor: info.extractor,
                    quality: .best,
                    fileName: fileName,
                    createdAt: Date(),
                    fileSizeBytes: size,
                    thumbnailURL: img.url,
                    isImage: true
                )
                history.insert(saved, at: 0)
                DropSaveStorage.saveHistory(history)

                if autoSaveToPhotos {
                    try await PhotoSaver.saveImageToPhotos(fileURL: localURL)
                }
            }

            let plural = images.count > 1 ? "\(images.count) HD images" : "HD image"
            statusMessage = autoSaveToPhotos
                ? "Saved \(plural) to Photos & Library!"
                : "Saved \(plural) to Library!"
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch is CancellationError {
            statusMessage = nil
            errorMessage = "Download cancelled."
        } catch {
            errorMessage = error.localizedDescription
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    private func hostSavedImage(_ item: SavedItem) async {
        do {
            let rawData = try Data(contentsOf: item.fileURL)
            guard let prepared = ImageUploadHelper.prepare(rawData: rawData) else {
                throw DropSaveError.serverError("Could not read image file.")
            }
            let resp = try await DropSaveAPI.shared.uploadImage(
                data: prepared.data,
                contentType: prepared.contentType,
                serverURL: config.effectiveServerURL,
                apiKey: config.effectiveAPIKey
            )
            let hosted = HostedImageItem(
                id: UUID(),
                remoteId: resp.id,
                url: resp.url,
                sizeBytes: resp.size,
                createdAt: Date()
            )
            hostedImages.insert(hosted, at: 0)
            DropSaveStorage.saveHostedImages(hostedImages)
            UIPasteboard.general.string = hosted.url
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            showLibraryToast("Image URL copied!")
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            showLibraryToast(error.localizedDescription)
        }
    }

    private func saveExistingToPhotos(_ item: SavedItem) async {
        do {
            if item.isImageItem {
                try await PhotoSaver.saveImageToPhotos(fileURL: item.fileURL)
            } else {
                try await PhotoSaver.saveVideoToPhotos(fileURL: item.fileURL)
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            showLibraryToast("Saved to Photos")
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            showLibraryToast(error.localizedDescription)
        }
    }

    private func showLibraryToast(_ message: String) {
        libraryToast = message
        Task {
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if libraryToast == message {
                libraryToast = nil
            }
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
            let health = try await DropSaveAPI.shared.checkHealth(serverURL: config.effectiveServerURL)
            healthStatus = health.ok ? "OK (yt-dlp \(health.ytDlp))" : "Unhealthy"
        } catch {
            healthStatus = "Failed"
        }
    }
}

private struct SavedImageViewer: View {
    let fileURL: URL

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let uiImage = UIImage(contentsOfFile: fileURL.path) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFit()
            } else {
                Text("Unable to load image.")
                    .foregroundStyle(.secondary)
            }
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
