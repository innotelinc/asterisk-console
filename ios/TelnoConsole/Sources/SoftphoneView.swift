import SwiftUI
import WebKit

/// The My Telno softphone, hosted in the app.
///
/// The browser softphone is already the complete implementation: SIP over
/// secure WebSocket, DTLS-SRTP media, video, screen sharing where the platform
/// offers it, SCIF policy, caller ID choice and the microphone voice mask. The
/// app gives it the same authenticated session as the native screens and the
/// camera and microphone permissions it needs on iOS.
struct SoftphoneScreen: View {
    @State private var loadKey = UUID()
    @State private var loading = true
    @State private var error = ""

    var body: some View {
        ZStack {
            SoftphoneWebView(loadKey: loadKey, loading: $loading, error: $error)
                .ignoresSafeArea(edges: .bottom)
            if loading {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Opening the softphone…")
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
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    error = ""
                    loading = true
                    loadKey = UUID()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("Reload softphone")
            }
        }
    }
}

struct SoftphoneTabView: View {
    var body: some View {
        NavigationStack {
            SoftphoneScreen()
                .navigationTitle("Softphone")
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct SoftphoneWebView: UIViewRepresentable {
    let loadKey: UUID
    @Binding var loading: Bool
    @Binding var error: String

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore.default()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        let hideHeader = WKUserScript(
            source: """
            (function () {
              var style = document.createElement('style');
              style.textContent = '.popout > .row:first-child { display: none !important; } .popout { padding-top: 10px !important; }';
              (document.head || document.documentElement).appendChild(style);
            })();
            """,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        )
        configuration.userContentController.addUserScript(hideHeader)

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = false
        webView.backgroundColor = .systemGroupedBackground
        webView.isOpaque = true
        context.coordinator.lastLoadKey = loadKey
        context.coordinator.start(webView)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.lastLoadKey != loadKey {
            context.coordinator.lastLoadKey = loadKey
            context.coordinator.load(webView)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: SoftphoneWebView
        var lastLoadKey: UUID?
        private var started = false

        init(_ parent: SoftphoneWebView) {
            self.parent = parent
        }

        func start(_ webView: WKWebView) {
            guard !started else { return }
            started = true
            Task { @MainActor in
                await Self.syncCookies()
                self.load(webView)
            }
        }

        func load(_ webView: WKWebView) {
            DispatchQueue.main.async {
                self.parent.loading = true
                self.parent.error = ""
            }
            let target = URL(string: "https://my.telno.services/softphone?window=1")!
            var request = URLRequest(url: target)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            webView.load(request)
        }

        /// Copy the Keychain session into WebKit before the page asks for it.
        /// The sign-in sheet usually left the same cookies in this store, but a
        /// restored app or a cleared WebKit cache still has the Keychain copy.
        @MainActor
        private static func syncCookies() async {
            guard let header = CookieVault.read(), !header.isEmpty else { return }
            let store = WKWebsiteDataStore.default().httpCookieStore
            let existing: [HTTPCookie] = await withCheckedContinuation { continuation in
                store.getAllCookies { cookies in
                    continuation.resume(returning: cookies)
                }
            }
            let have = Set(existing.map { "\($0.name)=\($0.value)" })
            for part in header.split(separator: ";") {
                let piece = part.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let equals = piece.firstIndex(of: "=") else { continue }
                let name = String(piece[..<equals]).trimmingCharacters(in: .whitespaces)
                let value = String(piece[piece.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty, !value.isEmpty else { continue }
                if have.contains("\(name)=\(value)") { continue }
                let properties: [HTTPCookiePropertyKey: Any] = [
                    .domain: "my.telno.services",
                    .path: "/",
                    .name: name,
                    .value: value,
                    .secure: "TRUE",
                ]
                guard let cookie = HTTPCookie(properties: properties) else { continue }
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    store.setCookie(cookie) { continuation.resume() }
                }
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if let url = navigationAction.request.url {
                let host = (url.host || "").lowercased()
                let path = url.path.lowercased()
                if host.contains("auth.innotel.us") || path.hasPrefix("/oauth2") || path == "/login" {
                    decisionHandler(.cancel)
                    DispatchQueue.main.async {
                        self.parent.loading = false
                        self.parent.error = "Your session ended. Sign in again to use the softphone."
                    }
                    NotificationCenter.default.post(name: .telnoSessionExpired, object: nil)
                    return
                }
            }
            decisionHandler(.allow)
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
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            DispatchQueue.main.async {
                self.parent.loading = false
                self.parent.error = "The softphone stopped responding. Tap reload to open it again."
            }
        }

        private func report(_ error: Error) {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return }
            DispatchQueue.main.async {
                self.parent.loading = false
                if self.parent.error.isEmpty {
                    self.parent.error = "Could not reach the softphone. Check your connection and try again."
                }
            }
        }

        @available(iOS 15.0, *)
        func webView(
            _ webView: WKWebView,
            requestMediaCapturePermissionFor origin: WKSecurityOrigin,
            initiatedByFrame frame: WKFrameInfo,
            type: WKMediaCaptureType,
            decisionHandler: @escaping (WKPermissionDecision) -> Void
        ) {
            decisionHandler(.grant)
        }
    }
}
