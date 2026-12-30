//
//  SupabaseRESTManager.swift
//  PickandDrop
//
//  Created by Ronald Thayer Jr on 6/4/26.
//

import Foundation

final class SupabaseRESTManager {
    
    static let shared = SupabaseRESTManager()
    
    private init() {}
    
    @MainActor
    func verifyAdminAccess() async throws {

        guard let userID =
            SupabaseAuthManager.shared.currentUserID,
            SupabaseAuthManager.shared.accessToken != nil
        else {
            throw SupabaseAuthError.server(
                "An authenticated session is required."
            )
        }

        let data = try await request(
            table: "rpc/is_pickdrop_admin",
            method: "POST",
            body: Data("{}".utf8)
        )

        let isAdmin = try JSONDecoder()
            .decode(Bool.self, from: data)

        guard isAdmin,
              SupabaseAuthManager.shared.currentUserID == userID,
              SupabaseAuthManager.shared.accessToken != nil
        else {
            throw SupabaseAuthError.server(
                "Active administrator access is required."
            )
        }

        print("🔐 Administrator access verified")
    }
    
    func fetchAllPages<T: Decodable & Identifiable>(
        table: String,
        filters: String = "",
        order: String = "id.asc",
        as type: T.Type
    ) async throws -> [T] where T.ID == UUID {

        let login = SupabaseAuthManager.shared.loginID
        var seen = Set<T.ID>()
        var results: [T] = []

        let pageSize = 100
        // Archive/export scans use a UUID cursor so disappearing earlier
        // records cannot shift the next page. Reports retain their sort.
        var position = order == "id.asc" ? "" : "&offset=0"

        while true {
            try Task.checkCancellation()
            try SupabaseAuthManager.shared.requireLogin(login)

            let data = try await request(
                table: table,
                query:
                    "?select=*" +
                    filters + position +
                    "&order=\(order)" +
                    "&limit=\(pageSize)"
            )

            let page = try JSONDecoder()
                .decode([T].self, from: data)

            if page.isEmpty {
                break
            }

            // Reject overlapping pages instead of double billing a row.
            guard page.allSatisfy({ seen.insert($0.id).inserted }) else {
                throw SupabaseAuthError.server("Records changed while loading. Please retry.")
            }
            results.append(contentsOf: page)

            if order == "id.asc", let last = page.last {
                position = "&id=gt.\(last.id.uuidString)"
            } else {
                position = "&offset=\(results.count)"
            }
        }

        print(
            "✅ Complete paginated fetch:",
            table,
            results.count
        )

        return results
    }
    
    func request(
        table: String,
        method: String = "GET",
        query: String = "",
        body: Data? = nil
    ) async throws -> Data {
        
        try await performRequest(
            table: table,
            method: method,
            query: query,
            body: body,
            canRetryAuth: true
        )
    }
    
    
    // MARK: - Perform Request
    
    private func performRequest(
        table: String,
        method: String,
        query: String,
        body: Data?,
        canRetryAuth: Bool
    ) async throws -> Data {
        
        let urlString =
        "\(SupabaseConfig.projectURL)/rest/v1/\(table)\(query)"
        
        guard let url =
                URL(string: urlString)
        else {
            throw URLError(.badURL)
        }
        
        let tokenAtRequestStart =
        SupabaseAuthManager.shared
            .accessToken
        
        let wasAuthenticated =
        tokenAtRequestStart != nil
        
        var request =
        URLRequest(url: url)
        
        request.httpMethod =
        method
        
        request.setValue(
            SupabaseConfig.anonKey,
            forHTTPHeaderField:
                "apikey"
        )
        
        if let accessToken =
            tokenAtRequestStart {
            
            request.setValue(
                "Bearer \(accessToken)",
                forHTTPHeaderField:
                    "Authorization"
            )
            
        } else {
            
            request.setValue(
                "Bearer \(SupabaseConfig.anonKey)",
                forHTTPHeaderField:
                    "Authorization"
            )
        }
        
        request.setValue(
            "application/json",
            forHTTPHeaderField:
                "Content-Type"
        )
        
        request.setValue(
            "application/json",
            forHTTPHeaderField:
                "Accept"
        )
        
        if method == "POST" ||
            method == "PATCH" ||
            method == "DELETE" {
            
            request.setValue(
                "return=representation",
                forHTTPHeaderField:
                    "Prefer"
            )
        }
        
        request.httpBody =
        body
        
#if DEBUG
        
        if wasAuthenticated {
            
            print(
                "🔐 REST request using authenticated user"
            )
            
        } else {
            
            print(
                "⚠️ REST request using anon access"
            )
        }
        
#endif
        
        let login = SupabaseAuthManager.shared.loginID
        let (
            data,
            response
        ) =
        try await URLSession.shared.data(
            for: request
        )
        
        try SupabaseAuthManager.shared.requireLogin(login)
        guard let http =
                response as? HTTPURLResponse
        else {
            throw URLError(
                .badServerResponse
            )
        }
        
        
        // MARK: - Access Token Expired
        
        if http.statusCode == 401,
           wasAuthenticated,
           canRetryAuth {
            
            print(
                "🔄 REST access token rejected — refreshing session"
            )
            
            let auth = SupabaseAuthManager.shared
            guard let user = auth.currentUserID else {
                throw SupabaseAuthError.server("Login required to retry.")
            }
            let restoreResult: AuthRestoreResult
            if auth.accessToken == tokenAtRequestStart {
                restoreResult = await auth.restoreSession()
            } else {
                // A concurrent request already rotated this login's token.
                restoreResult = .restored
            }
            try auth.requireLogin(login)
            guard auth.currentUserID == user, auth.accessToken != nil else {
                throw SupabaseAuthError.server("Login session changed.")
            }
            switch restoreResult {
                
            case .restored:
                
                print(
                    "✅ Auth refreshed — retrying REST request"
                )
                
                return try await performRequest(
                    table: table,
                    method: method,
                    query: query,
                    body: body,
                    canRetryAuth: false
                )
                
                
            case .temporaryFailure:
                
                print(
                    "⚠️ Auth refresh temporarily unavailable"
                )
                
                throw URLError(
                    .networkConnectionLost
                )
                
                
            case .noSession:
                
                print(
                    "❌ No Auth session available for REST retry"
                )
                
                throw SupabaseAuthError.server(
                    "Your login session is unavailable."
                )
                
                
            case .invalidSession:
                
                print(
                    "❌ Auth session expired and cannot be refreshed"
                )
                
                throw SupabaseAuthError.server(
                    "Your login session has expired."
                )
            }
        }
        
        
        // MARK: - Other Errors
        
        guard (200...299).contains(
            http.statusCode
        ) else {
            
            let message =
            String(
                data: data,
                encoding: .utf8
            )
            ?? "Unknown error"
            
            print(
                "❌ Supabase error:",
                http.statusCode,
                message
            )
            
            throw URLError(
                .badServerResponse
            )
        }
        
        return data
    }
}

final class CompanySupabaseManager {

    static let shared = CompanySupabaseManager()

    private init() {}

    func fetchCompanySettings() async -> SupabaseCompanySettings? {

        do {
            let data = try await SupabaseRESTManager.shared.request(
                table: "pickdrop_company_settings",
                query: "?select=*&limit=1"
            )

            let settings = try JSONDecoder()
                .decode([SupabaseCompanySettings].self, from: data)

            print("✅ Loaded company settings")

            return settings.first

        } catch {
            print("❌ Failed loading company settings:", error)
            return nil
        }
    }
    
    func updateCompanySettings(
        id: UUID,
        truckingCompanyName: String,
        pickupCompanyName: String,
        dropoffCompanyName: String,
        companyJoinCode: String,
        ratePerTon: Double,
        fuelSurchargePerTon: Double
    ) async {
        
        let body: [String: Any] = [
            "trucking_company_name": truckingCompanyName,
            "pickup_company_name": pickupCompanyName,
            "dropoff_company_name": dropoffCompanyName,
            "company_join_code": companyJoinCode,
            "rate_per_ton": ratePerTon,
            "fuel_surcharge_per_ton": fuelSurchargePerTon
        ]
        
        do {
            let data = try JSONSerialization.data(
                withJSONObject: body
            )
            
            _ = try await SupabaseRESTManager.shared.request(
                table: "pickdrop_company_settings",
                method: "PATCH",
                query: "?id=eq.\(id.uuidString)",
                body: data
            )
            
            print("✅ Company settings updated")
            
        } catch {
            print("❌ Company settings update failed:", error)
        }
    }
    
    func createCompanySettings(
        truckingCompanyName: String,
        pickupCompanyName: String,
        dropoffCompanyName: String,
        companyJoinCode: String,
        ratePerTon: Double
    ) async {

        let body: [String: Any] = [
            "trucking_company_name": truckingCompanyName,
            "pickup_company_name": pickupCompanyName,
            "dropoff_company_name": dropoffCompanyName,
            "company_join_code": companyJoinCode,
            "rate_per_ton": ratePerTon
        ]

        do {
            let data = try JSONSerialization.data(
                withJSONObject: body
            )

            _ = try await SupabaseRESTManager.shared.request(
                table: "pickdrop_company_settings",
                method: "POST",
                body: data
            )

            print("✅ Supabase company created")

        } catch {
            print("❌ Supabase company create failed:", error)
        }
    }
}

final class LoadSupabaseManager {

    static let shared = LoadSupabaseManager()

    private init() {}
    
    func fetchLoadsForCloseWeek() async throws -> [SupabaseLoad] {

        try await SupabaseRESTManager.shared.fetchAllPages(
            table: "pickdrop_loads",
            filters:
                "&status=eq.delivered" +
                "&is_archived=eq.false",
            as: SupabaseLoad.self
        )
    }
    
    func fetchLoadsForPhotoExport() async throws -> [SupabaseLoad] {

        try await SupabaseRESTManager.shared.fetchAllPages(
            table: "pickdrop_loads",
            filters: "&or=(pickup_photo_path.not.is.null,delivery_photo_path.not.is.null)",
            as: SupabaseLoad.self
        )
    }

    func invoiceLoads() async throws -> [SupabaseLoad] {
        try await SupabaseRESTManager.shared.fetchAllPages(
            table: "pickdrop_loads",
            order: "created_at.desc,id.asc",
            as: SupabaseLoad.self
        )
    }

    func fetchLoads() async -> [SupabaseLoad] {

        do {

            let loads = try await invoiceLoads()
            print("✅ Loaded loads:", loads.count)

            return loads

        } catch {

            print("❌ Failed loading loads:", error)

            return []
        }
    }
    
    func addAdminLoad(
        driverName: String,
        truckNumber: String,
        pickupLocation: String,
        dropoffLocation: String,
        pickupTicketNumber: String,
        pickupTons: Double,
        deliveryTicketNumber: String,
        deliveryTons: Double,
        status: String,
        billingType: String,
        ratePerTon: Double,
        fuelSurchargePerTon: Double,
        ratePerLoad: Double,
        ratePerHour: Double
    ) async {
        
        let now =
        ISO8601DateFormatter()
            .string(from: Date())
        
        var body: [String: Any] = [
            "driver_name": driverName,
            "truck_number": truckNumber,
            
            "pickup_location": pickupLocation,
            "dropoff_location": dropoffLocation,
            
            "pickup_ticket_number": pickupTicketNumber,
            "pickup_tons": pickupTons,
            
            "status": status,
            "picked_up_at": now,
            
            "is_archived": false,
            
            "billing_type": billingType,
            "rate_per_ton": ratePerTon,
            "fuel_surcharge_per_ton": fuelSurchargePerTon,
            "rate_per_load": ratePerLoad,
            "rate_per_hour": ratePerHour
        ]
        
        if status == "delivered" {
            body["delivery_ticket_number"] =
            deliveryTicketNumber
            
            body["delivery_tons"] =
            deliveryTons
            
            body["delivered_at"] =
            now
        }
        
        do {
            let data =
            try JSONSerialization.data(
                withJSONObject: body
            )
            
            _ = try await SupabaseRESTManager
                .shared
                .request(
                    table: "pickdrop_loads",
                    method: "POST",
                    body: data
                )
            
            print("✅ Admin load added")
            print("📷 Scanned load:", status)
            
            print(
                "📍 Admin route:",
                pickupLocation,
                "→",
                dropoffLocation
            )
            
            print(
                "💰 Admin billing:",
                billingType,
                "ton:", ratePerTon,
                "fuel:", fuelSurchargePerTon,
                "load:", ratePerLoad,
                "hour:", ratePerHour
            )
            
        } catch {
            print(
                "❌ Failed adding admin load:",
                error
            )
        }
    }
    
    func addLoad(
        driverName: String,
        truckNumber: String,
        pickupLocation: String,
        dropoffLocation: String,
        pickupTicketNumber: String,
        pickupTons: Double,
        billingType: String,
        ratePerTon: Double,
        fuelSurchargePerTon: Double,
        ratePerLoad: Double,
        ratePerHour: Double,
        pickupPhotoPath: String? = nil
        ) async -> Bool {
        
        let cleanTicket =
        pickupTicketNumber
            .trimmingCharacters(
                in: .whitespacesAndNewlines
            )
        
        if !cleanTicket.isEmpty {
            
            do {
                
                let encodedDriver =
                driverName.addingPercentEncoding(
                    withAllowedCharacters:
                            .urlQueryAllowed
                ) ?? driverName
                
                let encodedTicket =
                cleanTicket.addingPercentEncoding(
                    withAllowedCharacters:
                            .urlQueryAllowed
                ) ?? cleanTicket
                
                let data =
                try await SupabaseRESTManager.shared.request(
                    table: "pickdrop_loads",
                    query:
                        "?select=id&driver_name=eq.\(encodedDriver)&pickup_ticket_number=eq.\(encodedTicket)&is_archived=eq.false&limit=1"
                )
                
                let existing =
                try JSONSerialization.jsonObject(
                    with: data
                ) as? [[String: Any]]
                
                if !(existing?.isEmpty ?? true) {
                    
                    print(
                        "⛔️ Duplicate pickup ticket blocked:",
                        driverName,
                        cleanTicket
                    )
                    
                    return false
                }
                
            } catch {
                
                print(
                    "⚠️ Duplicate ticket check failed:",
                    error
                )
            }
        }
        
        let body: [String: Any] = [
            "driver_name": driverName,
            "truck_number": truckNumber,
            
            "pickup_location": pickupLocation,
            "dropoff_location": dropoffLocation,
            
            "pickup_ticket_number": cleanTicket,
            "pickup_tons": pickupTons,
            "pickup_photo_path":
                (pickupPhotoPath as Any?) ?? NSNull(),
            
            "status":
                billingType == "per_hour"
                ? "delivered"
                : "pickedUp",

            "picked_up_at":
                ISO8601DateFormatter()
                    .string(from: Date()),

            "delivered_at":
                billingType == "per_hour"
                ? ISO8601DateFormatter().string(from: Date())
                : NSNull(),

            "is_archived": false,
            
            "billing_type": billingType,
            
            "rate_per_ton": ratePerTon,
            "fuel_surcharge_per_ton":
                fuelSurchargePerTon,
            
            "rate_per_load": ratePerLoad,
            "rate_per_hour": ratePerHour
        ]
        
        do {
            let data =
            try JSONSerialization.data(
                withJSONObject: body
            )
            
            _ = try await
            SupabaseRESTManager.shared.request(
                table: "pickdrop_loads",
                method: "POST",
                body: data
            )
            
            print("✅ Load added to Supabase")
            
            print(
                "📍 Route:",
                pickupLocation,
                "→",
                dropoffLocation
            )
            
            print(
                "💵 Billing:",
                billingType
            )
            
            switch billingType {
                
            case "per_load":
                print(
                    "💵 Per load:",
                    ratePerLoad
                )
                
            case "per_hour":
                print(
                    "💵 Per hour:",
                    ratePerHour
                )
                
            default:
                print(
                    "💵 Rate per ton:",
                    ratePerTon
                )
                
                print(
                    "⛽ Surcharge:",
                    fuelSurchargePerTon
                )
            }
            
            return true
            
        } catch {
    print(
        "❌ Failed adding Supabase load:",
        error
    )

    return false
}
    }
    
    func deliverLoad(
        loadID: UUID,
        dropoffLocation: String,
        deliveryTicketNumber: String,
        deliveryTons: Double,
        deliveryPhotoPath: String? = nil
    ) async -> Bool {

        var body: [String: Any] = [
            "dropoff_location": dropoffLocation,
            "delivery_ticket_number": deliveryTicketNumber,
            "delivery_tons": deliveryTons,
            "status": "delivered",
            "delivered_at":
                ISO8601DateFormatter()
                    .string(from: Date())
        ]

        if let deliveryPhotoPath {

            body["delivery_photo_path"] =
                deliveryPhotoPath
        }
        
        do {
            
            let data =
            try JSONSerialization.data(
                withJSONObject: body
            )
            
            _ = try await
            SupabaseRESTManager.shared.request(
                table: "pickdrop_loads",
                method: "PATCH",
                query: "?id=eq.\(loadID.uuidString)",
                body: data
            )
            
            print("✅ Supabase load delivered")
            
            return true
            
        } catch {
            
            print(
                "❌ Failed delivering load:",
                error
            )
            
            return false
        }
    }
    
    func updateLoad(
        id: UUID,
        pickupLocation: String,
        dropoffLocation: String,
        pickupTicketNumber: String,
        pickupTons: Double,
        deliveryTicketNumber: String,
        deliveryTons: Double,
        status: String,
        existingDeliveredAt: String?,
        billingType: String,
        ratePerTon: Double,
        fuelSurchargePerTon: Double,
        ratePerLoad: Double,
        ratePerHour: Double
    ) async {

        var body: [String: Any] = [
            "pickup_ticket_number": pickupTicketNumber,
            "pickup_tons": pickupTons,
            "delivery_ticket_number": deliveryTicketNumber,
            "delivery_tons": deliveryTons,
            "status": status,
            "pickup_location": pickupLocation,
            "dropoff_location": dropoffLocation,

            // Billing snapshot
            "billing_type": billingType,
            "rate_per_ton": ratePerTon,
            "fuel_surcharge_per_ton": fuelSurchargePerTon,
            "rate_per_load": ratePerLoad,
            "rate_per_hour": ratePerHour
        ]

        if status == "delivered" {
            body["delivered_at"] =
                existingDeliveredAt ??
                ISO8601DateFormatter().string(from: Date())
        } else {
            body["delivered_at"] = NSNull()
        }

        do {
            let data = try JSONSerialization.data(
                withJSONObject: body
            )

            _ = try await SupabaseRESTManager.shared.request(
                table: "pickdrop_loads",
                method: "PATCH",
                query: "?id=eq.\(id.uuidString)",
                body: data
            )

            print(
                "✅ Supabase load updated:",
                dropoffLocation,
                billingType
            )

        } catch {
            print(
                "❌ Failed updating Supabase load:",
                error
            )
        }
    }
    
    func moveLoad(
        id: UUID,
        driverName: String,
        truckNumber: String
    ) async {
        
        let body: [String: Any] = [
            "driver_name": driverName,
            "truck_number": truckNumber
        ]
        
        do {
            let data = try JSONSerialization.data(
                withJSONObject: body
            )
            
            _ = try await SupabaseRESTManager.shared.request(
                table: "pickdrop_loads",
                method: "PATCH",
                query: "?id=eq.\(id.uuidString)",
                body: data
            )
            
            print("✅ Load moved to \(driverName)")
            
        } catch {
            print("❌ Failed moving load:", error)
        }
    }
    
    func deleteLoad(id: UUID) async {
        
        do {
            _ = try await SupabaseRESTManager.shared.request(
                table: "pickdrop_loads",
                method: "DELETE",
                query: "?id=eq.\(id.uuidString)"
            )
            
            print("🗑 Supabase load deleted")
            
        } catch {
            print("❌ Failed deleting Supabase load:", error)
        }
    }
    
    func archiveVerifiedLoad(
        load: SupabaseLoad
    ) async throws {

        let body: [String: Any] = [
            "is_archived": true
        ]

        let data = try JSONSerialization.data(
            withJSONObject: body
        )
        
        // Match the exported snapshot atomically in the PATCH, including nulls.
        var snapshot = ""
        snapshot += try archiveFilter("driver_name", load.driver_name)
        snapshot += try archiveFilter("truck_number", load.truck_number)
        snapshot += try archiveFilter("created_at", load.created_at)
        snapshot += try archiveFilter("pickup_location", load.pickup_location)
        snapshot += try archiveFilter("dropoff_location", load.dropoff_location)
        snapshot += try archiveFilter("pickup_ticket_number", load.pickup_ticket_number)
        snapshot += try archiveFilter("delivery_ticket_number", load.delivery_ticket_number)
        snapshot += try archiveFilter("pickup_tons", load.pickup_tons)
        snapshot += try archiveFilter("delivery_tons", load.delivery_tons)
        snapshot += try archiveFilter("picked_up_at", load.picked_up_at)
        snapshot += try archiveFilter("delivered_at", load.delivered_at)
        snapshot += try archiveFilter("billing_type", load.billing_type)
        snapshot += try archiveFilter("rate_per_ton", load.rate_per_ton)
        snapshot += try archiveFilter("fuel_surcharge_per_ton", load.fuel_surcharge_per_ton)
        snapshot += try archiveFilter("rate_per_load", load.rate_per_load)
        snapshot += try archiveFilter("rate_per_hour", load.rate_per_hour)
        snapshot += try archiveFilter("billable_hours", load.billable_hours)
        snapshot += try archiveFilter("pickup_photo_path", load.pickup_photo_path)
        snapshot += try archiveFilter("delivery_photo_path", load.delivery_photo_path)

        let response =
            try await SupabaseRESTManager.shared.request(
                table: "pickdrop_loads",
                method: "PATCH",
                query:
                    "?id=eq.\(load.id.uuidString)" +
                    "&status=eq.delivered" +
                    "&is_archived=eq.false" +
                    snapshot,
                body: data
            )

        let rows = try JSONDecoder()
            .decode([SupabaseLoad].self, from: response)

        guard rows.count == 1,
              let updated = rows.first,
              updated.id == load.id,
              updated.is_archived == true
        else {
            throw SupabaseAuthError.server(
                "Record changed or archive unconfirmed for load: \(load.id)"
            )
        }

        print("✅ Load archive verified:", load.id)
    }
}
