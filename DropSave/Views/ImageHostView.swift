import PhotosUI
import SwiftUI
import UIKit

enum ImageUploadHelper {
    /// Preserves original JPEG/PNG/GIF/WebP bytes losslessly; converts HEIC/other iOS formats to 92% JPEG for universal app compatibility.
    static func prepare(rawData: Data) -> (data: Data, contentType: String)? {
        if rawData.starts(with: [0xFF, 0xD8, 0xFF]) {
            return (rawData, "image/jpeg")
        }
        if rawData.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) {
            return (rawData, "image/png")
        }
        if rawData.starts(with: [0x47, 0x49, 0x46, 0x38]) {
            return (rawData, "image/gif")
        }
        if rawData.count >= 12,
           rawData.prefix(4) == Data([0x52, 0x49, 0x46, 0x46]),
           rawData.subdata(in: 8..<12) == Data([0x57, 0x45, 0x42, 0x50]) {
            return (rawData, "image/webp")
        }
        guard let image = UIImage(data: rawData) else { return nil }
        if let jpeg = image.jpegData(compressionQuality: 0.92) {
            return (jpeg, "image/jpeg")
        }
        if let png = image.pngData() {
            return (png, "image/png")
        }
        return nil
    }

    static func prepare(image: UIImage) -> (data: Data, contentType: String)? {
        if let jpeg = image.jpegData(compressionQuality: 0.92) {
            return (jpeg, "image/jpeg")
        }
        if let png = image.pngData() {
            return (png, "image/png")
        }
        return nil
    }
}

struct ImageHostView: View {
    @ObservedObject var config: AppConfig
    @Binding var hostedImages: [HostedImageItem]
    let onOpenSettings: () -> Void

    @State private var pickedPhoto: PhotosPickerItem?
    @State private var isUploading = false
    @State private var latestHosted: HostedImageItem?
    @State private var errorMessage: String?
    @State private var toastMessage: String?
    @State private var previewItem: HostedImageItem?
    @State private var shareURLString: String?

    var body: some View {
        NavigationStack {
            List {
                if !config.isConfigured {
                    Section {
                        Button(action: onOpenSettings) {
                            HStack(spacing: 10) {
                                Image(systemName: "key.fill")
                                    .foregroundStyle(.orange)
                                Text("Configure your DropSave server in Settings to create image URLs.")
                                    .font(.footnote)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section {
                    VStack(spacing: 12) {
                        PhotosPicker(selection: $pickedPhoto, matching: .images, photoLibrary: .shared()) {
                            HStack(spacing: 8) {
                                if isUploading {
                                    ProgressView().tint(.white)
                                } else {
                                    Image(systemName: "photo.on.rectangle.angled")
                                }
                                Text(isUploading ? "Uploading..." : "Pick Photo & Create URL")
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isUploading || !config.isConfigured)

                        Button {
                            Task { await uploadClipboardImage() }
                        } label: {
                            Label("Paste Image from Clipboard", systemImage: "doc.on.clipboard")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.bordered)
                        .disabled(isUploading || !config.isConfigured)
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                } footer: {
                    Text("Uploads directly to your DropSave server and gives you a permanent HTTPS image URL (auto-copied to clipboard).")
                }

                if let errorMessage {
                    Section {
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
                    }
                }

                if let latest = latestHosted {
                    Section("Latest Image URL") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 12) {
                                hostedThumbnail(urlString: latest.url)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(latest.url)
                                        .font(.caption.monospaced())
                                        .lineLimit(2)
                                        .textSelection(.enabled)
                                    Text("\(latest.formattedSize) · Ready to paste anywhere")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            HStack(spacing: 10) {
                                Button {
                                    copyURL(latest.url)
                                } label: {
                                    Label("Copy URL", systemImage: "doc.on.doc")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)

                                Button {
                                    shareURLString = latest.url
                                } label: {
                                    Label("Share", systemImage: "square.and.arrow.up")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section {
                    if hostedImages.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "link.circle")
                                .font(.system(size: 36))
                                .foregroundStyle(.orange.opacity(0.8))
                            Text("No hosted images yet")
                                .font(.subheadline.weight(.semibold))
                            Text("Pick a photo or paste a screenshot to get a direct image URL.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                    } else {
                        ForEach(hostedImages) { item in
                            HStack(spacing: 12) {
                                Button {
                                    previewItem = item
                                } label: {
                                    HStack(spacing: 12) {
                                        hostedThumbnail(urlString: item.url)

                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(item.remoteId)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Text("\(item.formattedSize) · \(item.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Spacer(minLength: 4)

                                Button {
                                    copyURL(item.url)
                                } label: {
                                    Image(systemName: "doc.on.doc.fill")
                                        .font(.subheadline)
                                        .foregroundStyle(.orange)
                                        .padding(8)
                                        .background(.orange.opacity(0.14), in: Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Copy image URL")
                            }
                            .padding(.vertical, 2)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    Task { await deleteHosted(item) }
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                } header: {
                    if hostedImages.isEmpty {
                        Text("History")
                    } else {
                        Text("History (\(hostedImages.count))")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .overlay(alignment: .bottom) {
                if let toastMessage {
                    Label(toastMessage, systemImage: "checkmark.circle.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.black.opacity(0.82), in: Capsule())
                        .padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: toastMessage)
            .navigationTitle("Image URL")
            .onChange(of: pickedPhoto) { newItem in
                guard let newItem else { return }
                pickedPhoto = nil
                Task { await uploadPickedPhoto(newItem) }
            }
            .sheet(item: $previewItem) { item in
                NavigationStack {
                    ZStack {
                        Color.black.ignoresSafeArea()
                        AsyncImage(url: URL(string: item.url)) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .scaledToFit()
                            case .failure:
                                Text("Could not load image.")
                                    .foregroundStyle(.secondary)
                            default:
                                ProgressView().tint(.white)
                            }
                        }
                    }
                    .navigationTitle(item.remoteId)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button {
                                copyURL(item.url)
                            } label: {
                                Label("Copy URL", systemImage: "doc.on.doc")
                            }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { previewItem = nil }
                        }
                    }
                }
            }
            .sheet(isPresented: Binding(
                get: { shareURLString != nil },
                set: { if !$0 { shareURLString = nil } }
            )) {
                if let shareURLString, let url = URL(string: shareURLString) {
                    HostActivitySheet(items: [url])
                }
            }
        }
    }

    @ViewBuilder
    private func hostedThumbnail(urlString: String) -> some View {
        Color.orange.opacity(0.12)
            .frame(width: 52, height: 52)
            .overlay {
                if let url = URL(string: urlString) {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                        default:
                            Image(systemName: "photo")
                                .foregroundStyle(.orange)
                        }
                    }
                } else {
                    Image(systemName: "photo")
                        .foregroundStyle(.orange)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .allowsHitTesting(false)
    }

    private func uploadPickedPhoto(_ item: PhotosPickerItem) async {
        errorMessage = nil
        isUploading = true
        defer { isUploading = false }

        do {
            guard let rawData = try await item.loadTransferable(type: Data.self),
                  let prepared = ImageUploadHelper.prepare(rawData: rawData) else {
                throw DropSaveError.serverError("Could not read selected photo.")
            }
            try await performUpload(data: prepared.data, contentType: prepared.contentType)
        } catch {
            errorMessage = error.localizedDescription
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    private func uploadClipboardImage() async {
        errorMessage = nil
        guard let image = UIPasteboard.general.image,
              let prepared = ImageUploadHelper.prepare(image: image) else {
            errorMessage = "No image found in clipboard."
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return
        }

        isUploading = true
        defer { isUploading = false }
        do {
            try await performUpload(data: prepared.data, contentType: prepared.contentType)
        } catch {
            errorMessage = error.localizedDescription
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    private func performUpload(data: Data, contentType: String) async throws {
        let resp = try await DropSaveAPI.shared.uploadImage(
            data: data,
            contentType: contentType,
            serverURL: config.effectiveServerURL,
            apiKey: config.effectiveAPIKey
        )

        let item = HostedImageItem(
            id: UUID(),
            remoteId: resp.id,
            url: resp.url,
            sizeBytes: resp.size,
            createdAt: Date()
        )
        hostedImages.insert(item, at: 0)
        DropSaveStorage.saveHostedImages(hostedImages)
        latestHosted = item

        UIPasteboard.general.string = item.url
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        showToast("URL copied to clipboard!")
    }

    private func deleteHosted(_ item: HostedImageItem) async {
        do {
            try await DropSaveAPI.shared.deleteHostedImage(
                remoteId: item.remoteId,
                serverURL: config.effectiveServerURL,
                apiKey: config.effectiveAPIKey
            )
        } catch {
            // Still remove locally if already gone on server
        }
        hostedImages.removeAll { $0.id == item.id }
        DropSaveStorage.saveHostedImages(hostedImages)
        if latestHosted?.id == item.id {
            latestHosted = nil
        }
    }

    private func copyURL(_ url: String) {
        UIPasteboard.general.string = url
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        showToast("Copied URL")
    }

    private func showToast(_ msg: String) {
        toastMessage = msg
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if toastMessage == msg {
                toastMessage = nil
            }
        }
    }
}

private struct HostActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
