import SwiftUI
import WebKit

struct LoginView: View {
    @EnvironmentObject private var app: AppState
    @State private var showWeb = false

    var body: some View {
        ZStack {
            BrandBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    Spacer(minLength: 54)

                    HStack(spacing: 14) {
                        BrandMark(size: 62)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("TELNO")
                                .font(.system(size: 13, weight: .heavy))
                                .tracking(3.2)
                                .foregroundStyle(.white.opacity(0.72))
                            Text("Console")
                                .font(.system(size: 30, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Your lines, calls, billing and switch in one native app.")
                            .font(.system(size: 25, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Text("One Telno account. The same identity you use at my.telno.services.")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.76))
                    }

                    VStack(spacing: 12) {
                        FeatureRow(icon: "person.badge.key.fill", title: "Sign in with My Telno", detail: "Use your existing My Telno account and Authentik identity.")
                        FeatureRow(icon: "phone.fill", title: "Customer & operator views", detail: "Lines, voicemail, calls, customers, billing and health.")
                        FeatureRow(icon: "video.fill", title: "Full softphone", detail: "Voice and video calls with SCIF, caller ID choice and voice changer.")
                        FeatureRow(icon: "lock.shield.fill", title: "Built for iPhone", detail: "Native SwiftUI screens and Keychain session storage.")
                    }

                    VStack(spacing: 12) {
                        Button {
                            showWeb = true
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "person.crop.circle.badge.checkmark")
                                Text("Continue with My Telno")
                            }
                        }
                        .buttonStyle(PrimaryLinkButtonStyle())

                        if !app.loginError.isEmpty {
                            ErrorBanner(message: app.loginError)
                        }
                    }

                    HStack(spacing: 6) {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                        Text("Sign-in opens my.telno.services in a secure sheet.")
                            .font(.caption)
                    }
                    .foregroundStyle(.white.opacity(0.62))

                    Spacer(minLength: 24)
                }
                .padding(.horizontal, 24)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }

            if app.signingIn {
                ZStack {
                    Color.black.opacity(0.38).ignoresSafeArea()
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Signing you in…")
                            .font(.subheadline.weight(.semibold))
                    }
                    .padding(.horizontal, 26)
                    .padding(.vertical, 20)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }
        .sheet(isPresented: $showWeb) {
            WebLoginSheet(
                onCookies: { cookies in
                    showWeb = false
                    Task { await app.signIn(cookies: cookies) }
                },
                onCancel: { showWeb = false }
            )
        }
    }
}

private struct FeatureRow: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color(hex: 0x7DD3FC))
                .frame(width: 38, height: 38)
                .background(Color.white.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.68))
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.07))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct WebLoginSheet: View {
    let onCookies: (String) -> Void
    let onCancel: () -> Void
    @State private var loading = true
    @State private var error = ""

    var body: some View {
        NavigationStack {
            ZStack {
                WebLoginView(loading: $loading, error: $error, onCookies: onCookies)
                if loading {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Opening My Telno…")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(18)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                if !error.isEmpty {
                    VStack {
                        ErrorBanner(message: error)
                            .padding(.horizontal, 16)
                            .padding(.top, 8)
                        Spacer()
                    }
                }
            }
            .navigationTitle("Sign in to My Telno")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
            }
        }
    }
}

struct WebLoginView: UIViewRepresentable {
    @Binding var loading: Bool
    @Binding var error: String
    let onCookies: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore.default()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.backgroundColor = .systemBackground
        webView.isOpaque = true
        if let url = URL(string: "https://my.telno.services/login") {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: WebLoginView
        private var finished = false
        private var attempts = 0

        init(_ parent: WebLoginView) {
            self.parent = parent
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.loading = true
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.loading = false
            }
            guard let url = webView.url, let host = url.host?.lowercased() else { return }
            if host == "my.telno.services" && !url.path.hasPrefix("/oauth2") {
                checkCookies()
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            reportIfNeeded(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            reportIfNeeded(error)
        }

        private func reportIfNeeded(_ error: Error) {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return }
            DispatchQueue.main.async {
                self.parent.loading = false
                if self.parent.error.isEmpty {
                    self.parent.error = "Could not reach My Telno. Check your connection and try again."
                }
            }
        }

        private func checkCookies() {
            guard !finished else { return }
            WKWebsiteDataStore.default().httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self, !self.finished else { return }
                let relevant = cookies.filter { cookie in
                    let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                    return domain == "telno.services" || domain.hasSuffix(".telno.services")
                }
                let sessionCookies = relevant.filter { cookie in
                    let name = cookie.name.lowercased()
                    return name.contains("oauth2_proxy") && !name.contains("csrf")
                }
                guard !sessionCookies.isEmpty else {
                    self.attempts += 1
                    if self.attempts <= 15 {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                            self.checkCookies()
                        }
                    } else {
                        DispatchQueue.main.async {
                            if self.parent.error.isEmpty {
                                self.parent.error = "My Telno did not finish signing you in. Close the sheet and try again."
                            }
                        }
                    }
                    return
                }
                var chosen: [String: HTTPCookie] = [:]
                for cookie in relevant.sorted(by: { $0.path.count > $1.path.count }) {
                    if chosen[cookie.name] == nil { chosen[cookie.name] = cookie }
                }
                let header = chosen.keys.sorted().compactMap { name -> String? in
                    guard let cookie = chosen[name] else { return nil }
                    return "\(cookie.name)=\(cookie.value)"
                }.joined(separator: "; ")
                DispatchQueue.main.async {
                    self.finished = true
                    self.parent.loading = false
                    self.parent.onCookies(header)
                }
            }
        }
    }
}
