//
//  PhotoAlbumManager.swift
//  PickandDrop
//
//  Created by Ronald Thayer Jr on 12/29/26.
//

import Foundation
import UIKit
import Photos

@MainActor
final class PhotoAlbumManager {

    static let shared = PhotoAlbumManager()

    private init() {}
    
    private var isSavingPhoto = false

    private let exportHistoryKey =
        "PickDropPhotoExportHistoryV1"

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
    
    private func containsAsset(
        identifier: String,
        in collection: PHAssetCollection
    ) -> Bool {

        let options = PHFetchOptions()

        options.predicate = NSPredicate(
            format: "localIdentifier == %@",
            identifier
        )

        let assets = PHAsset.fetchAssets(
            in: collection,
            options: options
        )

        return assets.count == 1
    }

    // MARK: - Save Picture

    @discardableResult
    func save(
        image: UIImage,
        to album: Album,
        sourcePath: String? = nil
    ) async throws -> String {

        guard !isSavingPhoto else {
            throw AlbumError.exportInProgress
        }

        isSavingPhoto = true

        defer {
            isSavingPhoto = false
        }

        try await requestPermission()

        let collection =
            try await getOrCreateAlbum(album)

        let historyKey = sourcePath.map {
            "\(album.rawValue)|\($0)"
        }

        // MARK: - Duplicate Protection

        if let historyKey,
           let existingID = exportHistory[historyKey],
           containsAsset(
               identifier: existingID,
               in: collection
           ) {

            print("⏭️ Photo already exported:", historyKey)

            return existingID
        }

        // MARK: - Create Exact Photo

        let capture = AssetIdentifierCapture()

        try await PHPhotoLibrary.shared().performChanges {

            guard let albumRequest =
                PHAssetCollectionChangeRequest(
                    for: collection
                )
            else {
                return
            }

            let assetRequest =
                PHAssetChangeRequest
                    .creationRequestForAsset(from: image)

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

        guard let assetID = capture.identifier,
              containsAsset(
                  identifier: assetID,
                  in: collection
              )
        else {

            throw AlbumError.photoCreationFailed
        }

        // MARK: - Remember Successful Export

        if let historyKey {

            var history = exportHistory

            history[historyKey] = assetID

            exportHistory = history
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
