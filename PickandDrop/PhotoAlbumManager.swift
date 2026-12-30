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
        case ambiguousAlbum
        case unverifiedAsset
        case invalidSource

        var errorDescription: String? {

            switch self {

            case .permissionDenied:
                return "Full Photos access is required."

            case .albumCreationFailed:
                return "Unable to create the photo album."

            case .photoCreationFailed:
                return "Unable to save the picture to the album."
                
            case .ambiguousAlbum:
                return "More than one Photos album has this name. Review the albums before retrying."
            case .unverifiedAsset:
                return "The existing picture is missing, edited, or could not be verified in its album. No replacement was created."
            case .invalidSource:
                return "The source JPEG is invalid or has changed since export."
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
    ) throws -> PHAssetCollection? {

        let options = PHFetchOptions()

        options.predicate = NSPredicate(
            format: "title == %@",
            album.rawValue
        )

        let collections = PHAssetCollection.fetchAssetCollections(
            with: .album,
            subtype: .albumRegular,
            options: options
        )
        guard collections.count <= 1 else { throw AlbumError.ambiguousAlbum }
        return collections.firstObject
    }

    // MARK: - Create Album

    private func getOrCreateAlbum(
        _ album: Album
    ) async throws -> PHAssetCollection {

        if let existingAlbum = try findAlbum(album) {

            return existingAlbum
        }

        try await PHPhotoLibrary.shared().performChanges {

            PHAssetCollectionChangeRequest
                .creationRequestForAssetCollection(
                    withTitle: album.rawValue
                )
        }

        guard let createdAlbum = try findAlbum(album) else {

            throw AlbumError.albumCreationFailed
        }

        print("📁 Created album:", album.rawValue)

        return createdAlbum
    }
    
    private func member(_ id: String, in album: PHAssetCollection) -> PHAsset? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "localIdentifier == %@", id)
        let result = PHAsset.fetchAssets(in: album, options: options)
        return result.count == 1 ? result.firstObject : nil
    }

    private func readOriginal(_ asset: PHAsset) async throws -> Data {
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
        return original
    }

    private func verifyAsset(_ id: String, album: Album, digest: String) async throws {
        guard let collection = try findAlbum(album),
              let asset = member(id, in: collection), !asset.hasAdjustments else {
            throw AlbumError.unverifiedAsset
        }
        let bytes = try await readOriginal(asset)
        let pin = "PickDropPhotoOriginalV1|" + id
        let actual = WeeklyPicture.digest(bytes)
        let previous = UserDefaults.standard.string(forKey: pin)
        guard previous == nil || previous == actual,
              PhotoJPEGVerification.matches(bytes, sourceSHA256: digest),
              let current = try findAlbum(album),
              current.localIdentifier == collection.localIdentifier,
              let latest = member(id, in: current), !latest.hasAdjustments,
              latest.modificationDate == asset.modificationDate else {
            throw AlbumError.unverifiedAsset
        }
        // Pin even the generated thumbnail on subsequent reads. This is
        // additional evidence only, never a substitute for the source hash.
        UserDefaults.standard.set(actual, forKey: pin)
    }

    func verify(_ proof: WeeklyProof) async throws {
        try await requestPermission()
        let album: Album = proof.picture.kind == .receipt ? .fuelReceipts : .tickets
        try await verifyAsset(proof.asset, album: album, digest: proof.sha256)
    }

    // Recover after an interrupted export or a lost index. Search only the
    // requested album, without relying on filename, date or visual similarity.
    private func recover(in collection: PHAssetCollection, image: UIImage,
                         digest: String) async throws -> String? {
        guard let cg = image.cgImage else { throw AlbumError.invalidSource }
        let assets = PHAsset.fetchAssets(in: collection, options: nil)
        for i in 0..<assets.count {
            try Task.checkCancellation()
            let asset = assets.object(at: i)
            guard asset.mediaType == .image,
                  (asset.pixelWidth == cg.width && asset.pixelHeight == cg.height) ||
                  (asset.pixelWidth == cg.height && asset.pixelHeight == cg.width) else { continue }
            let bytes = try await readOriginal(asset)
            if PhotoJPEGVerification.matches(bytes, sourceSHA256: digest) {
                return asset.localIdentifier
            }
        }
        return nil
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

        guard PhotoJPEGVerification.valid(data), let image = UIImage(data: data) else {
            throw AlbumError.invalidSource
        }
        let digest = SHA256.hash(data: data)
        let hexDigest = WeeklyPicture.digest(data)
        let historyKey = "\(album.rawValue)|\(Data(digest).base64EncodedString())"
        let pathKey = "PickDropPhotoPathV1|" + WeeklyPicture.digest(Data("\(album.rawValue)|\(sourcePath)".utf8))
        if let expected = UserDefaults.standard.string(forKey: pathKey), expected != hexDigest {
            throw AlbumError.invalidSource
        }
        let legacyID = UserDefaults.standard.dictionary(forKey: "PickDropPhotoExportHistoryV1")?[
            "\(album.rawValue)|\(sourcePath)"
        ] as? String
        var candidate = exportHistory[historyKey] ?? legacyID
        if candidate == nil, let existing = try findAlbum(album) {
            candidate = try await recover(in: existing, image: image, digest: hexDigest)
        }
        if let id = candidate {
            // A known but missing/mismatched asset must never fall through to creation.
            try await verifyAsset(id, album: album, digest: hexDigest)
            try SupabaseAuthManager.shared.requireLogin(login)
            if exportHistory[historyKey] != id { exportHistory[historyKey] = id }
            UserDefaults.standard.set(hexDigest, forKey: pathKey)
            return id
        }

        try SupabaseAuthManager.shared.requireLogin(login)
        let collection = try await getOrCreateAlbum(album)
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
        UserDefaults.standard.set(hexDigest, forKey: pathKey)
        do {
            try await verifyAsset(assetID, album: album, digest: hexDigest)
        } catch {
            throw AlbumError.unverifiedAsset
        }
        try SupabaseAuthManager.shared.requireLogin(login)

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
