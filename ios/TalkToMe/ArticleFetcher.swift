import UIKit
import WebKit

/// Loads a shared link in an offscreen web view and reads it with the same
/// script Safari runs on a shared page (Preprocess.js), so scripted pages
/// work and both paths agree on what the article is.
@MainActor
final class ArticleFetcher: NSObject, WKNavigationDelegate {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private var web: WKWebView?
    private var loaded: CheckedContinuation<Void, Error>?

    static func fetch(_ url: URL, timeout: TimeInterval = 30) async throws -> (title: String, text: String) {
        let fetcher = ArticleFetcher()
        defer { fetcher.tearDown() }
        return try await fetcher.run(url, timeout: timeout)
    }

    private func run(_ url: URL, timeout: TimeInterval) async throws -> (title: String, text: String) {
        guard let scriptURL = Bundle.main.url(forResource: "Preprocess", withExtension: "js"),
              let script = try? String(contentsOf: scriptURL, encoding: .utf8) else {
            throw Failure("The page reader is missing from the app.")
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .all
        let web = WKWebView(frame: CGRect(x: -2000, y: 0, width: 390, height: 844), configuration: config)
        web.navigationDelegate = self
        web.alpha = 0.01
        // Attached to a window so the page lays out as it would on screen.
        if let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first {
            window.addSubview(web)
        }
        self.web = web

        let timer = Task { [weak self] in
            try await Task.sleep(for: .seconds(timeout))
            self?.finishLoad(Failure("The page took too long to load."))
        }
        defer { timer.cancel() }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            loaded = c
            web.load(URLRequest(url: url))
        }
        // Give scripted pages a moment to render their text.
        try await Task.sleep(for: .milliseconds(800))
        _ = try await web.evaluateJavaScript(script + "\n;0")
        guard let page = try await web.evaluateJavaScript("TalkToMePage.read()") as? [String: Any] else {
            throw Failure("Couldn’t read the page.")
        }
        let text = (page["article"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 200 else {
            throw Failure("No readable text found. The page may need a login. Open it in Safari and share it or a selection from there.")
        }
        return (page["title"] as? String ?? "", text)
    }

    private func finishLoad(_ error: Error?) {
        guard let c = loaded else { return }
        loaded = nil
        if let error { c.resume(throwing: error) } else { c.resume() }
    }

    private func tearDown() {
        web?.stopLoading()
        web?.removeFromSuperview()
        web = nil
        finishLoad(CancellationError())
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in self.finishLoad(nil) }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.finishLoad(error) }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.finishLoad(error) }
    }

    nonisolated func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if let http = navigationResponse.response as? HTTPURLResponse, http.statusCode >= 400, navigationResponse.isForMainFrame {
            let code = http.statusCode
            Task { @MainActor in
                self.finishLoad(Failure(code == 401 || code == 403 ? "The page needs a login." : "The site returned error \(code)."))
            }
            return .cancel
        }
        return .allow
    }
}
