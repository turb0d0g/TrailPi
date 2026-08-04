//
//  CameraPhotoLibraryError.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/28/26.
//


//
//  CameraPhotoLibraryWriter.swift
//  SSHSwiftUIDemo
//

import Foundation
import Photos
import UIKit

enum CameraPhotoLibraryError: LocalizedError {
    case authorizationDenied
    case jpegEncodingFailed
    case creationRequestFailed

    var errorDescription: String? {
        switch self {
        case .authorizationDenied:
            return "Photo Library access was denied."
        case .jpegEncodingFailed:
            return "The snapshot could not be encoded as JPEG."
        case .creationRequestFailed:
            return "Photos did not create the requested asset."
        }
    }
}

enum CameraPhotoLibraryWriter {
    static func saveImage(
        _ image: UIImage
    ) async throws {
        let status = await requestAuthorization()

        guard status == .authorized ||
              status == .limited else {
            throw CameraPhotoLibraryError.authorizationDenied
        }

        guard let data = image.jpegData(
            compressionQuality: 0.95
        ) else {
            throw CameraPhotoLibraryError.jpegEncodingFailed
        }

        try await performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(
                with: .photo,
                data: data,
                options: nil
            )
        }

        print(
            "[CameraPhotoLibraryWriter][Image] saved bytes=\(data.count)"
        )
    }

    static func saveVideo(
        at fileURL: URL
    ) async throws {
        let status = await requestAuthorization()

        guard status == .authorized ||
              status == .limited else {
            throw CameraPhotoLibraryError.authorizationDenied
        }

        let size = try fileURL.resourceValues(
            forKeys: [.fileSizeKey]
        ).fileSize ?? 0

        try await performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = false
            request.addResource(
                with: .video,
                fileURL: fileURL,
                options: options
            )
        }

        print(
            "[CameraPhotoLibraryWriter][Video] saved path=\(fileURL.path) bytes=\(size)"
        )
    }

    private static func requestAuthorization() async -> PHAuthorizationStatus {
        await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(
                for: .addOnly
            ) { status in
                continuation.resume(returning: status)
            }
        }
    }

    private static func performChanges(
        _ changes: @escaping () -> Void
    ) async throws {
        try await withCheckedThrowingContinuation {
            (
                continuation:
                    CheckedContinuation<Void, Error>
            ) in

            PHPhotoLibrary.shared().performChanges(
                changes
            ) { success, error in
                if let error {
                    continuation.resume(
                        throwing: error
                    )
                    return
                }

                guard success else {
                    continuation.resume(
                        throwing:
                            CameraPhotoLibraryError
                                .creationRequestFailed
                    )
                    return
                }

                continuation.resume(
                    returning: ()
                )
            }
        }
    }
}
