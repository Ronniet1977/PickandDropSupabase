import Foundation

@MainActor
final class TicketPhotoArchiveManager {

    static let shared = TicketPhotoArchiveManager()

    private init() {}

    private var isExporting = false

    @discardableResult
    func saveAllTicketsToPhotos(
        loads: [SupabaseLoad]
    ) async -> PhotoExportResult {

        let login = SupabaseAuthManager.shared.loginID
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

                    try SupabaseAuthManager.shared.requireLogin(login)
                    let data =
                        try await TicketPhotoStorageManager.shared
                            .downloadTicket(path: path)

                    try SupabaseAuthManager.shared.requireLogin(login)
                    let assetID =
                        try await PhotoAlbumManager.shared.save(
                            data: data,
                            sourcePath: path,
                            to: .tickets
                        )

                    try SupabaseAuthManager.shared.requireLogin(login)
                    result.recordSuccess()

                    print("✅ Ticket photo verified:", path)
                    print("📸 Asset identifier:", assetID)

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
