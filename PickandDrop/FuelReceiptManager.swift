import Foundation

@MainActor
final class FuelReceiptManager {

    static let shared = FuelReceiptManager()

    private init() {}

    private var isExporting = false

    @discardableResult
    func saveAllReceiptsToPhotos(
        fuelEntries: [SupabaseFuel]
    ) async -> PhotoExportResult {

        let login = SupabaseAuthManager.shared.loginID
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

                try SupabaseAuthManager.shared.requireLogin(login)
                let data =
                    try await FuelReceiptStorageManager.shared
                        .downloadReceipt(path: path)

                try SupabaseAuthManager.shared.requireLogin(login)
                let assetID =
                    try await PhotoAlbumManager.shared.save(
                        data: data,
                        sourcePath: path,
                        to: .fuelReceipts
                    )

                try SupabaseAuthManager.shared.requireLogin(login)
                result.recordSuccess()

                print("✅ Fuel receipt verified:", path)
                print("📸 Asset identifier:", assetID)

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
}
