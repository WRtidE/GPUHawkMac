import SwiftUI
import WebKit

@MainActor
final class SignInPage: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    static let start = URL(string: "https://www.autodl.com/login?url=%2Fconsole%2Finstance%2Flist")!
    let browser: WKWebView
    @Published var loading = true
    @Published var failure: String?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        browser = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        browser.navigationDelegate = self
        browser.uiDelegate = self
        browser.pageZoom = 0.78
        browser.allowsBackForwardNavigationGestures = false
    }

    func load() {
        failure = nil
        loading = true
        browser.load(URLRequest(url: Self.start))
    }

    static func isAutoDL(_ url: URL) -> Bool {
        url.scheme == "https" && (url.host == "www.autodl.com" || url.host == "autodl.com") &&
            (url.port == nil || url.port == 443)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard navigationAction.targetFrame?.isMainFrame != false, let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        if Self.isAutoDL(url) {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
            if navigationAction.navigationType == .linkActivated && url.scheme == "https" {
                NSWorkspace.shared.open(url)
            }
        }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url, Self.isAutoDL(url) {
            if url.path.hasPrefix("/docs/") { NSWorkspace.shared.open(url) }
            else { webView.load(navigationAction.request) }
        }
        return nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loading = false
    }

    private func failed(_ error: Error) {
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        loading = false
        failure = "加载失败，\(error.localizedDescription)"
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loading = false
        failure = "登录页已关闭，请重新加载。"
    }

    func session() async throws -> String {
        guard let url = browser.url, Self.isAutoDL(url) else { throw Problem("请在 AutoDL 官网完成登录。") }
        let script = """
            if (location.origin !== 'https://www.autodl.com' && location.origin !== 'https://autodl.com') return '';
            return localStorage.getItem('token') || '';
            """
        let result = try await browser.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .defaultClient)
        guard let value = result as? String, !value.isEmpty else {
            throw Problem("暂未确认登录。完成官网验证后，点「完成连接」。")
        }
        return (try? JSONDecoder().decode(String.self, from: Data(value.utf8))) ?? value
    }
}

private struct LoginBrowser: NSViewRepresentable {
    let page: SignInPage
    func makeNSView(context: Context) -> WKWebView {
        page.load()
        return page.browser
    }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
    static func dismantleNSView(_ nsView: WKWebView, coordinator: ()) {
        nsView.stopLoading()
    }
}

struct SignInView: View {
    @StateObject private var page = SignInPage()
    @Binding var subUser: Bool
    let save: (String) async throws -> Void
    let manual: () -> Void
    let cancel: () -> Void
    @State private var connecting = false
    @State private var message: String?
    @State private var didTry = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("登录 AutoDL").font(.system(size: 16, weight: .semibold))
                Label(page.browser.url?.host ?? "www.autodl.com", systemImage: "lock.fill")
                    .font(.caption).foregroundStyle(.secondary)
                if page.loading { ProgressView().controlSize(.small) }
                Spacer()
                Button {
                    didTry = false
                    message = nil
                    page.load()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }.help("重新加载登录页")
                Button("取消", action: cancel).keyboardShortcut(.cancelAction)
            }.padding(.horizontal, 19).frame(height: 48).disabled(connecting)
            Divider()
            LoginBrowser(page: page)
                .overlay {
                    if let error = page.failure {
                        ContentUnavailableView("暂时无法打开 AutoDL", systemImage: "network.slash", description: Text(error))
                            .background(.background)
                    }
                }
                .onReceive(page.browser.publisher(for: \.url)) { url in
                    guard let url, SignInPage.isAutoDL(url), !didTry, !connecting else { return }
                    if url.path.hasPrefix("/console/") || url.path == "/console" || url.path == "/home" || url.path == "/create" {
                        didTry = true
                        connect()
                    }
                }
            Divider()
            HStack(spacing: 12) {
                if connecting { ProgressView().controlSize(.small) }
                Text(connecting ? "正在验证库存访问权限…" : message ?? "在官网输入手机号和密码。应用只在本机钥匙串保存登录会话。")
                    .font(.system(size: 12)).foregroundStyle(message == nil ? Color.secondary : .orange)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Toggle("子账号", isOn: $subUser).help("在官网选择子账号登录时勾选")
                Button("手动连接", action: manual).buttonStyle(.plain).foregroundStyle(accent)
                Button("完成连接") { connect() }.disabled(page.loading || page.failure != nil)
            }.padding(.horizontal, 19).frame(height: 58).disabled(connecting)
        }.frame(width: 906, height: 620)
            .interactiveDismissDisabled(connecting)
    }

    private func connect() {
        guard !connecting else { return }
        connecting = true
        message = nil
        Task { @MainActor in
            defer { connecting = false }
            do {
                let token = try await page.session()
                try await save(token)
            } catch {
                message = error.localizedDescription
            }
        }
    }
}
