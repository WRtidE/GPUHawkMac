import SwiftUI
import WebKit

let accent = Color.blue

@main
@MainActor
struct SignInTests {
    static func main() async throws {
        _ = NSApplication.shared
        let page = SignInPage()
        precondition(!page.browser.configuration.websiteDataStore.isPersistent)
        precondition(SignInPage.isAutoDL(SignInPage.start))
        precondition(!SignInPage.isAutoDL(URL(string: "https://example.org/console")!))

        func load(_ html: String) async throws {
            page.loading = true
            page.browser.loadHTMLString(html, baseURL: URL(string: "https://www.autodl.com/console/instance/list"))
            for _ in 0..<100 where page.loading { try await Task.sleep(for: .milliseconds(50)) }
            precondition(!page.loading && page.failure == nil)
        }
        try await load("<html><body></body></html>")
        do {
            _ = try await page.session()
            preconditionFailure("未登录时不应建立会话")
        } catch is Problem {}
        try await load("<script>localStorage.setItem('token', 'offline-sample')</script>")
        let value = try await page.session()
        precondition(value == "offline-sample")
        try await load("<script>localStorage.setItem('token', JSON.stringify('another-sample'))</script>")
        let quoted = try await page.session()
        precondition(quoted == "another-sample")
        print("通过：独立登录窗口、官网来源、未登录、模拟登录会话。")
    }
}
