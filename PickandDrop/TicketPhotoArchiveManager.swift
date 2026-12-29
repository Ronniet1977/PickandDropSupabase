import Foundation
import UIKit

@MainActor
final class TicketPhotoArchiveManager {

    static let shared = TicketPhotoArchiveManager()

    private init() {}

    private var isExporting = false

    @discardableResult
    func saveAllTicketsToPhotos(
        loads: [SupabaseLoad]
    ) async -> PhotoExportResult {

        var result = PhotoExportResult()

        guard !isExporting else {
            result.recordFailure(
                "Ticket export already in progress."
            )
            return result
        }

        isExporting = true

        defer {
            isExporting = false
        }

        for load in loads {

            let paths = [
                load.pickup_photo_path,
                load.delivery_photo_path
            ].compactMap { $0 }

            for path in paths where !path.isEmpty {

                do {

                    let data =
                        try await TicketPhotoStorageManager.shared
                            .downloadTicket(path: path)

                    guard let image = UIImage(data: data)
                    else {
                        result.recordFailure(
                            "Invalid ticket picture: \(path)"
                        )
                        continue
                    }

                    let assetID =
                        try await PhotoAlbumManager.shared.save(
                            image: image,
                            to: .tickets,
                            sourcePath: path
                        )

                    result.recordSuccess()

                    print("✅ Ticket photo verified:", path)
                    print("📸 Asset identifier:", assetID)
                    print("🔒 TEST MODE: Supabase picture retained")

                } catch {

                    result.recordFailure(
                        "\(path): \(error.localizedDescription)"
                    )

                    print(
                        "❌ Ticket export failed:",
                        path,
                        error
                    )
                }
            }
        }

        print("========== TICKET EXPORT ==========")
        print("Total:", result.total)
        print("Verified:", result.verified)
        print("Failed:", result.failed)
        print("===================================")

        return result
    }
}
