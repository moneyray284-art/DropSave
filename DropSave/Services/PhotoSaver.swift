import Foundation
import Photos

enum PhotoSaver {
    private static func ensureAuthorization() async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw DropSaveError.serverError("Photos permission denied. Enable it in iOS Settings.")
        }
    }

    static func saveVideoToPhotos(fileURL: URL) async throws {
        try await ensureAuthorization()

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: fileURL)
            }) { success, error in
                if let error {
                    cont.resume(throwing: error)
                } else if success {
                    cont.resume(returning: ())
                } else {
                    cont.resume(throwing: DropSaveError.serverError("Could not save video to Photos."))
                }
            }
        }
    }

    static func saveImageToPhotos(fileURL: URL) async throws {
        try await ensureAuthorization()

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: fileURL)
            }) { success, error in
                if let error {
                    cont.resume(throwing: error)
                } else if success {
                    cont.resume(returning: ())
                } else {
                    cont.resume(throwing: DropSaveError.serverError("Could not save image to Photos."))
                }
            }
        }
    }
}
