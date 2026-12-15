import SwiftUI
import Combine
import WebKit

@main
@MainActor
struct TelnoConsoleApp: App {
    @StateObject private var app = AppState()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
        }
    }
}

@MainActor
final class AppState: ObservableObject {
    enum Phase {
        case loading
        case signedOut
        case onboarding(next: String?, message: String)
        case unpaid(message: String)
        case ready
        case failed(String)
    }

    @Published var phase: Phase = .loading
    @Published var user: J = [:]
    @Published var portal: J = [:]
    @Published var loginError: String = ""
    @Published var signingIn: Bool = false

    private var cancellables = Set<AnyCancellable>()

    init() {
        NotificationCenter.default.publisher(for: .telnoSessionExpired)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                Task { await self.sessionExpired() }
            }
            .store(in: &cancellables)
    }

    var isStaff: Bool {
        user.s("kind", "staff").lowercased() != "customer"
    }

    var role: String {
        user.s("role", "").lowercased()
    }

    var canWrite: Bool {
        if isStaff { return role == "owner" || role == "operator" }
        return true
    }

    var displayName: String {
        let name = user.s("name")
        let email = user.s("email")
        if !name.isEmpty { return name }
        if !email.isEmpty { return email }
        return "Telno account"
    }

    var email: String { user.s("email") }

    func start() async {
        guard case .loading = phase else { return }
        if let cookies = CookieVault.read(), !cookies.isEmpty {
            await bootstrap()
        } else {
            phase = .signedOut
        }
    }

    func bootstrap() async {
        phase = .loading
        loginError = ""
        do {
            let me = try await TelnoAPI.shared.get("/auth/me")
            user = dict(dict(me)["user"])
            portal = [:]
            phase = .ready
        } catch let error as APIError {
            switch error {
            case .paymentRequired(let message):
                let status = try? await TelnoAPI.shared.get("/portal/status")
                portal = dict(status)
                if !portal.o("user").isEmpty { user = portal.o("user") }
                phase = .unpaid(message: message)
            case .onboardingRequired(let next, let message):
                let status = try? await TelnoAPI.shared.get("/portal/status")
                portal = dict(status)
                if !portal.o("user").isEmpty { user = portal.o("user") }
                phase = .onboarding(next: next, message: message)
            case .forbidden(let message):
                await clearSession()
                loginError = message
                phase = .signedOut
            case .sessionExpired:
                await clearSession()
                loginError = ""
                phase = .signedOut
            default:
                phase = .failed(error.text)
            }
        } catch {
            phase = .failed(apiMessage(error))
        }
    }

    func signIn(cookies: String) async {
        signingIn = true
        loginError = ""
        CookieVault.save(cookies)
        defer { signingIn = false }
        do {
            let me = try await TelnoAPI.shared.get("/auth/me")
            user = dict(dict(me)["user"])
            portal = [:]
            phase = .ready
        } catch let error as APIError {
            switch error {
            case .paymentRequired(let message):
                let status = try? await TelnoAPI.shared.get("/portal/status")
                portal = dict(status)
                if !portal.o("user").isEmpty { user = portal.o("user") }
                phase = .unpaid(message: message)
            case .onboardingRequired(let next, let message):
                let status = try? await TelnoAPI.shared.get("/portal/status")
                portal = dict(status)
                if !portal.o("user").isEmpty { user = portal.o("user") }
                phase = .onboarding(next: next, message: message)
            case .sessionExpired:
                await clearSession()
                loginError = "Sign-in did not finish. Sign in with My Telno again."
                phase = .signedOut
            default:
                await clearSession()
                loginError = error.text
                phase = .signedOut
            }
        } catch {
            await clearSession()
            loginError = apiMessage(error)
            phase = .signedOut
        }
    }

    func signOut() async {
        _ = try? await TelnoAPI.shared.post("/auth/logout", [:])
        await clearSession()
        user = [:]
        portal = [:]
        loginError = ""
        phase = .signedOut
    }

    func sessionExpired() async {
        if case .signedOut = phase { return }
        await clearSession()
        user = [:]
        portal = [:]
        loginError = "Your session ended. Sign in again."
        phase = .signedOut
    }

    private func clearSession() async {
        CookieVault.clear()
        await clearWebCookies()
    }

    private func clearWebCookies() async {
        let store = WKWebsiteDataStore.default().httpCookieStore
        let cookies: [HTTPCookie] = await withCheckedContinuation { continuation in
            store.getAllCookies { cookies in
                continuation.resume(returning: cookies)
            }
        }
        for cookie in cookies {
            let domain = cookie.domain.lowercased()
            if domain.contains("telno.services") || domain.contains("innotel.us") {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    store.delete(cookie) { continuation.resume() }
                }
            }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        Group {
            switch app.phase {
            case .loading:
                SplashView()
            case .signedOut:
                LoginView()
            case .onboarding(let next, let message):
                GateView(
                    icon: "checkmark.circle",
                    title: "Finish your Telno setup",
                    message: message,
                    next: next,
                    tint: Brand.amber
                )
            case .unpaid(let message):
                GateView(
                    icon: "creditcard.fill",
                    title: "An active plan is needed",
                    message: message,
                    next: nil,
                    tint: Brand.violet
                )
            case .ready:
                MainView()
            case .failed(let message):
                FailureView(message: message)
            }
        }
        .task { await app.start() }
    }
}

struct SplashView: View {
    var body: some View {
        ZStack {
            BrandBackground()
            VStack(spacing: 18) {
                BrandMark(size: 84)
                Text("Telno Console")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                ProgressView()
                    .tint(.white)
            }
        }
    }
}

struct FailureView: View {
    @EnvironmentObject private var app: AppState
    let message: String

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground).ignoresSafeArea()
            VStack(spacing: 16) {
                BrandMark(size: 64)
                Text("Cannot reach Telno")
                    .font(.title3.bold())
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Try again") {
                    Task { await app.bootstrap() }
                }
                .buttonStyle(PrimaryLinkButtonStyle())
                Button("Sign out") {
                    Task { await app.signOut() }
                }
                .buttonStyle(SoftButtonStyle())
            }
            .padding(24)
            .frame(maxWidth: 420)
        }
    }
}

struct MainView: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        Group {
            if app.isStaff {
                StaffTabs()
            } else {
                CustomerTabs()
            }
        }
        .tint(Brand.accent)
    }
}
