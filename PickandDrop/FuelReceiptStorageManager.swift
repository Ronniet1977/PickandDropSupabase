import Foundation
import UIKit

@MainActor
final class FuelReceiptStorageManager {

    static let shared = FuelReceiptStorageManager()

    private init() {}

    private let bucket = "fuel-receipts"

    // MARK: - Upload Receipt

    func uploadReceipt(
        image: UIImage,
        driverName: String
    ) async -> String? {

        guard let userID =
            SupabaseAuthManager.shared.currentUserID
        else {

            print("❌ No authenticated fuel user")

            return nil
        }

        guard let imageData =
            image.jpegData(compressionQuality: 0.45)
        else {
            return nil
        }

        let fileName =
            "\(UUID().uuidString.lowercased()).jpg"

        let path =
            "\(userID.uuidString.lowercased())/\(fileName)"

        do {

            _ = try await storageRequest(
                endpoint: "object/\(bucket)/\(path)",
                method: "POST",
                body: imageData,
                contentType: "image/jpeg"
            )

            print("✅ Receipt uploaded:", path)

            return path

        } catch {

            print("❌ Receipt upload failed:", error)

            return nil
        }
    }

    // MARK: - Download Receipt

    func downloadReceipt(
        path: String
    ) async throws -> Data {

        guard let encodedPath =
            encodePath(path)
        else {
            throw URLError(.badURL)
        }

        return try await storageRequest(
            endpoint:
                "object/authenticated/\(bucket)/\(encodedPath)",
            method: "GET"
        )
    }

    // MARK: - Receipt URL Compatibility

    func fuelReceiptURL(
        _ path: String
    ) -> URL? {

        guard let encodedPath =
            encodePath(path)
        else {
            return nil
        }

        return URL(
            string:
                "\(SupabaseConfig.projectURL)/storage/v1/object/authenticated/\(bucket)/\(encodedPath)"
        )
    }

    // MARK: - Encode Storage Path

    private func encodePath(
        _ path: String
    ) -> String? {

        var allowed = CharacterSet.alphanumerics

        allowed.insert(charactersIn: "-_./")

        return path.addingPercentEncoding(
            withAllowedCharacters: allowed
        )
    }

    // MARK: - Authenticated Storage Request

    private func storageRequest(
        endpoint: String,
        method: String,
        body: Data? = nil,
        contentType: String? = nil,
        canRetryAuth: Bool = true
    ) async throws -> Data {

        guard let token =
            SupabaseAuthManager.shared.accessToken,

            let userID =
                SupabaseAuthManager.shared.currentUserID

        else {

            throw SupabaseAuthError.server(
                "Your login session is unavailable."
            )
        }

        guard let url = URL(
            string:
                "\(SupabaseConfig.projectURL)/storage/v1/\(endpoint)"
        ) else {

            throw URLError(.badURL)
        }

        var request = URLRequest(url: url)
        if method == "GET" {
            request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        }

        request.httpMethod = method

        request.setValue(
            SupabaseConfig.anonKey,
            forHTTPHeaderField: "apikey"
        )

        request.setValue(
            "Bearer \(token)",
            forHTTPHeaderField: "Authorization"
        )

        if let contentType {

            request.setValue(
                contentType,
                forHTTPHeaderField: "Content-Type"
            )
        }

        if method == "POST" {

            request.setValue(
                "false",
                forHTTPHeaderField: "x-upsert"
            )
        }

        request.httpBody = body

        let login = SupabaseAuthManager.shared.loginID
        let (data, response) =
            try await URLSession.shared.data(
                for: request
            )

        try SupabaseAuthManager.shared.requireLogin(login)
        guard let http =
            response as? HTTPURLResponse
        else {

            throw URLError(.badServerResponse)
        }

        // MARK: - Refresh Expired Session

        if http.statusCode == 401,
           canRetryAuth {

            let result =
                await SupabaseAuthManager.shared
                    .restoreSession()

            try SupabaseAuthManager.shared.requireLogin(login)
            switch result {

            case .restored:

                guard
                    SupabaseAuthManager.shared.currentUserID
                    == userID
                else {

                    throw SupabaseAuthError.server(
                        "The authenticated user changed."
                    )
                }

                return try await storageRequest(
                    endpoint: endpoint,
                    method: method,
                    body: body,
                    contentType: contentType,
                    canRetryAuth: false
                )

            case .temporaryFailure:

                throw URLError(.networkConnectionLost)

            case .noSession, .invalidSession:

                throw SupabaseAuthError.server(
                    "Your login session has expired."
                )
            }
        }

        guard (200...299).contains(http.statusCode)
        else {

            let message =
                String(data: data, encoding: .utf8)
                ?? "Unknown fuel storage error"

            print(
                "❌ Fuel storage error:",
                http.statusCode,
                message
            )

            throw SupabaseAuthError.server(message)
        }

        return data
    }
}
