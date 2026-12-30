//
//  PhotoAlbumManager.swift
//  PickandDrop
//
//  Created by Ronald Thayer Jr on 12/29/26.
//

import Foundation
import UIKit
import Photos
import CryptoKit

@MainActor
final class PhotoAlbumManager {

    static let shared = PhotoAlbumManager()

    private init() {}
    
    private var isSavingPhoto = false

    private let exportHistoryKey =
        "PickDropPhotoExportHistoryV2"

    private var exportHistory: [String: String] {

        get {
            UserDefaults.standard.dictionary(
                forKey: exportHistoryKey
            ) as? [String: String] ?? [:]
        }

        set {
            UserDefaults.standard.set(
                newValue,
                forKey: exportHistoryKey
            )
        }
    }

    enum Album: String {

        case tickets = "Pick & Drop Tickets"

        case fuelReceipts = "Pick & Drop Fuel Receipts"
    }

    enum AlbumError: LocalizedError {

        case permissionDenied
        case albumCreationFailed
        case photoCreationFailed
        case exportInProgress

        var errorDescription: String? {

            switch self {

            case .permissionDenied:
                return "Full Photos access is required."

            case .albumCreationFailed:
                return "Unable to create the photo album."

            case .photoCreationFailed:
                return "Unable to save the picture to the album."
                
            case .exportInProgress:
                return "Another picture is currently being saved."
            }
        }
    }

    // MARK: - Photos Permission

    private func requestPermission() async throws {

        let status =
            await PHPhotoLibrary.requestAuthorization(
                for: .readWrite
            )

        guard status == .authorized else {
            throw AlbumError.permissionDenied
        }
    }

    // MARK: - Find Album

    private func findAlbum(
        _ album: Album
    ) -> PHAssetCollection? {

        let options = PHFetchOptions()

        options.predicate = NSPredicate(
            format: "title == %@",
            album.rawValue
        )

        return PHAssetCollection.fetchAssetCollections(
            with: .album,
            subtype: .albumRegular,
            options: options
        ).firstObject
    }

    // MARK: - Create Album

    private func getOrCreateAlbum(
        _ album: Album
    ) async throws -> PHAssetCollection {

        if let existingAlbum = findAlbum(album) {

            return existingAlbum
        }

        try await PHPhotoLibrary.shared().performChanges {

            PHAssetCollectionChangeRequest
                .creationRequestForAssetCollection(
                    withTitle: album.rawValue
                )
        }

        guard let createdAlbum = findAlbum(album) else {

            throw AlbumError.albumCreationFailed
        }

        print("📁 Created album:", album.rawValue)

        return createdAlbum
    }
    
    // Compare the original file, never a thumbnail or a rendered edit.
    private func matches(
        _ identifier: String,
        in collection: PHAssetCollection,
        digest: String
    ) async throws -> Bool {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "localIdentifier == %@", identifier)
        guard let asset = PHAsset.fetchAssets(in: collection, options: options).firstObject else {
            return false
        }

        let request = PHImageRequestOptions()
        request.version = .original
        request.deliveryMode = .highQualityFormat
        request.isNetworkAccessAllowed = true
        let original: Data = try await withCheckedThrowingContinuation { continuation in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: request) {
                data, _, _, info in
                if let data {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: info?[PHImageErrorKey] as? Error ?? URLError(.cannotDecodeContentData))
                }
            }
        }
        return WeeklyPicture.digest(original) == digest &&
            PHAsset.fetchAssets(in: collection, options: options).count == 1
    }

    func verify(_ proof: WeeklyProof) async throws {
        try await requestPermission()
        let album: Album = proof.picture.kind == .receipt ? .fuelReceipts : .tickets
        guard let collection = findAlbum(album),
              try await matches(proof.asset, in: collection, digest: proof.sha256) else {
            throw AlbumError.photoCreationFailed
        }
    }

    // MARK: - Save Picture

    @discardableResult
    func save(
        data: Data,
        sourcePath: String,
        to album: Album
    ) async throws -> String {

        guard !isSavingPhoto else {
            throw AlbumError.exportInProgress
        }

        let login = SupabaseAuthManager.shared.loginID
        isSavingPhoto = true

        defer {
            isSavingPhoto = false
        }

        try await requestPermission()

        let collection =
            try await getOrCreateAlbum(album)

        guard UIImage(data: data) != nil else { throw AlbumError.photoCreationFailed }
        let digest = SHA256.hash(data: data)
        let hexDigest = digest.map { String(format: "%02x", $0) }.joined()
        let historyKey = "\(album.rawValue)|\(Data(digest).base64EncodedString())"
        // A path from the previous release is only a candidate, never proof.
        let legacyID = UserDefaults.standard.dictionary(forKey: "PickDropPhotoExportHistoryV1")?[
            "\(album.rawValue)|\(sourcePath)"
        ] as? String
        if let existingID = exportHistory[historyKey] ?? legacyID,
           try await matches(existingID, in: collection, digest: hexDigest) {
            if exportHistory[historyKey] == nil { exportHistory[historyKey] = existingID }
            return existingID
        }

        // Preserve the exact bytes for later verification.

        try SupabaseAuthManager.shared.requireLogin(login)
        let capture = AssetIdentifierCapture()

        try await PHPhotoLibrary.shared().performChanges {

            guard let albumRequest =
                PHAssetCollectionChangeRequest(
                    for: collection
                )
            else {
                return
            }

            let assetRequest = PHAssetCreationRequest.forAsset()
            assetRequest.addResource(with: .photo, data: data, options: nil)
            guard let placeholder =
                assetRequest.placeholderForCreatedAsset
            else {
                return
            }

            capture.identifier = placeholder.localIdentifier

            albumRequest.addAssets(
                [placeholder] as NSArray
            )
        }

        // MARK: - Verify Exact Asset

        guard let assetID = capture.identifier else { throw AlbumError.photoCreationFailed }
        // Keep a candidate across transient Photos read failures. Every reuse
        // still requires both the original bytes and album membership.
        exportHistory[historyKey] = assetID
        guard try await matches(assetID, in: collection, digest: hexDigest) else {

            throw AlbumError.photoCreationFailed
        }

        print("✅ Verified photo in album:", album.rawValue)
        print("📸 Asset identifier:", assetID)

        return assetID
    }
}

private final class AssetIdentifierCapture: @unchecked Sendable {

    private let lock = NSLock()

    private var storedIdentifier: String?

    var identifier: String? {

        get {

            lock.lock()

            defer {
                lock.unlock()
            }

            return storedIdentifier
        }

        set {

            lock.lock()

            defer {
                lock.unlock()
            }

            storedIdentifier = newValue
        }
    }
}
