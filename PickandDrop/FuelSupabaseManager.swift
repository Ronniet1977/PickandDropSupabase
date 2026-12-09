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

    func addFuel(
        driverName: String,
        truckNumber: String,
        odometerMiles: Double,
        gallons: Double,
        amount: Double,
        pumpPhotoPath: String,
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
                pumpPhotoPath,
            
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
    
    func markReceiptSaved(
        fuelID: UUID
    ) async {

        let body: [String: Any] = [
            "receipt_saved_by_admin": true,
            "receipt_saved_at": ISO8601DateFormatter().string(from: Date()),
            "receipt_path": NSNull()
        ]

        do {
            let data = try JSONSerialization.data(withJSONObject: body)

            _ = try await SupabaseRESTManager.shared.request(
                table: "pickdrop_fuel",
                method: "PATCH",
                query: "?id=eq.\(fuelID.uuidString)",
                body: data
            )

            print("✅ Fuel receipt marked saved")

        } catch {
            print("❌ Failed marking receipt saved:", error)
        }
    }

    func fetchFuel() async -> [SupabaseFuel] {
        
        do {
            let data = try await SupabaseRESTManager.shared.request(
                table: "pickdrop_fuel",
                query: "?select=*&is_archived=eq.false&order=created_at.desc"
            )
            
            let fuel = try JSONDecoder()
                .decode([SupabaseFuel].self, from: data)
            
            print("✅ Loaded active fuel:", fuel.count)
            
            return fuel
            
        } catch {
            print("❌ Failed loading fuel:", error)
            return []
        }
    }
    
    func fetchAllFuel() async -> [SupabaseFuel] {
        
        do {
            let data = try await SupabaseRESTManager.shared.request(
                table: "pickdrop_fuel",
                query: "?select=*&order=created_at.desc"
            )
            
            let fuel = try JSONDecoder()
                .decode([SupabaseFuel].self, from: data)
            
            print("✅ Loaded all fuel:", fuel.count)
            
            return fuel
            
        } catch {
            print("❌ Failed loading all fuel:", error)
            return []
        }
    }
    
    func archiveAllFuel() async {
        
        let body: [String: Any] = [
            "is_archived": true
        ]
        
        do {
            let data = try JSONSerialization.data(withJSONObject: body)
            
            _ = try await SupabaseRESTManager.shared.request(
                table: "pickdrop_fuel",
                method: "PATCH",
                query: "?is_archived=eq.false",
                body: data
            )
            
            print("⛽ Fuel archived")
            
        } catch {
            print("❌ Failed archiving fuel:", error)
        }
    }
}



