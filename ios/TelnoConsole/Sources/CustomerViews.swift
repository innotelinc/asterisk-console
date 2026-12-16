import SwiftUI

struct CustomerTabs: View {
    var body: some View {
        TabView {
            CustomerHomeView()
                .tabItem { Label("Home", systemImage: "house.fill") }
            SoftphoneTabView()
                .tabItem { Label("Dial", systemImage: "phone.fill") }
            CustomerCallsView()
                .tabItem { Label("Calls", systemImage: "clock.arrow.circlepath") }
            CustomerInboxView()
                .tabItem { Label("Inbox", systemImage: "tray.full.fill") }
            AccountView()
                .tabItem { Label("Account", systemImage: "person.crop.circle.fill") }
        }
    }
}

struct ActionChip: View {
    let title: String
    let isOn: Bool
    var busy: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if busy {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                }
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(isOn ? Brand.accent.opacity(0.14) : Color(.tertiarySystemFill))
            .foregroundStyle(isOn ? Brand.accent : Color.primary)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }
}

struct CallRow: View {
    let call: J
    var showTrunk: Bool = false

    var body: some View {
        let inbound = call.s("direction", "outbound").lowercased() == "inbound"
        let from = call.s("from")
        let to = call.s("to")
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: inbound ? "arrow.down.left.circle.fill" : "arrow.up.right.circle.fill")
                .font(.title2)
                .foregroundStyle(inbound ? Brand.mint : Brand.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text(inbound ? (from.isEmpty ? "Unknown caller" : from) : (to.isEmpty ? "Unknown destination" : to))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(inbound ? "to \(to.isEmpty ? "your line" : to)" : "from \(from.isEmpty ? "your line" : from)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    if !call.s("extension").isEmpty { Text("Ext \(call.s("extension"))") }
                    if showTrunk && !call.s("trunk").isEmpty { Text("· \(call.s("trunk"))") }
                    Text("· \(agoText(call.s("startedAt")))")
                    if call.b("recording") || call.b("hasRecording") {
                        Image(systemName: "waveform")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                Pill(text: titleCase(call.s("disposition", "unknown")), color: dispositionColor(call.s("disposition")))
                if call.i("billsec") > 0 {
                    Text(durationText(call.i("billsec")))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Customer home

struct CustomerHomeView: View {
    @EnvironmentObject private var app: AppState
    @State private var data: J = [:]
    @State private var lines: [J] = []
    @State private var loading = true
    @State private var error = ""
    @State private var notice = ""
    @State private var noticeIsError = false
    @State private var busy = ""
    @State private var editingLine: J?
    @State private var forwardText = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if loading && data.isEmpty {
                        LoadingView()
                    } else if !error.isEmpty && data.isEmpty {
                        ErrorBox(message: error) {
                            Task { await load() }
                        }
                    } else {
                        if !notice.isEmpty {
                            if noticeIsError {
                                ErrorBanner(message: notice)
                            } else {
                                NoticeBanner(message: notice)
                            }
                        }
                        CustomerHeroCard(data: data)
                        lineSection
                        numbersSection
                        invoicesSection
                        mailboxSection
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 28)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("My Telno")
            .refreshable { await load() }
            .task { if data.isEmpty { await load() } }
            .alert("Call forwarding", isPresented: editingBinding) {
                TextField("Extension or phone number", text: $forwardText)
                    .keyboardType(.phonePad)
                Button("Cancel", role: .cancel) { editingLine = nil }
                Button("Clear") { commitForward("") }
                Button("Save") { commitForward(forwardText) }
            } message: {
                Text("Send calls to another extension or phone number. Clear it to turn forwarding off.")
            }
        }
    }

    private var editingBinding: Binding<Bool> {
        Binding(
            get: { editingLine != nil },
            set: { newValue in
                if !newValue { editingLine = nil }
            }
        )
    }

    @ViewBuilder
    private var lineSection: some View {
        SectionTitle(text: "Your lines")
        if lines.isEmpty {
            TCard {
                EmptyState(
                    icon: "phone.fill",
                    title: "No lines yet",
                    message: "Finish setup at my.telno.services to add your first line."
                )
            }
        } else {
            ForEach(lines.indices, id: \.self) { index in
                let line = lines[index]
                CustomerLineCard(
                    line: line,
                    busy: busy,
                    onVoicemail: {
                        Task {
                            await patchLine(line, ["voicemail": !line.b("voicemail")], tag: "vm-\(line.s("id"))")
                        }
                    },
                    onDnd: {
                        Task {
                            await patchLine(line, ["dnd": !line.b("dnd")], tag: "dnd-\(line.s("id"))")
                        }
                    },
                    onForward: {
                        forwardText = line.s("forwardTo")
                        editingLine = line
                    }
                )
            }
        }
    }

    @ViewBuilder
    private var numbersSection: some View {
        let numbers = data.a("numbers")
        SectionTitle(text: "Numbers")
        if numbers.isEmpty {
            TCard {
                EmptyState(
                    icon: "number",
                    title: "No numbers",
                    message: "Numbers on your account appear here."
                )
            }
        } else {
            TCard {
                ForEach(numbers.indices, id: \.self) { index in
                    let number = numbers[index]
                    if index > 0 { Divider() }
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(number.s("display").isEmpty ? number.s("e164") : number.s("display"))
                                .font(.subheadline.weight(.semibold))
                            let kind = titleCase(number.s("lineType", "voice"))
                            let carrier = number.s("carrier")
                            Text(carrier.isEmpty ? kind : "\(kind) · \(carrier)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 4) {
                            Pill(text: titleCase(number.s("status", "active")), color: statusColor(number.s("status")))
                            if number.i("monthlyCostCents") > 0 {
                                Text("\(money(number.i("monthlyCostCents"), number.s("currency", "USD")))/mo")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var invoicesSection: some View {
        let invoices = data.a("invoices")
        SectionTitle(text: "Billing")
        if invoices.isEmpty {
            TCard {
                EmptyState(
                    icon: "creditcard",
                    title: "No invoices yet",
                    message: "Your Telno invoices will appear here."
                )
            }
        } else {
            TCard {
                ForEach(invoices.indices, id: \.self) { index in
                    let invoice = invoices[index]
                    if index > 0 { Divider() }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(invoice.s("number").isEmpty ? "Invoice" : invoice.s("number"))
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Pill(text: titleCase(invoice.s("status", "open")), color: statusColor(invoice.s("status")))
                        }
                        HStack(alignment: .firstTextBaseline) {
                            Text(money(invoice.i("amountCents"), invoice.s("currency", "USD")))
                                .font(.headline)
                            Spacer()
                            Text(invoice.s("dueAt").isEmpty ? dayText(invoice.s("issuedAt")) : "Due \(dayText(invoice.s("dueAt")))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if !invoice.s("payUrl").isEmpty, let payURL = URL(string: invoice.s("payUrl")) {
                            Link(destination: payURL) {
                                Label("Pay invoice", systemImage: "creditcard.fill")
                                    .font(.caption.weight(.semibold))
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var mailboxSection: some View {
        let mailbox = data.o("mailbox")
        let address = mailbox.s("address").isEmpty ? mailbox.s("email") : mailbox.s("address")
        if !address.isEmpty {
            SectionTitle(text: "Mailbox")
            TCard {
                HStack(spacing: 12) {
                    Image(systemName: "envelope.fill")
                        .foregroundStyle(Brand.teal)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(address)
                            .font(.subheadline.weight(.semibold))
                        Text("Your Telno mailbox")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
        }
    }

    @MainActor
    private func load() async {
        error = ""
        do {
            let payload = try await TelnoAPI.shared.get("/me")
            data = dict(payload)
            lines = data.a("lines")
        } catch {
            self.error = apiMessage(error)
        }
        loading = false
    }

    @MainActor
    private func patchLine(_ line: J, _ body: J, tag: String) async {
        busy = tag
        notice = ""
        noticeIsError = false
        do {
            _ = try await TelnoAPI.shared.patch("/me/line/\(line.s("id"))", body)
            await load()
        } catch {
            notice = apiMessage(error)
            noticeIsError = true
        }
        busy = ""
    }

    private func commitForward(_ value: String) {
        guard let line = editingLine else { return }
        editingLine = nil
        Task { await saveForward(line, value: value) }
    }

    @MainActor
    private func saveForward(_ line: J, value: String) async {
        let target = value.trimmingCharacters(in: .whitespacesAndNewlines)
        busy = "fwd-\(line.s("id"))"
        notice = ""
        noticeIsError = false
        do {
            _ = try await TelnoAPI.shared.patch("/me/line/\(line.s("id"))", ["forwardTo": target])
            await load()
            notice = target.isEmpty ? "Call forwarding cleared." : "Calls now forward to \(target)."
        } catch {
            notice = apiMessage(error)
            noticeIsError = true
        }
        busy = ""
    }
}

struct CustomerHeroCard: View {
    let data: J

    var body: some View {
        let user = data.o("user")
        let entitlement = data.o("entitlement")
        let plan = data.o("plan")
        let subscription = data.o("subscription")
        let planName = plan.s("name").isEmpty ? subscription.s("planName") : plan.s("name")
        let active = entitlement.b("active")
        let number = data.s("registeredNumber")

        TCard {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Welcome back")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(user.s("name").isEmpty ? (user.s("email").isEmpty ? "Telno customer" : user.s("email")) : user.s("name"))
                        .font(.title3.bold())
                    if !number.isEmpty {
                        Text(number)
                            .font(.headline)
                            .foregroundStyle(Brand.accent)
                    }
                }
                Spacer(minLength: 8)
                Pill(text: active ? "Active" : titleCase(entitlement.s("reason", "inactive")), color: active ? Brand.mint : Brand.amber)
            }
            Divider()
            HStack(alignment: .top, spacing: 12) {
                HeroMetric(label: "Plan", value: planName.isEmpty ? "—" : planName)
                HeroMetric(label: "Account", value: user.s("accountNumber").isEmpty ? "—" : user.s("accountNumber"))
                HeroMetric(label: "Renews", value: subscription.s("currentPeriodEnd").isEmpty ? "—" : dayText(subscription.s("currentPeriodEnd")))
            }
        }
    }
}

struct HeroMetric: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.footnote.weight(.semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CustomerLineCard: View {
    let line: J
    let busy: String
    let onVoicemail: () -> Void
    let onDnd: () -> Void
    let onForward: () -> Void

    var body: some View {
        let id = line.s("id")
        let forward = line.s("forwardTo")
        TCard {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.s("displayName").isEmpty ? "Line \(line.s("extension"))" : line.s("displayName"))
                        .font(.headline)
                    Text("Ext \(line.s("extension")) · \(line.s("number").isEmpty ? "No number" : line.s("number"))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Pill(text: line.b("enabled") ? "On" : "Off", color: line.b("enabled") ? Brand.mint : Color.gray)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ActionChip(title: "Voicemail", isOn: line.b("voicemail"), busy: busy == "vm-\(id)", action: onVoicemail)
                    ActionChip(title: "Do Not Disturb", isOn: line.b("dnd"), busy: busy == "dnd-\(id)", action: onDnd)
                    Button(action: onForward) {
                        HStack(spacing: 5) {
                            Image(systemName: "arrowshape.turn.up.right.fill")
                            Text(forward.isEmpty ? "Forward" : "→ \(forward)")
                                .lineLimit(1)
                        }
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(forward.isEmpty ? Color(.tertiarySystemFill) : Brand.mint.opacity(0.14))
                        .foregroundStyle(forward.isEmpty ? Color.primary : Brand.mint)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Customer calls

struct CustomerCallsView: View {
    @State private var calls: [J] = []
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
                        EmptyState(icon: "phone", title: "No calls yet", message: "Calls on your lines will appear here.")
                            .padding(16)
                    }
                    .background(Color(.systemGroupedBackground))
                } else {
                    List {
                        Section("Recent calls") {
                            ForEach(calls.indices, id: \.self) { index in
                                CallRow(call: calls[index])
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .refreshable { await load() }
                }
            }
            .navigationTitle("Calls")
            .task { if calls.isEmpty { await load() } }
        }
    }

    @MainActor
    private func load() async {
        error = ""
        do {
            let payload = try await TelnoAPI.shared.get("/me/calls")
            calls = list(payload)
        } catch {
            self.error = apiMessage(error)
        }
        loading = false
    }
}

// MARK: - Customer inbox

struct CustomerInboxView: View {
    @State private var tab = 0
    @State private var voicemail: [J] = []
    @State private var messages: [J] = []
    @State private var faxes: [J] = []
    @State private var loading = true
    @State private var error = ""
    @State private var notice = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Inbox", selection: $tab) {
                    Text("Voicemail").tag(0)
                    Text("Messages").tag(1)
                    Text("Fax").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if !notice.isEmpty {
                    ErrorBanner(message: notice)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                }

                if loading && voicemail.isEmpty && messages.isEmpty && faxes.isEmpty {
                    Spacer()
                    LoadingView()
                    Spacer()
                } else if !error.isEmpty && voicemail.isEmpty && messages.isEmpty && faxes.isEmpty {
                    ScrollView {
                        ErrorBox(message: error) {
                            Task { await load() }
                        }
                        .padding(16)
                    }
                    Spacer()
                } else {
                    inboxList
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Inbox")
            .task { if voicemail.isEmpty && messages.isEmpty && faxes.isEmpty { await load() } }
        }
    }

    @ViewBuilder
    private var inboxList: some View {
        if tab == 0 {
            if voicemail.isEmpty {
                ScrollView {
                    EmptyState(icon: "waveform", title: "No voicemail", message: "Messages left on your lines will appear here.")
                        .padding(16)
                }
                .refreshable { await load() }
            } else {
                List {
                    ForEach(voicemail.indices, id: \.self) { index in
                        let item = voicemail[index]
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(item.s("from").isEmpty ? "Unknown caller" : item.s("from"))
                                    .font(.subheadline.weight(.semibold))
                                if item.b("urgent") {
                                    Pill(text: "Urgent", color: Brand.rose)
                                }
                                Spacer()
                                Text(agoText(item.s("receivedAt")))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            let seconds = item.i("duration")
                            let meta = seconds > 0 ? "Ext \(item.s("extension")) · \(durationText(seconds))" : "Ext \(item.s("extension"))"
                            Text(meta)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if !item.s("transcript").isEmpty {
                                Text(item.s("transcript"))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(3)
                            }
                        }
                        .padding(.vertical, 2)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                Task { await removeVoicemail(item.s("id")) }
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .refreshable { await load() }
            }
        } else if tab == 1 {
            if messages.isEmpty {
                ScrollView {
                    EmptyState(icon: "message", title: "No messages", message: "Text messages on your numbers will appear here.")
                        .padding(16)
                }
                .refreshable { await load() }
            } else {
                List {
                    ForEach(messages.indices, id: \.self) { index in
                        let item = messages[index]
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Image(systemName: item.s("direction") == "inbound" ? "arrow.down.left" : "arrow.up.right")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(item.s("direction") == "inbound" ? Brand.mint : Brand.accent)
                                Text(item.s("direction") == "inbound" ? item.s("from") : item.s("to"))
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(agoText(item.s("sentAt")))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text(item.s("body"))
                                .font(.footnote)
                            Text(titleCase(item.s("status", "")))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                Task { await removeMessage(item.s("id")) }
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .refreshable { await load() }
            }
        } else {
            if faxes.isEmpty {
                ScrollView {
                    EmptyState(icon: "doc.richtext", title: "No faxes", message: "Fax history on your numbers will appear here.")
                        .padding(16)
                }
                .refreshable { await load() }
            } else {
                List {
                    ForEach(faxes.indices, id: \.self) { index in
                        let item = faxes[index]
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(item.s("subject").isEmpty ? "Fax \(titleCase(item.s("direction", "")))" : item.s("subject"))
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Pill(text: titleCase(item.s("status", "queued")), color: statusColor(item.s("status")))
                            }
                            Text("\(item.s("from")) → \(item.s("to"))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            let pages = item.i("pages")
                            let pageLabel = pages == 1 ? "1 page" : "\(pages) pages"
                            Text("\(pageLabel) · \(agoText(item.s("at")))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.insetGrouped)
                .refreshable { await load() }
            }
        }
    }

    @MainActor
    private func load() async {
        error = ""
        notice = ""
        do {
            voicemail = list(try await TelnoAPI.shared.get("/me/voicemail"))
            messages = list(try await TelnoAPI.shared.get("/me/messages"))
            faxes = list(try await TelnoAPI.shared.get("/me/fax"))
        } catch {
            self.error = apiMessage(error)
        }
        loading = false
    }

    @MainActor
    private func removeVoicemail(_ id: String) async {
        guard !id.isEmpty else { return }
        do {
            _ = try await TelnoAPI.shared.delete("/me/voicemail/\(id)")
            await load()
        } catch {
            notice = apiMessage(error)
        }
    }

    @MainActor
    private func removeMessage(_ id: String) async {
        guard !id.isEmpty else { return }
        do {
            _ = try await TelnoAPI.shared.delete("/me/messages/\(id)")
            await load()
        } catch {
            notice = apiMessage(error)
        }
    }
}
