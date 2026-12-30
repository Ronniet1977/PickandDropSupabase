//
//  ReportsView.swift
//  PickandDrop
//
//  Created by Ronald Thayer Jr on 5/7/26.
//

import SwiftUI
import SwiftData
import QuickLook

struct ReportsView: View {

    @State private var settings: SupabaseCompanySettings?
    @State private var weeklyInvoiceURL: URL?
    @State private var selectedInvoiceWeek = Date()
    @State private var showCloseWeekAlert = false
    @State private var retryArchivedPhotos = false
    @State private var showInvoiceRates = false
    @State private var showInvoiceDropoffPicker = false
    @State private var invoiceIsArchived = false
    @State private var invoiceDropoffs: [String] = []
    @State private var isExportingTickets = false
    @State private var isExportingFuel = false
    @State private var isClosingWeek = false
    @State private var showExportResult = false
    @State private var exportResultMessage = ""
    
    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.08, green: 0.11, blue: 0.18),
                        Color(red: 0.15, green: 0.22, blue: 0.35),
                        Color.black.opacity(0.95)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 22) {

                        headerCard

                        DatePicker(
                            "Invoice Week",
                            selection: $selectedInvoiceWeek,
                            displayedComponents: .date
                        )
                        .padding()
                        .background(.ultraThinMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .foregroundStyle(.white)
                        
                        Button {
                            Task { await selectInvoiceDropoff(archived: false) }
                        } label: {
                            reportCard(
                                title: "Weekly Invoice",
                                subtitle: "Generate weekly invoice PDF",
                                icon: "doc.richtext.fill",
                                color: .blue
                            )
                        }
                        
                        Button {
                            Task { await selectInvoiceDropoff(archived: true) }
                        } label: {
                            reportCard(
                                title: "Archived Weekly Invoice",
                                subtitle: "Generate invoice from archived loads",
                                icon: "archivebox.fill",
                                color: .purple
                            )
                        }
                        
                        Button {
                            showInvoiceRates = true
                        } label: {
                            reportCard(
                                title: "Invoice Rates",
                                subtitle: "Update rate & fuel surcharge",
                                icon: "dollarsign.circle.fill",
                                color: .green
                            )
                        }
                        
                        Button {

                            Task {
                                isExportingTickets = true

                                defer {
                                    isExportingTickets = false
                                }

                                do {
                                    try await SupabaseRESTManager.shared
                                        .verifyAdminAccess()

                                    let loads = try await LoadSupabaseManager.shared
                                        .fetchLoadsForPhotoExport()

                                    let result = await TicketPhotoArchiveManager.shared
                                        .saveAllTicketsToPhotos(loads: loads)

                                    exportResultMessage = """
                                    Ticket Photo Export

                                    Photos found: \(result.total)
                                    Verified: \(result.verified)
                                    Failed: \(result.failed)

                                    Original cloud pictures retained.
                                    """

                                } catch {
                                    exportResultMessage = """
                                    Ticket export failed.

                                    \(error.localizedDescription)
                                    """
                                }

                                showExportResult = true
                            }

                        } label: {

                            reportCard(
                                title: isExportingTickets
                                    ? "Saving Ticket Photos..."
                                    : "Save Ticket Photos",
                                subtitle: "Export tickets to Apple Photos",
                                icon: "photo.on.rectangle.angled",
                                color: .cyan
                            )
                        }
                        .disabled(
                            isExportingTickets ||
                            isExportingFuel ||
                            isClosingWeek
                        )
                        
                        Button {

                            Task {
                                isExportingFuel = true

                                defer {
                                    isExportingFuel = false
                                }

                                do {
                                    try await SupabaseRESTManager.shared
                                        .verifyAdminAccess()

                                    let fuel = try await FuelSupabaseManager.shared
                                        .fetchFuelForPhotoExport()

                                    let result = await FuelReceiptManager.shared
                                        .saveAllReceiptsToPhotos(fuelEntries: fuel)

                                    exportResultMessage = """
                                    Fuel Receipt Export

                                    Receipts found: \(result.total)
                                    Verified: \(result.verified)
                                    Failed: \(result.failed)

                                    Original cloud pictures retained.
                                    """

                                } catch {
                                    exportResultMessage = """
                                    Fuel export failed.

                                    \(error.localizedDescription)
                                    """
                                }

                                showExportResult = true
                            }

                        } label: {

                            reportCard(
                                title: isExportingFuel
                                    ? "Saving Fuel Receipts..."
                                    : "Save Fuel Receipt Photos",
                                subtitle: "Export receipts to Apple Photos",
                                icon: "photo.on.rectangle",
                                color: .orange
                            )
                        }
                        .disabled(
                            isExportingTickets ||
                            isExportingFuel ||
                            isClosingWeek
                        )
                        
                        Button(role: .destructive) {
                            retryArchivedPhotos = false
                            showCloseWeekAlert = true
                        } label: {
                            reportCard(
                                title: isClosingWeek
                                    ? "Closing Week..."
                                    : "Close Week",
                                subtitle: isClosingWeek
                                    ? "Processing weekly records"
                                    : "Save photos, archive & reset week",
                                icon: "archivebox.fill",
                                color: .red
                            )
                        }
                        .disabled(
                            isExportingTickets ||
                            isExportingFuel ||
                            isClosingWeek
                        )
                        
                        Button("Retry Photo Cleanup") {
                            retryArchivedPhotos = true
                            showCloseWeekAlert = true
                        }
                        .disabled(isClosingWeek || isExportingTickets || isExportingFuel)

                        NavigationLink {
                            DailyTimeTicketView()
                        } label: {
                            reportCard(
                                title: "Daily Time Ticket",
                                subtitle: "Start, end, and total hours by day",
                                icon: "clock.badge.checkmark.fill",
                                color: .blue
                            )
                        }
                        
                        NavigationLink {
                            WeeklyDriverVerificationView()
                        } label: {
                            reportCard(
                                title: "Weekly Driver Verification",
                                subtitle: "Verify loads and billing totals by date range",
                                icon: "checklist.checked",
                                color: .blue
                            )
                        }

                        NavigationLink {
                            DailyDriverSummaryView()
                        } label: {
                            reportCard(
                                title: "Daily Driver Summary",
                                subtitle: "Driver loads and tons by day",
                                icon: "person.3.fill",
                                color: .green
                            )
                        }

                        NavigationLink {
                            CompletedLoadsReportView()
                        } label: {
                            reportCard(
                                title: "Completed Loads",
                                subtitle: "Delivered Supabase loads",
                                icon: "checkmark.circle.fill",
                                color: .orange
                            )
                        }

                        NavigationLink {
                            FuelReportsView()
                        } label: {
                            reportCard(
                                title: "Fuel Reports",
                                subtitle: "Fuel totals from Supabase",
                                icon: "fuelpump.fill",
                                color: .red
                            )
                        }
                    }
                    .padding()
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .alert(retryArchivedPhotos ? "Retry Photo Cleanup?" : "Close Week?", isPresented: $showCloseWeekAlert) {
                Button("Cancel", role: .cancel) { }
                
                Button(retryArchivedPhotos ? "Retry Cleanup" : "Close Week", role: .destructive) {
                    Task {
                        await closeWeek(recoveryOnly: retryArchivedPhotos)
                    }
                }
            } message: {
                Text(
                    retryArchivedPhotos
                    ? "Verify archived photos and permanently remove eligible cloud copies. Active loads and fuel will not be archived."
                    : "This will archive completed loads and fuel records " +
                    "in Supabase and reset the active weekly totals. " +
                    "Archived records remain available in Reports. " +
                    "After Photos verification, eligible cloud tickets and receipts " +
                    "will be permanently deleted, including pending archived pictures. " +
                    "Pump photos are excluded."
                )
            }
            .alert(
                invoiceIsArchived
                    ? "Archived Invoice"
                    : "Weekly Invoice",
                isPresented: $showInvoiceDropoffPicker
            ) {

                ForEach(invoiceDropoffs, id: \.self) { dropoff in

                    Button(dropoff) {
                        Task {
                            await generateInvoice(
                                dropoff: dropoff,
                                archived: invoiceIsArchived
                            )
                        }
                    }
                }

                Button("Cancel", role: .cancel) { }

            } message: {

                if invoiceDropoffs.isEmpty {
                    Text("No dropoffs found for this week.")
                } else {
                    Text("Choose a dropoff.")
                }
            }
            .onAppear {
                Task {
                    let loadedSettings =
                        await CompanySupabaseManager.shared.fetchCompanySettings()

                    await MainActor.run {
                        settings = loadedSettings
                    }
                }
            }
            .sheet(isPresented: $showInvoiceRates) {
                if let settings {
                    NavigationStack {
                        EditCompanyInfoView(
                            settings: settings,
                            onSaved: {
                                Task {
                                    let loadedSettings =
                                    await CompanySupabaseManager.shared.fetchCompanySettings()
                                    
                                    await MainActor.run {
                                        self.settings = loadedSettings
                                    }
                                }
                            }
                        )
                    }
                }
            }
            .alert(
                "Reports and Photo Results",
                isPresented: $showExportResult
            ) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(exportResultMessage)
            }
            .quickLookPreview($weeklyInvoiceURL)
        }
    }

    var headerCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Reports")
                .font(.system(size: 38, weight: .bold))
                .foregroundStyle(.white)

            Text(settings?.trucking_company_name ?? "Trucking Company")
                .font(.headline)
                .foregroundStyle(.blue)

            Text("All Routes")
            .font(.caption)
            .foregroundStyle(.white.opacity(0.7))

            Text("Supabase Reports")
                .foregroundStyle(.white.opacity(0.7))

            Divider()

            HStack {
                reportStat(title: "Source", value: "Live")
                Spacer()
                reportStat(title: "Files", value: "0")
                Spacer()
                reportStat(title: "CSV Legacy", value: "Off")
            }
        }
        .padding(24)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 30))
    }

    func reportCard(
        title: String,
        subtitle: String,
        icon: String,
        color: Color
    ) -> some View {
        HStack(spacing: 16) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(color)
                .frame(width: 44, height: 44)
                .background(color.opacity(0.18))
                .clipShape(RoundedRectangle(cornerRadius: 14))

            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.white)

                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
            }

            Spacer()

            Image(systemName: "chevron.right")
                .foregroundStyle(.white.opacity(0.4))
        }
        .padding()
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 22))
    }

    func reportStat(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))

            Text(value)
                .font(.title3.bold())
                .foregroundStyle(.white)
        }
    }
    
    @MainActor
    private func selectInvoiceDropoff(archived: Bool) async {
        do {
            let loads = try await LoadSupabaseManager.shared.invoiceLoads()
            invoiceDropoffs = availableInvoiceDropoffs(from: loads, archived: archived)
            invoiceIsArchived = archived
            showInvoiceDropoffPicker = true
        } catch {
            exportResultMessage = "Could not load invoice locations. \(error.localizedDescription)"
            showExportResult = true
        }
    }

    func availableInvoiceDropoffs(
        from loads: [SupabaseLoad],
        archived: Bool
    ) -> [String] {

        var calendar = Calendar.current
        calendar.firstWeekday = 2   // Monday

        guard let weekInterval =
            calendar.dateInterval(
                of: .weekOfYear,
                for: selectedInvoiceWeek
            )
        else {
            return []
        }

        let names =
            loads.compactMap { load -> String? in

                guard load.is_archived == archived else {
                    return nil
                }

                guard
                    (load.status ?? "")
                        .lowercased() == "delivered"
                else {
                    return nil
                }

                let dateText =
                    load.delivered_at
                    ?? load.picked_up_at
                    ?? load.created_at
                    ?? ""

                let formatter =
                    ISO8601DateFormatter()

                formatter.formatOptions = [
                    .withInternetDateTime,
                    .withFractionalSeconds
                ]

                let date =
                    formatter.date(from: dateText)
                    ?? ISO8601DateFormatter()
                        .date(from: dateText)

                guard
                    let date,
                    weekInterval.contains(date)
                else {
                    return nil
                }

                let dropoff =
                    load.dropoff_location?
                        .trimmingCharacters(
                            in: .whitespacesAndNewlines
                        ) ?? ""

                return dropoff.isEmpty
                    ? nil
                    : dropoff
            }

        return Array(Set(names))
            .sorted {
                $0.localizedCaseInsensitiveCompare($1)
                    == .orderedAscending
            }
    }
    
    func generateInvoice(
        dropoff: String,
        archived: Bool
    ) async {
        
        guard let settings else {
            return
        }
        
        let loads: [SupabaseLoad]
        let shifts: [SupabaseShift]
        do {
            let login = SupabaseAuthManager.shared.loginID
            async let loadedLoads = LoadSupabaseManager.shared.invoiceLoads()
            async let loadedShifts = ShiftSupabaseManager.shared.invoiceShifts()
            (loads, shifts) = try await (loadedLoads, loadedShifts)
            try SupabaseAuthManager.shared.requireLogin(login)
        } catch {
            exportResultMessage = "Invoice canceled. Could not load all records. \(error.localizedDescription)"
            showExportResult = true
            return
        }

        let url =
        WeeklyInvoiceGenerator.createWeeklyInvoicePDF(
            settings: settings,
            weekDate: selectedInvoiceWeek,
            loads: loads,
            shifts: shifts,
            dropoffLocation: dropoff,
            archived: archived
        )
        
        await MainActor.run {
            weeklyInvoiceURL = url
        }
    }
    
    @MainActor
    func displayExportResult(
        title: String,
        result: PhotoExportResult
    ) {

        var message = """
        \(title)

        Total: \(result.total)
        Verified: \(result.verified)
        Failed: \(result.failed)
        """

        if !result.isSuccessful {

            message += "\n\n⚠️ Export incomplete."

            for failure in result.failures.prefix(3) {
                message += "\n\(failure)"
            }

        } else if result.total == 0 {

            message += "\n\nNo photos found."

        } else {

            message += "\n\n✅ All photos verified."
        }

        message += "\n\nOriginal Supabase photos retained."

        exportResultMessage = message
        showExportResult = true
    }
    
    @MainActor
    func closeWeek(recoveryOnly: Bool) async {

        guard !isClosingWeek,
              !isExportingTickets,
              !isExportingFuel
        else {
            return
        }

        isClosingWeek = true

        defer {
            isClosingWeek = false
        }

        exportResultMessage = await CloseWeekService.close(recoveryOnly: recoveryOnly)
        showExportResult = true
    }
}
