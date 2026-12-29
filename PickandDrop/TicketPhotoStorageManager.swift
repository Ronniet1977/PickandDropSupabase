//
//  TicketPhotoStorageManager.swift
//  PickandDrop
//
//  Created by Ronald Thayer Jr on 12/29/26.
//

import Foundation
import UIKit

@MainActor
final class TicketPhotoStorageManager {

    static let shared = TicketPhotoStorageManager()

    private init() {}

    private let bucket = "ticket-photos"

    enum TicketType: String {
        case pickup
        case delivery
    }

    // MARK: - Upload Ticket

    func uploadTicket(
        image: UIImage,
        type: TicketType
    ) async throws -> String {

        guard let userID =
                SupabaseAuthManager.shared.currentUserID
        else {
            throw SupabaseAuthError.server(
                "No authenticated user."
            )
        }

        guard let data = image.jpegData(
            compressionQuality: 0.75
        ) else {
            throw SupabaseAuthError.server(
                "Unable to prepare ticket picture."
            )
        }

        let path =
            "\(userID.uuidString.lowercased())/" +
            "\(type.rawValue)/" +
            "\(UUID().uuidString.lowercased()).jpg"

        _ = try await storageRequest(
            endpoint: "object/\(bucket)/\(path)",
            method: "POST",
            body: data,
            contentType: "image/jpeg"
        )

        print("✅ Ticket photo uploaded:", path)

        return path
    }

    // MARK: - Download Ticket

    func downloadTicket(
        path: String
    ) async throws -> Data {

        try await storageRequest(
            endpoint: "object/authenticated/\(bucket)/\(path)",
            method: "GET"
        )
    }

    // MARK: - Delete Ticket

    func deleteTicket(
        path: String
    ) async throws {

        let body = try JSONSerialization.data(
            withJSONObject: [
                "prefixes": [path]
            ]
        )

        _ = try await storageRequest(
            endpoint: "object/\(bucket)",
            method: "DELETE",
            body: body,
            contentType: "application/json"
        )

        print("✅ Ticket photo delete request completed:", path)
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

        let (data, response) =
            try await URLSession.shared.data(
                for: request
            )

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

            switch result {

            case .restored:

                guard SupabaseAuthManager.shared.currentUserID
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
                ?? "Unknown storage error"

            print(
                "❌ Ticket storage error:",
                http.statusCode,
                message
            )

            throw SupabaseAuthError.server(message)
        }

        return data
    }
}
