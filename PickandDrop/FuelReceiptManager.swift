import Foundation
import UIKit
import Photos

@MainActor
final class FuelReceiptManager {

    static let shared = FuelReceiptManager()

    private init() {}

    private var isExporting = false

    @discardableResult
    func saveAllReceiptsToPhotos(
        fuelEntries: [SupabaseFuel]
    ) async -> PhotoExportResult {

        var result = PhotoExportResult()

        guard !isExporting else {
            result.recordFailure(
                "Fuel export already in progress."
            )
            return result
        }

        isExporting = true

        defer {
            isExporting = false
        }

        for entry in fuelEntries {

            guard let path = entry.receipt_path,
                  !path.isEmpty
            else {
                continue
            }

            do {

                let data =
                    try await FuelReceiptStorageManager.shared
                        .downloadReceipt(path: path)

                guard let image = UIImage(data: data)
                else {
                    result.recordFailure(
                        "Invalid fuel receipt: \(path)"
                    )
                    continue
                }

                let assetID =
                    try await PhotoAlbumManager.shared.save(
                        image: image,
                        to: .fuelReceipts,
                        sourcePath: path
                    )

                result.recordSuccess()

                print("✅ Fuel receipt verified:", path)
                print("📸 Asset identifier:", assetID)
                print("🔒 TEST MODE: Supabase picture retained")

            } catch {

                result.recordFailure(
                    "\(path): \(error.localizedDescription)"
                )

                print(
                    "❌ Fuel receipt export failed:",
                    path,
                    error
                )
            }
        }

        print("========== FUEL EXPORT ==========")
        print("Total:", result.total)
        print("Verified:", result.verified)
        print("Failed:", result.failed)
        print("=================================")

        return result
    }

    func deleteReceiptFromSupabase(
        path: String
    ) async -> Bool {

        print(
            "🔒 Cloud deletion temporarily disabled:",
            path
        )

        return false
    }
}
