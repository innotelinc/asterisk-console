import SwiftUI

struct StaffTabs: View {
    var body: some View {
        TabView {
            StaffOverviewView()
                .tabItem { Label("Overview", systemImage: "square.grid.2x2.fill") }
            SoftphoneTabView()
                .tabItem { Label("Dial", systemImage: "phone.fill") }
            StaffLinesView()
                .tabItem { Label("Lines", systemImage: "phone.connection.fill") }
            StaffCallsView()
                .tabItem { Label("Calls", systemImage: "clock.arrow.circlepath") }
            StaffMoreView()
                .tabItem { Label("More", systemImage: "ellipsis.circle.fill") }
        }
    }
}

// MARK: - Overview

struct StaffOverviewView: View {
    @EnvironmentObject private var app: AppState
    @State private var status: J = [:]
    @State private var stats: J = [:]
    @State private var crm: J = [:]
    @State private var health: J = [:]
    @State private var loading = true
    @State private var error = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if loading && status.isEmpty {
                        LoadingView()
                    } else if !error.isEmpty && status.isEmpty {
                        ErrorBox(message: error) {
                            Task { await load() }
                        }
                    } else {
                        overviewHeader
                        statsGrid
                        switchCard
                        healthCard
                        directoryCard
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 28)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Overview")
            .refreshable { await load() }
            .task { if status.isEmpty { await load() } }
        }
    }

    @ViewBuilder
    private var overviewHeader: some View {
        TCard {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Signed in as")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(app.displayName)
                        .font(.title3.bold())
                    Text(app.email)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Pill(text: titleCase(app.role.isEmpty ? "staff" : app.role), color: Brand.violet)
            }
            HStack(spacing: 8) {
                Pill(text: app.canWrite ? "Operator access" : "Read only", color: app.canWrite ? Brand.mint : Brand.amber)
            }
        }
    }

    @ViewBuilder
    private var statsGrid: some View {
        let counts = status.o("counts")
        let last24 = stats.o("last24h")
        let currency = crm.s("currency", "USD")
        let total = last24.i("total")
        let answered = last24.i("answered")
        let rate = total > 0 ? "\(answered * 100 / total)%" : "—"
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            StatTile(
                title: "Calls · 24h",
                value: compactNumber(total),
                foot: "\(answered) answered · \(last24.i("missed")) missed",
                tint: Brand.accent
            )
            StatTile(
                title: "Answer rate",
                value: rate,
                foot: "Avg talk \(durationText(last24.i("avgTalk")))",
                tint: Brand.mint
            )
            StatTile(
                title: "Extensions",
                value: "\(counts.i("extensions"))",
                foot: "\(counts.i("trunks")) trunks · \(counts.i("ivr")) IVRs",
                tint: Brand.teal
            )
            StatTile(
                title: "Customers",
                value: "\(crm.i("customers"))",
                foot: "\(crm.i("activeSubscriptions")) active plans",
                tint: Brand.violet
            )
            StatTile(
                title: "MRR",
                value: money(crm.i("mrrCents"), currency),
                foot: "\(crm.i("newThisMonth")) new this month",
                tint: Brand.mint
            )
            StatTile(
                title: "Outstanding",
                value: money(crm.i("outstandingCents"), currency),
                foot: "\(money(crm.i("overdueCents"), currency)) overdue",
                tint: Brand.amber
            )
            StatTile(
                title: "Open tickets",
                value: "\(crm.i("openTickets"))",
                foot: "\(crm.i("urgentTickets")) urgent · \(crm.i("unassignedTickets")) unassigned",
                tint: Brand.rose
            )
            StatTile(
                title: "Pending listings",
                value: "\(counts.i("pending"))",
                foot: "Directory queue",
                tint: Brand.accent
            )
        }
    }

    @ViewBuilder
    private var switchCard: some View {
        let telephony = status.o("telephony")
        let connected = telephony.b("connected")
        let simulated = telephony.b("simulated")
        let label = connected ? "Connected" : (simulated ? "Simulated" : "Offline")
        let detail = telephony.s("error").isEmpty ? telephony.s("detail") : telephony.s("error")
        let channels = telephony.a("activeChannels")
        TCard {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Switch")
                        .font(.headline)
                    Text("Asterisk over \(telephony.s("transport", "AMI"))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Pill(text: label, color: connected ? Brand.mint : (simulated ? Brand.amber : Brand.rose))
            }
            if !detail.isEmpty {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !channels.isEmpty {
                Divider()
                Text("Active channels")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(channels.indices, id: \.self) { index in
                    let channel = channels[index]
                    HStack(spacing: 8) {
                        Text(channel.s("from"))
                            .font(.caption.monospacedDigit())
                        Image(systemName: "arrow.right")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(channel.s("to"))
                            .font(.caption.monospacedDigit())
                        Spacer()
                        Text(durationText(channel.i("seconds")))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var healthCard: some View {
        let healthStatus = health.s("status", "unknown")
        let counts = health.o("counts")
        let runtime = health.o("runtime")
        TCard {
            HStack {
                Text("Health")
                    .font(.headline)
                Spacer()
                Pill(text: titleCase(healthStatus), color: statusColor(healthStatus))
            }
            HStack(spacing: 12) {
                Label("\(counts.i("up")) up", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Brand.mint)
                Label("\(counts.i("degraded")) degraded", systemImage: "exclamationmark.circle.fill")
                    .foregroundStyle(Brand.amber)
                Label("\(counts.i("down")) down", systemImage: "xmark.circle.fill")
                    .foregroundStyle(Brand.rose)
            }
            .font(.caption)
            if runtime.has("memoryMb") {
                InfoRow(label: "Memory", value: "\(runtime.i("memoryMb")) MB")
            }
            if runtime.has("dbLatencyMs") {
                InfoRow(label: "Database", value: "\(runtime.i("dbLatencyMs")) ms")
            }
            if runtime.has("node") {
                InfoRow(label: "Node", value: runtime.s("node"))
            }
            if runtime.has("uptime") {
                InfoRow(label: "Uptime", value: durationText(runtime.i("uptime")))
            }
        }
    }

    @ViewBuilder
    private var directoryCard: some View {
        let directory = status.o("directory")
        if directory.has("numbers") || directory.has("listings") {
            TCard {
                HStack {
                    Text("Number registry")
                        .font(.headline)
                    Spacer()
                    Text(directory.s("updatedAt").isEmpty ? "" : agoText(directory.s("updatedAt")))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                InfoRow(label: "Numbers", value: "\(directory.i("numbers"))")
                InfoRow(label: "Countries", value: "\(directory.i("countries"))")
                InfoRow(label: "Listings", value: "\(directory.i("listings"))")
            }
        }
    }

    @MainActor
    private func load() async {
        error = ""
        do {
            status = dict(try await TelnoAPI.shared.get("/system/status"))
            stats = dict(try await TelnoAPI.shared.get("/calls/stats"))
            crm = dict(try await TelnoAPI.shared.get("/crm/overview"))
        } catch {
            self.error = apiMessage(error)
        }
        if let payload = try? await TelnoAPI.shared.get("/health/summary") {
            health = dict(payload)
        }
        loading = false
    }
}

// MARK: - Lines

struct StaffLinesView: View {
    @EnvironmentObject private var app: AppState
    @State private var tab = 0
    @State private var extensions: [J] = []
    @State private var numbers: [J] = []
    @State private var trunks: [J] = []
    @State private var query = ""
    @State private var loading = true
    @State private var error = ""
    @State private var notice = ""
    @State private var noticeIsError = false
    @State private var busyId = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("View", selection: $tab) {
                    Text("Extensions").tag(0)
                    Text("Numbers").tag(1)
                    Text("Trunks").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if !notice.isEmpty {
                    if noticeIsError {
                        ErrorBanner(message: notice)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 8)
                    } else {
                        NoticeBanner(message: notice)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 8)
                    }
                }

                if loading && extensions.isEmpty && numbers.isEmpty && trunks.isEmpty {
                    Spacer()
                    LoadingView()
                    Spacer()
                } else if !error.isEmpty && extensions.isEmpty && numbers.isEmpty && trunks.isEmpty {
                    ScrollView {
                        ErrorBox(message: error) {
                            Task { await load() }
                        }
                        .padding(16)
                    }
                } else {
                    listContent
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Lines")
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search lines")
            .refreshable { await load() }
            .task { if extensions.isEmpty && numbers.isEmpty { await load() } }
        }
    }

    private var filteredExtensions: [J] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if term.isEmpty { return extensions }
        return extensions.filter { row in
            [row.s("extension"), row.s("displayName"), row.s("number"), row.s("accountEmail"), row.s("accountName")]
                .joined(separator: " ")
                .lowercased()
                .contains(term)
        }
    }

    private var filteredNumbers: [J] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if term.isEmpty { return numbers }
        return numbers.filter { row in
            [row.s("display"), row.s("e164"), row.s("name"), row.s("city"), row.s("carrier"), row.s("extension"), row.s("status")]
                .joined(separator: " ")
                .lowercased()
                .contains(term)
        }
    }

    private var filteredTrunks: [J] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if term.isEmpty { return trunks }
        return trunks.filter { row in
            [row.s("name"), row.s("provider"), row.s("host"), row.s("username")]
                .joined(separator: " ")
                .lowercased()
                .contains(term)
        }
    }

    @ViewBuilder
    private var listContent: some View {
        if tab == 0 {
            let rows = filteredExtensions
            if rows.isEmpty {
                ScrollView {
                    EmptyState(icon: "phone", title: "No extensions", message: "Extensions on the switch will appear here.")
                        .padding(16)
                }
            } else {
                List {
                    ForEach(rows.indices, id: \.self) { index in
                        let row = rows[index]
                        ExtensionRow(row: row, canWrite: app.canWrite, busyId: busyId) { field, value in
                            Task { await patchExtension(row, field: field, value: value) }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        } else if tab == 1 {
            let rows = filteredNumbers
            if rows.isEmpty {
                ScrollView {
                    EmptyState(icon: "number", title: "No numbers", message: "Numbers in the registry will appear here.")
                        .padding(16)
                }
            } else {
                List {
                    ForEach(rows.indices, id: \.self) { index in
                        NumberRow(row: rows[index])
                    }
                }
                .listStyle(.insetGrouped)
            }
        } else {
            let rows = filteredTrunks
            if rows.isEmpty {
                ScrollView {
                    EmptyState(icon: "network", title: "No trunks", message: "Carrier trunks will appear here.")
                        .padding(16)
                }
            } else {
                List {
                    ForEach(rows.indices, id: \.self) { index in
                        TrunkRow(row: rows[index])
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
    }

    @MainActor
    private func load() async {
        error = ""
        do {
            extensions = list(try await TelnoAPI.shared.get("/extensions"))
            numbers = list(try await TelnoAPI.shared.get("/numbers", query: ["limit": "100"]))
            trunks = list(try await TelnoAPI.shared.get("/trunks"))
        } catch {
            self.error = apiMessage(error)
        }
        loading = false
    }

    @MainActor
    private func patchExtension(_ row: J, field: String, value: Bool) async {
        busyId = "\(field)-\(row.s("id"))"
        notice = ""
        noticeIsError = false
        do {
            _ = try await TelnoAPI.shared.patch("/extensions/\(row.s("id"))", [field: value])
            await load()
        } catch {
            notice = apiMessage(error)
            noticeIsError = true
        }
        busyId = ""
    }
}

struct ExtensionRow: View {
    let row: J
    let canWrite: Bool
    let busyId: String
    let onToggle: (String, Bool) -> Void

    var body: some View {
        let id = row.s("id")
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Text(row.s("extension", "—"))
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(Brand.accent)
                    .frame(minWidth: 50)
                    .padding(.vertical, 6)
                    .background(Brand.accent.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.s("displayName").isEmpty ? "Extension \(row.s("extension"))" : row.s("displayName"))
                        .font(.subheadline.weight(.semibold))
                    Text(row.s("number").isEmpty ? (row.s("e164").isEmpty ? "No number" : row.s("e164")) : row.s("number"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !row.s("accountEmail").isEmpty {
                        Text(row.s("accountEmail"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                Pill(text: row.b("enabled") ? "On" : "Off", color: row.b("enabled") ? Brand.mint : Color.gray)
            }
            if canWrite {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ActionChip(title: "Enabled", isOn: row.b("enabled"), busy: busyId == "enabled-\(id)") {
                            onToggle("enabled", !row.b("enabled"))
                        }
                        ActionChip(title: "Voicemail", isOn: row.b("voicemail"), busy: busyId == "voicemail-\(id)") {
                            onToggle("voicemail", !row.b("voicemail"))
                        }
                        ActionChip(title: "DND", isOn: row.b("dnd"), busy: busyId == "dnd-\(id)") {
                            onToggle("dnd", !row.b("dnd"))
                        }
                        if row.b("scif") { Pill(text: "SCIF", color: Brand.violet) }
                    }
                }
            } else {
                HStack(spacing: 8) {
                    if row.b("voicemail") { Pill(text: "Voicemail", color: Brand.accent) }
                    if row.b("dnd") { Pill(text: "DND", color: Brand.amber) }
                    if row.b("scif") { Pill(text: "SCIF", color: Brand.violet) }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

struct NumberRow: View {
    let row: J

    var body: some View {
        let name = row.s("name")
        let city = row.s("city")
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.s("display").isEmpty ? row.s("e164") : row.s("display"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Pill(text: titleCase(row.s("status", "active")), color: statusColor(row.s("status")))
            }
            if !name.isEmpty || !city.isEmpty {
                Text([name, city].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                if !row.s("extension").isEmpty { Pill(text: "Ext \(row.s("extension"))", color: Brand.accent) }
                if !row.s("lineType").isEmpty { Pill(text: titleCase(row.s("lineType")), color: Brand.teal) }
                if row.s("faxMode") == "fax" || row.s("faxMode") == "auto" {
                    Pill(text: "Fax", color: Brand.violet)
                }
                if row.b("inUse") { Pill(text: "Agent", color: Brand.mint) }
            }
            if !row.s("carrier").isEmpty {
                Text(row.s("carrier"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

struct TrunkRow: View {
    let row: J

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(row.s("name").isEmpty ? "Trunk" : row.s("name"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Pill(text: row.b("enabled") ? "Enabled" : "Off", color: row.b("enabled") ? Brand.mint : Color.gray)
            }
            Text("\(row.s("provider", "SIP")) · \(row.s("host", "—"))")
                .font(.caption)
                .foregroundStyle(.secondary)
            if !row.s("context").isEmpty {
                Text("Context \(row.s("context"))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Staff calls

struct StaffCallsView: View {
    @State private var calls: [J] = []
    @State private var total = 0
    @State private var active = 0
    @State private var query = ""
    @State private var loading = true
    @State private var error = ""

    var body: some View {
        NavigationStack {
            Group {
                if loading && calls.isEmpty {
                    LoadingView()
                } else if !error.isEmpty && calls.isEmpty {
                    ScrollView {
                        ErrorBox(message: error) {
                            Task { await load() }
                        }
                        .padding(16)
                    }
                    .background(Color(.systemGroupedBackground))
                } else if calls.isEmpty {
                    ScrollView {
                        EmptyState(icon: "clock", title: "No calls", message: "Calls through the switch will appear here.")
                            .padding(16)
                    }
                    .background(Color(.systemGroupedBackground))
                } else {
                    List {
                        Section {
                            ForEach(filtered.indices, id: \.self) { index in
                                CallRow(call: filtered[index], showTrunk: true)
                            }
                        } header: {
                            Text("\(total) calls · \(active) active now")
                        }
                    }
                    .listStyle(.insetGrouped)
                    .refreshable { await load() }
                }
            }
            .navigationTitle("Calls")
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search number or extension")
            .task { if calls.isEmpty { await load() } }
        }
    }

    private var filtered: [J] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if term.isEmpty { return calls }
        return calls.filter { row in
            [row.s("from"), row.s("to"), row.s("extension"), row.s("trunk"), row.s("disposition")]
                .joined(separator: " ")
                .lowercased()
                .contains(term)
        }
    }

    @MainActor
    private func load() async {
        error = ""
        do {
            let payload = dict(try await TelnoAPI.shared.get("/calls", query: ["limit": "60"]))
            calls = payload.a("items")
            total = payload.i("total", calls.count)
            active = payload.i("active")
        } catch {
            self.error = apiMessage(error)
        }
        loading = false
    }
}

// MARK: - Customers

struct StaffCustomersView: View {
    var body: some View {
        NavigationStack {
            StaffCustomersScreen()
                .navigationTitle("Customers")
        }
    }
}

struct StaffCustomersScreen: View {
    @State private var overview: J = [:]
    @State private var customers: [J] = []
    @State private var query = ""
    @State private var loading = true
    @State private var error = ""

    var body: some View {
        Group {
                if loading && customers.isEmpty {
                    LoadingView()
                } else if !error.isEmpty && customers.isEmpty {
                    ScrollView {
                        ErrorBox(message: error) {
                            Task { await load() }
                        }
                        .padding(16)
                    }
                    .background(Color(.systemGroupedBackground))
                } else {
                    List {
                        Section("Overview") {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                                StatTile(
                                    title: "Customers",
                                    value: "\(overview.i("customers"))",
                                    foot: "\(overview.i("activeSubscriptions")) active plans",
                                    tint: Brand.violet
                                )
                                StatTile(
                                    title: "MRR",
                                    value: money(overview.i("mrrCents"), overview.s("currency", "USD")),
                                    foot: "\(overview.i("newThisMonth")) new this month",
                                    tint: Brand.mint
                                )
                                StatTile(
                                    title: "Outstanding",
                                    value: money(overview.i("outstandingCents"), overview.s("currency", "USD")),
                                    foot: "\(money(overview.i("overdueCents"), overview.s("currency", "USD"))) overdue",
                                    tint: Brand.amber
                                )
                                StatTile(
                                    title: "Open tickets",
                                    value: "\(overview.i("openTickets"))",
                                    foot: "\(overview.i("urgentTickets")) urgent",
                                    tint: Brand.rose
                                )
                            }
                            .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                            .listRowBackground(Color.clear)
                        }
                        Section("Customers") {
                            if filtered.isEmpty {
                                EmptyState(icon: "person.2", title: "No customers", message: "No customer matches this search.")
                            } else {
                                ForEach(filtered.indices, id: \.self) { index in
                                    let customer = filtered[index]
                                    NavigationLink {
                                        CustomerDetailView(id: customer.s("id"))
                                    } label: {
                                        CustomerRow(customer: customer)
                                    }
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .refreshable { await load() }
                }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search name, email or company")
        .task { if customers.isEmpty { await load() } }
    }

    private var filtered: [J] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if term.isEmpty { return customers }
        return customers.filter { row in
            let plan = row.o("plan")
            return [row.s("name"), row.s("email"), row.s("company"), row.s("phone"), plan.s("name")]
                .joined(separator: " ")
                .lowercased()
                .contains(term)
        }
    }

    @MainActor
    private func load() async {
        error = ""
        do {
            overview = dict(try await TelnoAPI.shared.get("/crm/overview"))
            let payload = dict(try await TelnoAPI.shared.get("/crm/customers", query: ["limit": "50"]))
            customers = payload.a("items")
        } catch {
            self.error = apiMessage(error)
        }
        loading = false
    }
}

struct CustomerRow: View {
    let customer: J

    var body: some View {
        let plan = customer.o("plan")
        let planName = plan.s("name")
        let name = customer.s("name")
        let email = customer.s("email")
        let currency = plan.s("currency", "USD")
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(name.isEmpty ? email : name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 6)
                if customer.i("overdueCents") > 0 {
                    Pill(text: money(customer.i("overdueCents"), currency), color: Brand.rose)
                } else if customer.i("balanceCents") > 0 {
                    Pill(text: money(customer.i("balanceCents"), currency), color: Brand.amber)
                }
            }
            if !name.isEmpty {
                Text(email)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            HStack(spacing: 6) {
                if !planName.isEmpty {
                    Pill(text: planName, color: Brand.accent)
                } else {
                    Pill(text: "No plan", color: Color.gray)
                }
                if customer.i("openTickets") > 0 {
                    Pill(text: "\(customer.i("openTickets")) tickets", color: Brand.amber)
                }
                Text("\(customer.i("numbers")) numbers · \(customer.i("lines")) lines")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

struct CustomerDetailView: View {
    let id: String
    @State private var detail: J = [:]
    @State private var loading = true
    @State private var error = ""

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if loading && detail.isEmpty {
                    LoadingView()
                } else if !error.isEmpty && detail.isEmpty {
                    ErrorBox(message: error) {
                        Task { await load() }
                    }
                } else {
                    content
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 28)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { if detail.isEmpty { await load() } }
    }

    private var title: String {
        let customer = detail.o("customer")
        let name = customer.s("name")
        if !name.isEmpty { return name }
        let email = customer.s("email")
        return email.isEmpty ? "Customer" : email
    }

    @ViewBuilder
    private var content: some View {
        let customer = detail.o("customer")
        let subscription = detail.o("subscription")
        let billing = detail.o("billing")
        let profile = detail.o("profile")
        let plan = customer.o("plan")
        let name = customer.s("name")
        let email = customer.s("email")
        let currency = billing.s("currency", plan.s("currency", "USD"))

        TCard {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(name.isEmpty ? email : name)
                        .font(.title3.bold())
                    if !name.isEmpty {
                        Text(email)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    let company = customer.s("company")
                    if !company.isEmpty {
                        Text(company)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    let phone = customer.s("phone")
                    if !phone.isEmpty {
                        Text(phone)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 6) {
                    Pill(text: titleCase(customer.s("kind", "customer")), color: Brand.violet)
                    if customer.has("suspendedAt"), !customer.s("suspendedAt").isEmpty {
                        Pill(text: "Suspended", color: Brand.rose)
                    }
                }
            }
            Divider()
            InfoRow(label: "Balance", value: money(billing.i("balanceCents", customer.i("balanceCents")), currency))
            InfoRow(label: "Overdue", value: money(billing.i("overdueCents", customer.i("overdueCents")), currency))
            InfoRow(label: "Collected", value: money(billing.i("collectedCents"), currency))
            InfoRow(label: "Numbers", value: "\(customer.i("numbers")) · \(customer.i("lines")) lines")
            if customer.has("lastCallAt"), !customer.s("lastCallAt").isEmpty {
                InfoRow(label: "Last call", value: agoText(customer.s("lastCallAt")))
            }
        }

        if !subscription.isEmpty {
            SectionTitle(text: "Plan")
            TCard {
                InfoRow(label: "Plan", value: subscription.s("planName"))
                InfoRow(label: "Status", value: titleCase(subscription.s("status", "")))
                InfoRow(
                    label: "Price",
                    value: "\(money(subscription.i("priceCents"), subscription.s("currency", currency)))/\(subscription.s("interval", "month"))"
                )
                InfoRow(label: "Renews", value: dayText(subscription.s("currentPeriodEnd")))
            }
        }

        let extensions = detail.a("extensions")
        let lines = detail.a("lines")
        if !extensions.isEmpty || !lines.isEmpty {
            SectionTitle(text: "Lines")
            TCard {
                ForEach(extensions.indices, id: \.self) { index in
                    let line = extensions[index]
                    if index > 0 { Divider() }
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.s("displayName").isEmpty ? "Extension \(line.s("extension"))" : line.s("displayName"))
                                .font(.subheadline.weight(.semibold))
                            Text("Ext \(line.s("extension"))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        HStack(spacing: 4) {
                            if line.b("voicemail") { Pill(text: "VM", color: Brand.accent) }
                            if line.b("scif") { Pill(text: "SCIF", color: Brand.violet) }
                            Pill(text: line.b("enabled") ? "On" : "Off", color: line.b("enabled") ? Brand.mint : Color.gray)
                        }
                    }
                }
                if !extensions.isEmpty && !lines.isEmpty { Divider() }
                ForEach(lines.indices, id: \.self) { index in
                    let line = lines[index]
                    if index > 0 { Divider() }
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.s("number").isEmpty ? line.s("e164") : line.s("number"))
                                .font(.subheadline.weight(.semibold))
                            Text(line.s("displayName").isEmpty ? "No line name" : line.s("displayName"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Pill(text: titleCase(line.s("status", "active")), color: statusColor(line.s("status")))
                    }
                }
            }
        }

        let invoices = billing.a("invoices")
        if !invoices.isEmpty {
            SectionTitle(text: "Invoices")
            TCard {
                ForEach(invoices.indices, id: \.self) { index in
                    let invoice = invoices[index]
                    if index > 0 { Divider() }
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(invoice.s("number").isEmpty ? "Invoice" : invoice.s("number"))
                                .font(.subheadline.weight(.semibold))
                            Text(invoice.s("dueAt").isEmpty ? dayText(invoice.s("issuedAt")) : "Due \(dayText(invoice.s("dueAt")))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(money(invoice.i("amountCents"), invoice.s("currency", currency)))
                                .font(.subheadline.weight(.semibold))
                            Pill(text: titleCase(invoice.s("status", "open")), color: statusColor(invoice.s("status")))
                        }
                    }
                }
            }
        }

        let tickets = detail.a("tickets")
        if !tickets.isEmpty {
            SectionTitle(text: "Tickets")
            TCard {
                ForEach(tickets.indices, id: \.self) { index in
                    let ticket = tickets[index]
                    if index > 0 { Divider() }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(ticket.s("subject"))
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Pill(text: titleCase(ticket.s("state", "open")), color: statusColor(ticket.s("state")))
                        }
                        let priority = titleCase(ticket.s("priority", "normal"))
                        let when = agoText(ticket.s("createdAt"))
                        let assignee = ticket.s("assignee")
                        Text(assignee.isEmpty ? "\(priority) · \(when)" : "\(priority) · \(when) · \(assignee)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }

        let notes = detail.a("notes")
        if !notes.isEmpty {
            SectionTitle(text: "Notes")
            TCard {
                ForEach(notes.indices, id: \.self) { index in
                    let note = notes[index]
                    if index > 0 { Divider() }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(note.s("body"))
                            .font(.footnote)
                        Text("\(note.s("actor")) · \(agoText(note.s("at")))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }

        let recentCalls = Array(detail.a("calls").prefix(10))
        if !recentCalls.isEmpty {
            SectionTitle(text: "Recent calls")
            TCard {
                ForEach(recentCalls.indices, id: \.self) { index in
                    if index > 0 { Divider() }
                    CallRow(call: recentCalls[index])
                }
            }
        }

        SectionTitle(text: "Profile")
        TCard {
            InfoRow(label: "Email verified", value: profile.s("emailVerifiedAt").isEmpty ? "No" : dayText(profile.s("emailVerifiedAt")))
            InfoRow(label: "Phone verified", value: profile.s("phoneVerifiedAt").isEmpty ? "No" : dayText(profile.s("phoneVerifiedAt")))
            InfoRow(label: "Terms accepted", value: profile.s("termsAcceptedAt").isEmpty ? "No" : dayText(profile.s("termsAcceptedAt")))
            InfoRow(label: "Directory listing", value: profile.b("directoryOptIn") ? "Yes" : "No")
            if !profile.s("address").isEmpty {
                InfoRow(label: "Address", value: profile.s("address"))
            }
        }
    }

    @MainActor
    private func load() async {
        error = ""
        do {
            detail = dict(try await TelnoAPI.shared.get("/crm/customers/\(id)"))
        } catch {
            self.error = apiMessage(error)
        }
        loading = false
    }
}
