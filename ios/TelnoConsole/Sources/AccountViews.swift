import SwiftUI

// MARK: - Shared gate screen

struct GateView: View {
    @EnvironmentObject private var app: AppState
    let icon: String
    let title: String
    let message: String
    let next: String?
    let tint: Color

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground).ignoresSafeArea()
            ScrollView {
                VStack(spacing: 16) {
                    ZStack {
                        Circle()
                            .fill(tint.opacity(0.14))
                            .frame(width: 82, height: 82)
                        Image(systemName: icon)
                            .font(.system(size: 32, weight: .semibold))
                            .foregroundStyle(tint)
                    }
                    Text(title)
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                    if !app.email.isEmpty {
                        Text(app.email)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Text(message)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    if let next = next, !next.isEmpty {
                        TCard {
                            InfoRow(label: "Next step", value: nextStepLabel(next))
                        }
                    }
                    if let url = URL(string: "https://my.telno.services/") {
                        Link(destination: url) {
                            HStack(spacing: 8) {
                                Image(systemName: "safari.fill")
                                Text("Open My Telno")
                            }
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(Brand.accent)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                    Button("Sign out") {
                        Task { await app.signOut() }
                    }
                    .buttonStyle(SoftButtonStyle())
                }
                .padding(24)
                .frame(maxWidth: 460)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func nextStepLabel(_ step: String) -> String {
        switch step.lowercased() {
        case "terms": return "Accept the terms"
        case "details": return "Confirm your details"
        case "verify_email": return "Verify your email"
        case "verify_phone": return "Verify your phone"
        case "line": return "Choose your line"
        case "number": return "Choose your number"
        default: return titleCase(step)
        }
    }
}

// MARK: - Account

struct AccountView: View {
    var body: some View {
        NavigationStack {
            AccountScreen()
                .navigationTitle("Account")
        }
    }
}

struct AccountScreen: View {
    @EnvironmentObject private var app: AppState
    @State private var me: J = [:]
    @State private var loading = false
    @State private var error = ""

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(Brand.accent.opacity(0.14))
                            .frame(width: 54, height: 54)
                        Text(initials)
                            .font(.headline)
                            .foregroundStyle(Brand.accent)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.displayName)
                            .font(.headline)
                        Text(app.email)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(app.isStaff ? titleCase(app.role.isEmpty ? "staff" : app.role) : "Customer")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            if !error.isEmpty {
                Section {
                    ErrorBanner(message: error)
                }
            }

            if !me.isEmpty {
                let user = me.o("user")
                let plan = me.o("plan")
                let entitlement = me.o("entitlement")
                let mailbox = me.o("mailbox")
                let address = mailbox.s("address").isEmpty ? mailbox.s("email") : mailbox.s("address")
                Section("Telno account") {
                    if !user.s("accountNumber").isEmpty {
                        InfoRow(label: "Account number", value: user.s("accountNumber"))
                    }
                    if !me.s("registeredNumber").isEmpty {
                        InfoRow(label: "Primary number", value: me.s("registeredNumber"))
                    }
                    if !plan.s("name").isEmpty {
                        InfoRow(label: "Plan", value: plan.s("name"))
                    }
                    if entitlement.has("active") {
                        InfoRow(label: "Plan status", value: entitlement.b("active") ? "Active" : titleCase(entitlement.s("reason", "inactive")))
                    }
                    if !address.isEmpty {
                        InfoRow(label: "Mailbox", value: address)
                    }
                }
            } else if loading {
                Section {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                }
            }

            Section("Links") {
                if let url = URL(string: "https://my.telno.services/") {
                    Link(destination: url) {
                        Label("Open My Telno", systemImage: "safari.fill")
                    }
                }
                if let url = URL(string: "https://telno.services/") {
                    Link(destination: url) {
                        Label("Telno website", systemImage: "globe")
                    }
                }
            }

            Section {
                Button(role: .destructive) {
                    Task { await app.signOut() }
                } label: {
                    Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right")
                }
            } footer: {
                Text("Telno Console \(appVersionText())")
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await load() }
        .task { if me.isEmpty { await load() } }
    }

    private var initials: String {
        let source = app.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = source.split(separator: " ")
        if parts.count >= 2 {
            return "\(parts[0].prefix(1))\(parts[1].prefix(1))".uppercased()
        }
        return String(source.prefix(2)).uppercased()
    }

    @MainActor
    private func load() async {
        guard !app.isStaff else { return }
        loading = true
        error = ""
        do {
            me = dict(try await TelnoAPI.shared.get("/me"))
        } catch {
            self.error = apiMessage(error)
        }
        loading = false
    }
}

// MARK: - Staff more / billing / health

struct StaffMoreView: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        NavigationStack {
            List {
                Section("Console") {
                    NavigationLink {
                        StaffCustomersScreen()
                            .navigationTitle("Customers")
                    } label: {
                        Label("Customers", systemImage: "person.2.fill")
                    }
                    NavigationLink {
                        BillingScreen()
                            .navigationTitle("Billing")
                    } label: {
                        Label("Billing & invoices", systemImage: "creditcard.fill")
                    }
                    NavigationLink {
                        HealthScreen()
                            .navigationTitle("Health")
                    } label: {
                        Label("Health & runtime", systemImage: "waveform.path.ecg")
                    }
                    NavigationLink {
                        AccountScreen()
                            .navigationTitle("Account")
                    } label: {
                        Label("Account", systemImage: "person.crop.circle.fill")
                    }
                }

                Section {
                    Button(role: .destructive) {
                        Task { await app.signOut() }
                    } label: {
                        Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                }

                Section("Session") {
                    InfoRow(label: "Signed in as", value: app.email)
                    InfoRow(label: "Role", value: titleCase(app.role.isEmpty ? "staff" : app.role))
                    InfoRow(label: "Version", value: appVersionText())
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("More")
        }
    }
}

struct BillingScreen: View {
    @State private var invoices: [J] = []
    @State private var byCurrency: [J] = []
    @State private var accounts: [J] = []
    @State private var loading = true
    @State private var error = ""

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if loading && invoices.isEmpty && accounts.isEmpty {
                    LoadingView()
                } else if !error.isEmpty && invoices.isEmpty && accounts.isEmpty {
                    ErrorBox(message: error) {
                        Task { await load() }
                    }
                } else {
                    if !byCurrency.isEmpty {
                        SectionTitle(text: "Totals")
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                            ForEach(byCurrency.indices, id: \.self) { index in
                                let row = byCurrency[index]
                                StatTile(
                                    title: "Open · \(row.s("currency", "USD"))",
                                    value: money(row.i("openCents"), row.s("currency", "USD")),
                                    foot: "\(row.i("openCount")) invoices · \(money(row.i("overdueCents"), row.s("currency", "USD"))) overdue",
                                    tint: Brand.amber
                                )
                                StatTile(
                                    title: "Paid · \(row.s("currency", "USD"))",
                                    value: money(row.i("paidCents"), row.s("currency", "USD")),
                                    foot: "Collected",
                                    tint: Brand.mint
                                )
                            }
                        }
                    }

                    SectionTitle(text: "Invoices")
                    if invoices.isEmpty {
                        TCard {
                            EmptyState(icon: "doc.text", title: "No invoices", message: "Issued Telno invoices will appear here.")
                        }
                    } else {
                        TCard {
                            ForEach(invoices.indices, id: \.self) { index in
                                let invoice = invoices[index]
                                if index > 0 { Divider() }
                                HStack(alignment: .top, spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(invoice.s("invoiceNo").isEmpty ? "Invoice" : invoice.s("invoiceNo"))
                                            .font(.subheadline.weight(.semibold))
                                        Text(invoice.s("accountName").isEmpty ? invoice.s("email") : invoice.s("accountName"))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        Text(invoice.s("dueAt").isEmpty ? dayText(invoice.s("issuedAt")) : "Due \(dayText(invoice.s("dueAt")))")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 8)
                                    VStack(alignment: .trailing, spacing: 4) {
                                        Text(money(invoice.i("amountCents"), invoice.s("currency", "USD")))
                                            .font(.subheadline.weight(.semibold))
                                        Pill(text: titleCase(invoice.s("status", "open")), color: statusColor(invoice.s("status")))
                                    }
                                }
                            }
                        }
                    }

                    SectionTitle(text: "Billing accounts")
                    if accounts.isEmpty {
                        TCard {
                            EmptyState(icon: "person.crop.circle", title: "No billing accounts", message: "Accounts watched by billing will appear here.")
                        }
                    } else {
                        TCard {
                            ForEach(accounts.indices, id: \.self) { index in
                                let account = accounts[index]
                                if index > 0 { Divider() }
                                HStack(alignment: .top, spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(account.s("name").isEmpty ? account.s("email") : account.s("name"))
                                            .font(.subheadline.weight(.semibold))
                                        if !account.s("name").isEmpty {
                                            Text(account.s("email"))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: 8)
                                    VStack(alignment: .trailing, spacing: 4) {
                                        Pill(text: titleCase(account.s("state", "current")), color: statusColor(account.s("state")))
                                        let owed = account.i("overdueCents", account.i("balanceCents"))
                                        if owed > 0 {
                                            Text(money(owed, account.s("currency", "USD")))
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(Brand.rose)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 28)
        }
        .background(Color(.systemGroupedBackground))
        .refreshable { await load() }
        .task { if invoices.isEmpty && accounts.isEmpty { await load() } }
    }

    @MainActor
    private func load() async {
        error = ""
        do {
            let invoicePayload = dict(try await TelnoAPI.shared.get("/billing/invoices"))
            invoices = invoicePayload.a("items")
            byCurrency = invoicePayload.a("byCurrency")
            let accountPayload = dict(try await TelnoAPI.shared.get("/billing/accounts"))
            accounts = accountPayload.a("items")
        } catch {
            self.error = apiMessage(error)
        }
        loading = false
    }
}

struct HealthScreen: View {
    @State private var health: J = [:]
    @State private var loading = true
    @State private var error = ""

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if loading && health.isEmpty {
                    LoadingView()
                } else if !error.isEmpty && health.isEmpty {
                    ErrorBox(message: error) {
                        Task { await load() }
                    }
                } else {
                    let statusValue = health.s("status", "unknown")
                    let counts = health.o("counts")
                    let runtime = health.o("runtime")
                    let telephony = health.o("telephony")
                    let channels = health.o("channels")
                    let checks = health.a("checks")

                    TCard {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Overall health")
                                    .font(.headline)
                                Text("\(counts.i("up")) up · \(counts.i("degraded")) degraded · \(counts.i("down")) down")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Pill(text: titleCase(statusValue), color: statusColor(statusValue))
                        }
                    }

                    SectionTitle(text: "Runtime")
                    TCard {
                        InfoRow(label: "Uptime", value: durationText(runtime.i("uptime")))
                        InfoRow(label: "Memory", value: "\(runtime.i("memoryMb")) MB")
                        InfoRow(label: "Database", value: "\(runtime.i("dbLatencyMs")) ms")
                        InfoRow(label: "Node", value: runtime.s("node"))
                    }

                    if !telephony.isEmpty || !channels.isEmpty {
                        SectionTitle(text: "Channels")
                        TCard {
                            if telephony.has("connected") {
                                InfoRow(label: "Telephony", value: telephony.b("connected") ? (telephony.b("simulated") ? "Simulated" : "Connected") : "Offline")
                            }
                            if telephony.has("transport") {
                                InfoRow(label: "Transport", value: telephony.s("transport"))
                            }
                            if telephony.has("error"), !telephony.s("error").isEmpty {
                                InfoRow(label: "Error", value: telephony.s("error"))
                            }
                            if channels.has("delivered"), !channels.s("delivered").isEmpty {
                                InfoRow(label: "Delivery", value: channels.s("delivered"))
                            }
                        }
                    }

                    SectionTitle(text: "Checks")
                    if checks.isEmpty {
                        TCard {
                            EmptyState(icon: "waveform.path.ecg", title: "No checks", message: "Run health checks from the web console to record results.")
                        }
                    } else {
                        TCard {
                            ForEach(checks.indices, id: \.self) { index in
                                let check = checks[index]
                                if index > 0 { Divider() }
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(check.s("target"))
                                            .font(.subheadline.weight(.semibold))
                                        Spacer()
                                        Pill(text: titleCase(check.s("status", "unknown")), color: statusColor(check.s("status")))
                                    }
                                    HStack(spacing: 8) {
                                        if !check.s("kind").isEmpty { Text(titleCase(check.s("kind"))) }
                                        Text("\(check.i("latencyMs")) ms")
                                        Text("· \(agoText(check.s("checkedAt")))")
                                    }
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    if !check.s("detail").isEmpty {
                                        Text(check.s("detail"))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 28)
        }
        .background(Color(.systemGroupedBackground))
        .refreshable { await load() }
        .task { if health.isEmpty { await load() } }
    }

    @MainActor
    private func load() async {
        error = ""
        do {
            health = dict(try await TelnoAPI.shared.get("/health/summary"))
        } catch {
            self.error = apiMessage(error)
        }
        loading = false
    }
}
