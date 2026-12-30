//
//  FuelSupabaseManager.swift
//  PickandDrop
//
//  Created by Ronald Thayer Jr on 6/5/26.
//

import Foundation

final class FuelSupabaseManager {

    static let shared = FuelSupabaseManager()

    private init() {}
    
    func fetchFuelForCloseWeek() async throws -> [SupabaseFuel] {

        try await SupabaseRESTManager.shared.fetchAllPages(
            table: "pickdrop_fuel",
            filters: "&is_archived=eq.false",
            as: SupabaseFuel.self
        )
    }
    
    func fetchFuelForPhotoExport() async throws -> [SupabaseFuel] {

        try await SupabaseRESTManager.shared.fetchAllPages(
            table: "pickdrop_fuel",
            filters: "&receipt_path=not.is.null",
            as: SupabaseFuel.self
        )
    }

    func addFuel(
        driverName: String,
        truckNumber: String,
        odometerMiles: Double,
        gallons: Double,
        amount: Double,
        pumpPhotoPath: String?,
        receiptPath: String
    ) async -> Bool {
        
        let pricePerGallon =
        gallons > 0
        ? amount / gallons
        : 0
        
        let body: [String: Any] = [
            
            "driver_name":
                driverName,
            
            "truck_number":
                truckNumber,
            
            "odometer_miles":
                odometerMiles,
            
            "gallons":
                gallons,
            
            "amount":
                amount,
            
            "price_per_gallon":
                pricePerGallon,
            
            "pump_photo_path":
                (pumpPhotoPath as Any?) ?? NSNull(),
            
            "receipt_path":
                receiptPath
        ]
        
        do {
            
            let data =
            try JSONSerialization.data(
                withJSONObject: body
            )
            
            _ =
            try await
            SupabaseRESTManager.shared
                .request(
                    table:
                        "pickdrop_fuel",
                    method:
                        "POST",
                    body:
                        data
                )
            
            print(
                "✅ Supabase fuel added"
            )
            
            return true
            
        } catch {
            
            print(
                "❌ Supabase fuel add failed:",
                error
            )
            
            return false
        }
    }
    
    func updateFuel(
        id: UUID,
        driverName: String,
        truckNumber: String,
        odometerMiles: Double?,
        gallons: Double?,
        amount: Double
    ) async -> Bool {
        
        let pricePerGallon: Any
        
        if let gallons,
           gallons > 0 {
            
            pricePerGallon =
            amount / gallons
            
        } else {
            
            pricePerGallon =
            NSNull()
        }
        
        var body: [String: Any] = [
            
            "driver_name":
                driverName,
            
            "truck_number":
                truckNumber,
            
            "amount":
                amount,
            
            "price_per_gallon":
                pricePerGallon
        ]
        
        if let odometerMiles {
            
            body["odometer_miles"] =
            odometerMiles
            
        } else {
            
            body["odometer_miles"] =
            NSNull()
        }
        
        if let gallons {
            
            body["gallons"] =
            gallons
            
        } else {
            
            body["gallons"] =
            NSNull()
        }
        
        do {
            
            let data =
            try JSONSerialization.data(
                withJSONObject: body
            )
            
            _ =
            try await
            SupabaseRESTManager.shared
                .request(
                    table:
                        "pickdrop_fuel",
                    method:
                        "PATCH",
                    query:
                        "?id=eq.\(id.uuidString)",
                    body:
                        data
                )
            
            print(
                "✅ Fuel entry updated"
            )
            
            return true
            
        } catch {
            
            print(
                "❌ Fuel update failed:",
                error
            )
            
            return false
        }
    }
    
    func deleteFuel(
        id: UUID
    ) async -> Bool {
        
        do {
            _ = try await SupabaseRESTManager.shared.request(
                table: "pickdrop_fuel",
                method: "DELETE",
                query: "?id=eq.\(id.uuidString)"
            )
            
            print("🗑️ Fuel entry deleted:", id)
            return true
            
        } catch {
            print("❌ Failed deleting fuel entry:", error)
            return false
        }
    }
    
    func fetchFuel() async -> [SupabaseFuel] {
        
        do {
            let fuel = try await SupabaseRESTManager.shared.fetchAllPages(
                table: "pickdrop_fuel",
                filters: "&is_archived=eq.false",
                order: "created_at.desc,id.asc",
                as: SupabaseFuel.self
            )
            
            print("✅ Loaded active fuel:", fuel.count)
            
            return fuel
            
        } catch {
            print("❌ Failed loading fuel:", error)
            return []
        }
    }
    
    func fetchAllFuel() async -> [SupabaseFuel] {
        
        do {
            let fuel = try await SupabaseRESTManager.shared.fetchAllPages(
                table: "pickdrop_fuel",
                order: "created_at.desc,id.asc",
                as: SupabaseFuel.self
            )
            
            print("✅ Loaded all fuel:", fuel.count)
            
            return fuel
            
        } catch {
            print("❌ Failed loading all fuel:", error)
            return []
        }
    }
    
    @MainActor
    func archiveVerifiedFuel(
        entry: SupabaseFuel
    ) async throws {

        let body: [String: Any] = [
            "is_archived": true
        ]

        let data = try JSONSerialization.data(
            withJSONObject: body
        )
        
        // Match the exported snapshot atomically in the PATCH, including nulls.
        var snapshot = ""
        snapshot += try archiveFilter("driver_name", entry.driver_name)
        snapshot += try archiveFilter("truck_number", entry.truck_number)
        snapshot += try archiveFilter("created_at", entry.created_at)
        snapshot += try archiveFilter("odometer_miles", entry.odometer_miles)
        snapshot += try archiveFilter("gallons", entry.gallons)
        snapshot += try archiveFilter("amount", entry.amount)
        snapshot += try archiveFilter("price_per_gallon", entry.price_per_gallon)
        snapshot += try archiveFilter("pump_photo_path", entry.pump_photo_path)
        snapshot += try archiveFilter("receipt_path", entry.receipt_path)

        let response =
            try await SupabaseRESTManager.shared.request(
                table: "pickdrop_fuel",
                method: "PATCH",
                query:
                    "?id=eq.\(entry.id.uuidString)" +
                    "&is_archived=eq.false" +
                    snapshot,
                body: data
            )

        struct ArchiveConfirmation: Decodable {
            let id: UUID
            let is_archived: Bool
        }

        let rows = try JSONDecoder()
            .decode([ArchiveConfirmation].self, from: response)

        guard rows.count == 1,
              let updated = rows.first,
              updated.id == entry.id,
              updated.is_archived == true
        else {
            throw SupabaseAuthError.server(
                "Record changed or archive unconfirmed for fuel: \(entry.id)"
            )
        }

        print("✅ Fuel archive verified:", entry.id)
    }
}
