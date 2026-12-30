import Foundation
import WebKit

final class BrowserTab {
    let id = UUID()
    let webView: WKWebView
    var title: String = "Tab mới"
    var lastURL: URL?

    init(webView: WKWebView) {
        self.webView = webView
    }

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return lastURL?.host ?? "Tab mới"
    }
}
