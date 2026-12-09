//
//  FuelReportsView.swift
//  PickandDrop
//
//  Created by Ronald Thayer Jr on 6/5/26.
//

import SwiftUI

enum FuelReportPeriod: String, CaseIterable, Identifiable {
    case weekly = "Weekly"
    case monthly = "Monthly"
    case yearly = "Yearly"
    
    var id: String { rawValue }
}

struct FuelReportsView: View {

    @State private var fuelEntries: [SupabaseFuel] = []
    @State private var selectedYear = Calendar.current.component(.year, from: Date())
    @State private var selectedPeriod: FuelReportPeriod = .weekly
    
    @State private var selectedDriverName: String?
    @State private var selectedTruckNumber: String?

    var years: [Int] {

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [
            .withInternetDateTime,
            .withFractionalSeconds
        ]

        let parsed = fuelEntries.compactMap { entry -> Int? in

            guard let text = entry.created_at,
                  let date = formatter.date(from: text)
            else { return nil }

            return Calendar.current.component(.year, from: date)
        }

        return Array(Set(parsed)).sorted(by: >)
    }

    var yearlyEntries: [SupabaseFuel] {

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [
            .withInternetDateTime,
            .withFractionalSeconds
        ]

        return fuelEntries.filter { entry in

            guard let text = entry.created_at,
                  let date = formatter.date(from: text)
            else { return false }

            return Calendar.current.component(
                .year,
                from: date
            ) == selectedYear
        }
    }

    var periodTotal: Double {
        
        filteredEntries.reduce(0.0) {
            $0 + ($1.amount ?? 0)
        }
    }
    
    var periodGallons: Double {
        
        filteredEntries.reduce(0.0) {
            $0 + ($1.gallons ?? 0)
        }
    }
    
    var averagePricePerGallon: Double {
        
        let entriesWithGallons =
        filteredEntries.filter {
            ($0.gallons ?? 0) > 0
        }
        
        let gallons =
        entriesWithGallons.reduce(0.0) {
            $0 + ($1.gallons ?? 0)
        }
        
        let cost =
        entriesWithGallons.reduce(0.0) {
            $0 + ($1.amount ?? 0)
        }
        
        guard gallons > 0 else {
            return 0
        }
        
        return cost / gallons
    }
    
    var truckTotals: [
        (
            truck: String,
            gallons: Double,
            total: Double,
            mileage: Double
        )
    ] {
        
        let grouped =
        Dictionary(
            grouping: filteredEntries
        ) {
            $0.truck_number ?? "Unknown"
        }
        
        return grouped.map {
            truck,
            entries in
            
            let gallons =
            entries.reduce(0.0) {
                $0 + ($1.gallons ?? 0)
            }
            
            let total =
            entries.reduce(0.0) {
                $0 + ($1.amount ?? 0)
            }
            
            let latestMileage =
            entries
                .compactMap {
                    $0.odometer_miles
                }
                .max()
            ?? 0
            
            return (
                truck,
                gallons,
                total,
                latestMileage
            )
        }
        .sorted {
            $0.truck < $1.truck
        }
    }
    
    var filteredEntries: [SupabaseFuel] {
        
        let calendar =
        Calendar.current
        
        let now =
        Date()
        
        return fuelEntries.filter { entry in
            
            guard let date =
                    parseFuelDate(
                        entry.created_at
                    )
            else {
                return false
            }
            
            switch selectedPeriod {
                
            case .weekly:
                
                guard
                    let weekInterval =
                        calendar.dateInterval(
                            of: .weekOfYear,
                            for: now
                        )
                else {
                    return false
                }
                
                return
                date >= weekInterval.start &&
                date < weekInterval.end
                
            case .monthly:
                
                return
                calendar.isDate(
                    date,
                    equalTo: now,
                    toGranularity: .month
                ) &&
                calendar.isDate(
                    date,
                    equalTo: now,
                    toGranularity: .year
                )
                
            case .yearly:
                
                return
                calendar.component(
                    .year,
                    from: date
                ) == selectedYear
            }
        }
    }

    var body: some View {
        List {
            Section {
                
                Picker(
                    "Period",
                    selection: $selectedPeriod
                ) {
                    
                    ForEach(FuelReportPeriod.allCases) { period in
                        Text(period.rawValue)
                            .tag(period)
                    }
                }
                .pickerStyle(.segmented)
            }
            
            if selectedPeriod == .yearly {
                
                Section("Year") {
                    
                    Picker(
                        "Select Year",
                        selection: $selectedYear
                    ) {
                        
                        ForEach(
                            years,
                            id: \.self
                        ) { year in
                            
                            Text(String(year))
                                .tag(year)
                        }
                    }
                }
            }

            Section("Summary") {
                
                HStack {
                    
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Fuel Cost")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        
                        Text(
                            "$\(periodTotal, specifier: "%.2f")"
                        )
                        .font(.title2.bold())
                    }
                    
                    Spacer()
                    
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Gallons")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        
                        Text(
                            "\(periodGallons, specifier: "%.2f")"
                        )
                        .font(.title2.bold())
                    }
                    
                    Spacer()
                    
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Avg $/Gal")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        
                        Text(
                            "$\(averagePricePerGallon, specifier: "%.2f")"
                        )
                        .font(.title2.bold())
                    }
                }
                .padding(.vertical, 6)
            }

            Section("By Driver") {
                
                ForEach(
                    driverTotals,
                    id: \.name
                ) { item in
                    
                    Button {
                        
                        selectedDriverName =
                        item.name
                        
                    } label: {
                        
                        VStack(
                            alignment: .leading,
                            spacing: 4
                        ) {
                            
                            Text(item.name)
                                .fontWeight(.semibold)
                            
                            HStack {
                                
                                Text(
                                    "\(item.gallons, specifier: "%.2f") gal"
                                )
                                
                                Spacer()
                                
                                Text(
                                    "$\(item.total, specifier: "%.2f")"
                                )
                                .fontWeight(.semibold)
                            }
                            .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            
            Section("By Truck") {
                
                ForEach(
                    truckTotals,
                    id: \.truck
                ) { item in
                    
                    Button {
                        
                        selectedTruckNumber =
                        item.truck
                        
                    } label: {
                        
                        VStack(
                            alignment: .leading,
                            spacing: 4
                        ) {
                            
                            Text("Truck \(item.truck)")
                                .fontWeight(.semibold)
                            
                            HStack {
                                
                                Text(
                                    "\(item.gallons, specifier: "%.2f") gal"
                                )
                                
                                Spacer()
                                
                                Text(
                                    "$\(item.total, specifier: "%.2f")"
                                )
                            }
                            .foregroundStyle(.secondary)
                            
                            Text(
                                "Latest Mileage: \(item.mileage, specifier: "%.0f")"
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            
                            if let mpgValue =
                                averageMPG(
                                    for: item.truck
                                ) {
                                
                                Text(
                                    "Average MPG: \(mpgValue, specifier: "%.2f")"
                                )
                                .font(.caption.bold())
                                
                            } else {
                                
                                Text(
                                    "Average MPG: Need 2 fuel stops"
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle("Fuel Reports")
        .onAppear {
            Task {
                fuelEntries =
                await FuelSupabaseManager.shared.fetchAllFuel()
                
                print("Fuel entries:", fuelEntries.count)

                for fuel in fuelEntries {
                    print("DATE:", fuel.created_at ?? "nil")
                }

                if let firstYear = years.first {
                    selectedYear = firstYear
                }
            }
        }
        .sheet(
            item:
                Binding(
                    get: {
                        selectedDriverName.map {
                            FuelSelection(
                                value: $0
                            )
                        }
                    },
                    set: {
                        selectedDriverName =
                        $0?.value
                    }
                )
        ) { selection in
            
            NavigationStack {
                
                FuelDetailView(
                    title: selection.value,
                    entries:
                        filteredEntries.filter {
                            $0.driver_name ==
                            selection.value
                        },
                    allFuelEntries: fuelEntries,
                    onFuelUpdated: {
                        
                        Task {
                            
                            fuelEntries =
                            await FuelSupabaseManager.shared
                                .fetchAllFuel()
                        }
                    }
                )
            }
        }
        .sheet(
            item:
                Binding(
                    get: {
                        selectedTruckNumber.map {
                            FuelSelection(
                                value: $0
                            )
                        }
                    },
                    set: {
                        selectedTruckNumber =
                        $0?.value
                    }
                )
        ) { selection in
            
            NavigationStack {
                
                FuelDetailView(
                    title:
                        "Truck \(selection.value)",
                    entries:
                        filteredEntries.filter {
                            $0.truck_number ==
                            selection.value
                        },
                    allFuelEntries: fuelEntries,
                    onFuelUpdated: {
                        
                        Task {
                            
                            fuelEntries =
                            await FuelSupabaseManager.shared
                                .fetchAllFuel()
                        }
                    }
                )
            }
        }
    }

    var driverTotals: [
        (
            name: String,
            gallons: Double,
            total: Double
        )
    ] {
        
        let grouped =
        Dictionary(
            grouping: filteredEntries
        ) {
            $0.driver_name ?? "Unknown"
        }
        
        return grouped.map {
            name,
            entries in
            
            (
                name,
                entries.reduce(0.0) {
                    $0 + ($1.gallons ?? 0)
                },
                entries.reduce(0.0) {
                    $0 + ($1.amount ?? 0)
                }
            )
        }
        .sorted {
            $0.name < $1.name
        }
    }
    
    private func parseFuelDate(
        _ text: String?
    ) -> Date? {
        
        guard let text else {
            return nil
        }
        
        let fractional =
        ISO8601DateFormatter()
        
        fractional.formatOptions = [
            .withInternetDateTime,
            .withFractionalSeconds
        ]
        
        if let date =
            fractional.date(from: text) {
            
            return date
        }
        
        let standard =
        ISO8601DateFormatter()
        
        standard.formatOptions = [
            .withInternetDateTime
        ]
        
        return standard.date(from: text)
    }
    
    private func mpg(
        for entry: SupabaseFuel
    ) -> Double? {
        
        guard
            let truck =
                entry.truck_number,
            let currentMileage =
                entry.odometer_miles,
            let gallons =
                entry.gallons,
            gallons > 0
        else {
            return nil
        }
        
        let truckEntries =
        fuelEntries
            .filter {
                $0.truck_number == truck &&
                $0.odometer_miles != nil
            }
            .sorted {
                ($0.odometer_miles ?? 0) <
                    ($1.odometer_miles ?? 0)
            }
        
        guard
            let currentIndex =
                truckEntries.firstIndex(
                    where: {
                        $0.id == entry.id
                    }
                ),
            currentIndex > 0
        else {
            return nil
        }
        
        let previousEntry =
        truckEntries[
            currentIndex - 1
        ]
        
        guard
            let previousMileage =
                previousEntry.odometer_miles
        else {
            return nil
        }
        
        let milesDriven =
        currentMileage -
        previousMileage
        
        guard
            milesDriven > 0,
            milesDriven < 5_000
        else {
            return nil
        }
        
        let calculatedMPG =
        milesDriven / gallons
        
        guard
            calculatedMPG > 0,
            calculatedMPG < 50
        else {
            return nil
        }
        
        return calculatedMPG
    }
    
    private func averageMPG(
        for truck: String
    ) -> Double? {
        
        let truckEntries =
        fuelEntries
            .filter {
                $0.truck_number == truck &&
                $0.odometer_miles != nil &&
                ($0.gallons ?? 0) > 0
            }
            .sorted {
                ($0.odometer_miles ?? 0) <
                    ($1.odometer_miles ?? 0)
            }
        
        guard truckEntries.count >= 2 else {
            return nil
        }
        
        var totalMiles = 0.0
        var totalGallons = 0.0
        
        for index in 1..<truckEntries.count {
            
            guard
                let previousMileage =
                    truckEntries[index - 1]
                    .odometer_miles,
                let currentMileage =
                    truckEntries[index]
                    .odometer_miles,
                let gallons =
                    truckEntries[index]
                    .gallons
            else {
                continue
            }
            
            let milesDriven =
            currentMileage -
            previousMileage
            
            guard
                milesDriven > 0,
                milesDriven < 5_000,
                gallons > 0
            else {
                continue
            }
            
            totalMiles += milesDriven
            totalGallons += gallons
        }
        
        guard totalGallons > 0 else {
            return nil
        }
        
        let mpg =
        totalMiles / totalGallons
        
        guard
            mpg > 0,
            mpg < 50
        else {
            return nil
        }
        
        return mpg
    }
}


private struct FuelSelection:
    Identifiable {
    
    let value: String
    
    var id: String {
        value
    }
}

private struct FuelDetailView: View {
    
    let title: String
    let entries: [SupabaseFuel]
    let allFuelEntries: [SupabaseFuel]
    let onFuelUpdated: () -> Void
    
    @State private var selectedEntry: SupabaseFuel?
    
    var body: some View {
        
        List {
            
            ForEach(entries) { entry in
                
                Button {
                    
                    selectedEntry = entry
                    
                } label: {
                    
                    VStack(
                        alignment: .leading,
                        spacing: 10
                    ) {
                        
                        HStack {
                            
                            Text(
                                entry.driver_name
                                ?? "Unknown Driver"
                            )
                            .font(.headline)
                            
                            Spacer()
                            
                            Text(
                                entry.truck_number
                                ?? "Unknown Truck"
                            )
                            .foregroundStyle(
                                .secondary
                            )
                        }
                        
                        HStack {
                            
                            VStack(
                                alignment: .leading
                            ) {
                                
                                Text("Mileage")
                                    .font(.caption)
                                    .foregroundStyle(
                                        .secondary
                                    )
                                
                                Text(
                                    entry.odometer_miles
                                        .map {
                                            String(
                                                format:
                                                    "%.0f",
                                                $0
                                            )
                                        }
                                    ?? "—"
                                )
                            }
                            
                            Spacer()
                            
                            VStack(
                                alignment: .leading
                            ) {
                                
                                Text("Gallons")
                                    .font(.caption)
                                    .foregroundStyle(
                                        .secondary
                                    )
                                
                                Text(
                                    entry.gallons
                                        .map {
                                            String(
                                                format:
                                                    "%.2f",
                                                $0
                                            )
                                        }
                                    ?? "—"
                                )
                            }
                            
                            Spacer()
                            
                            VStack(
                                alignment: .leading
                            ) {
                                
                                Text("Total")
                                    .font(.caption)
                                    .foregroundStyle(
                                        .secondary
                                    )
                                
                                Text(
                                    String(
                                        format:
                                            "$%.2f",
                                        entry.amount
                                        ?? 0
                                    )
                                )
                            }
                        }
                        
                        if let price =
                            entry.price_per_gallon {
                            
                            Text(
                                "Price/Gallon: $\(price, specifier: "%.3f")"
                            )
                            .font(.caption)
                            .foregroundStyle(
                                .secondary
                            )
                        }
                        
                        if let mpgValue =
                            mpg(for: entry) {
                            
                            Text(
                                "Fuel Economy: \(mpgValue, specifier: "%.2f") MPG"
                            )
                            .font(.caption.bold())
                        }
                        
                        if let pumpPath =
                            entry.pump_photo_path,
                           !pumpPath.isEmpty {
                            
                            VStack(
                                alignment: .leading,
                                spacing: 6
                            ) {
                                
                                Text("Pump Photo")
                                    .font(.caption.bold())
                                
                                SupabaseStorageImage(
                                    path: pumpPath
                                )
                                .frame(
                                    maxHeight: 220
                                )
                                .clipShape(
                                    RoundedRectangle(
                                        cornerRadius: 12
                                    )
                                )
                            }
                        }
                        
                        if let receiptPath =
                            entry.receipt_path,
                           !receiptPath.isEmpty {
                            
                            VStack(
                                alignment: .leading,
                                spacing: 6
                            ) {
                                
                                Text("Receipt")
                                    .font(.caption.bold())
                                
                                SupabaseStorageImage(
                                    path: receiptPath
                                )
                                .frame(
                                    maxHeight: 220
                                )
                                .clipShape(
                                    RoundedRectangle(
                                        cornerRadius: 12
                                    )
                                )
                            }
                        }
                    }
                    .padding(
                        .vertical,
                        8
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .navigationTitle(title)
        .sheet(item: $selectedEntry) { entry in
            
            NavigationStack {
                
                EditFuelEntryView(
                    entry: entry,
                    onSaved: {
                        selectedEntry = nil
                        onFuelUpdated()
                    }
                )
            }
        }
    }
    
    private func mpg(
        for entry: SupabaseFuel
    ) -> Double? {
        
        guard
            let truck = entry.truck_number,
            let currentMileage = entry.odometer_miles,
            let gallons = entry.gallons,
            gallons > 0
        else {
            return nil
        }
        
        let truckEntries =
        allFuelEntries
            .filter {
                $0.truck_number == truck &&
                $0.odometer_miles != nil
            }
            .sorted {
                ($0.odometer_miles ?? 0) <
                    ($1.odometer_miles ?? 0)
            }
        
        guard
            let currentIndex =
                truckEntries.firstIndex(
                    where: {
                        $0.id == entry.id
                    }
                ),
            currentIndex > 0
        else {
            return nil
        }
        
        guard
            let previousMileage =
                truckEntries[
                    currentIndex - 1
                ].odometer_miles
        else {
            return nil
        }
        
        let milesDriven =
        currentMileage -
        previousMileage
        
        guard
            milesDriven > 0,
            milesDriven < 5_000
        else {
            return nil
        }
        
        let calculatedMPG =
        milesDriven / gallons
        
        guard
            calculatedMPG > 0,
            calculatedMPG < 50
        else {
            return nil
        }
        
        return calculatedMPG
    }
}

private struct EditFuelEntryView: View {
    
    let entry: SupabaseFuel
    let onSaved: () -> Void
    
    @Environment(\.dismiss)
    private var dismiss
    
    @State private var driverName: String
    @State private var truckNumber: String
    @State private var odometerMiles: String
    @State private var gallons: String
    @State private var amount: String
    
    @State private var isSaving = false
    @State private var errorMessage = ""
    
    init(
        entry: SupabaseFuel,
        onSaved: @escaping () -> Void
    ) {
        
        self.entry = entry
        self.onSaved = onSaved
        
        _driverName =
        State(
            initialValue:
                entry.driver_name ?? ""
        )
        
        _truckNumber =
        State(
            initialValue:
                entry.truck_number ?? ""
        )
        
        _odometerMiles =
        State(
            initialValue:
                entry.odometer_miles.map {
                    String(
                        format: "%.0f",
                        $0
                    )
                }
            ?? ""
        )
        
        _gallons =
        State(
            initialValue:
                entry.gallons.map {
                    String(
                        format: "%.3f",
                        $0
                    )
                }
            ?? ""
        )
        
        _amount =
        State(
            initialValue:
                entry.amount.map {
                    String(
                        format: "%.2f",
                        $0
                    )
                }
            ?? ""
        )
    }
    
    var body: some View {
        
        Form {
            
            Section("Driver / Truck") {
                
                TextField(
                    "Driver",
                    text: $driverName
                )
                
                TextField(
                    "Truck",
                    text: $truckNumber
                )
            }
            
            Section("Fuel Details") {
                
                TextField(
                    "Odometer Mileage",
                    text: $odometerMiles
                )
                .keyboardType(.numberPad)
                
                TextField(
                    "Gallons",
                    text: $gallons
                )
                .keyboardType(.decimalPad)
                
                TextField(
                    "Total Paid",
                    text: $amount
                )
                .keyboardType(.decimalPad)
            }
            
            if
                let gallonsValue =
                    Double(gallons),
                gallonsValue > 0,
                let amountValue =
                    Double(amount) {
                
                Section("Calculated") {
                    
                    Text(
                        "Price/Gallon: $\(amountValue / gallonsValue, specifier: "%.3f")"
                    )
                }
            }
            
            if !errorMessage.isEmpty {
                
                Section {
                    
                    Text(errorMessage)
                        .foregroundStyle(.red)
                }
            }
            
            Section {
                
                Button {
                    
                    Task {
                        await saveChanges()
                    }
                    
                } label: {
                    
                    if isSaving {
                        
                        ProgressView()
                        
                    } else {
                        
                        Text("Save Changes")
                            .frame(
                                maxWidth:
                                        .infinity
                            )
                    }
                }
                .disabled(isSaving)
            }
        }
        .navigationTitle(
            "Edit Fuel"
        )
    }
    
    @MainActor
    private func saveChanges() async {
        
        guard
            let amountValue =
                Double(amount),
            amountValue > 0
        else {
            
            errorMessage =
            "Enter a valid fuel amount."
            
            return
        }
        
        let mileageValue =
        Double(odometerMiles)
        
        let gallonsValue =
        Double(gallons)
        
        isSaving = true
        errorMessage = ""
        
        let saved =
        await FuelSupabaseManager.shared
            .updateFuel(
                id:
                    entry.id,
                driverName:
                    driverName,
                truckNumber:
                    truckNumber,
                odometerMiles:
                    mileageValue,
                gallons:
                    gallonsValue,
                amount:
                    amountValue
            )
        
        isSaving = false
        
        guard saved else {
            
            errorMessage =
            "Unable to update fuel entry."
            
            return
        }
        
        onSaved()
        dismiss()
    }
}
