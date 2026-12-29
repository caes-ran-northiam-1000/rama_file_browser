import SwiftUI
import WebKit

struct GitHighlightedDiffView: NSViewRepresentable {
    let diff: String
    let filePath: String?
    let colorScheme: ColorScheme

    func makeCoordinator() -> GitHighlightedDiffCoordinator { GitHighlightedDiffCoordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let webView = WKWebView()
        webView.navigationDelegate = context.coordinator
        webView.loadHTMLString(Self.html, baseURL: Bundle.main.resourceURL)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.update(webView, diff: diff, filePath: filePath, colorScheme: colorScheme)
    }

    private static let html = #"""
    <!doctype html>
    <html>
    <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width, initial-scale=1">
      <style>
        * { box-sizing: border-box; }
        html, body { margin: 0; min-height: 100%; }
        body {
          --background: #ffffff; --foreground: #1f2328; --muted: #59636e;
          --hunk: #ddf4ff; --added: rgba(46,160,67,.13); --removed: rgba(248,81,73,.14);
          background: var(--background); color: var(--foreground);
          font: 12px ui-monospace, SFMono-Regular, Menlo, monospace;
        }
        body[data-theme="dark"] {
          --background: #0d1117; --foreground: #e6edf3; --muted: #8b949e;
          --hunk: #121d2f; --added: rgba(46,160,67,.2); --removed: rgba(248,81,73,.2);
        }
        #diff { min-width: max-content; padding: 8px 0; }
        .line { display:flex; min-height:1.55em; white-space:pre; }
        .marker { flex:0 0 2.2em; padding-left:.7em; color:var(--muted); user-select:none; }
        .code { padding-right:1em; }
        .add { background:var(--added); }
        .remove { background:var(--removed); }
        .meta { color:var(--muted); }
        .hunk { color:#0969da; background:var(--hunk); }
        body[data-theme="dark"] .hunk { color:#79c0ff; }
        .fallback { padding:12px; color:var(--muted); white-space:normal; line-height:1.5; }
        pre { white-space:pre; font:inherit; margin:0; padding:8px; }
      </style>
      <script src="diff-highlighter.js"></script>
    </head>
    <body data-theme="light"><main id="diff"></main></body>
    </html>
    """#
}

final class GitHighlightedDiffCoordinator: NSObject, WKNavigationDelegate {
    private struct Payload: Equatable {
        let diff: String
        let filePath: String?
        let theme: String
    }

    private var latestPayload: Payload?
    private var renderedPayload: Payload?
    private var latestNotice: String?
    private var renderedNotice: String?
    private var pageLoaded = false

    func update(_ webView: WKWebView, diff: String, filePath: String?, colorScheme: ColorScheme) {
        let assessment = GitDiffPolicy.assess(diff)
        latestNotice = assessment.notice
        latestPayload = assessment.notice == nil
            ? Payload(diff: diff, filePath: filePath, theme: colorScheme == .dark ? "dark" : "light")
            : nil
        renderIfNeeded(in: webView)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageLoaded = true
        renderIfNeeded(in: webView)
    }

    private func renderIfNeeded(in webView: WKWebView) {
        guard pageLoaded else { return }
        if let notice = latestNotice {
            guard notice != renderedNotice else { return }
            renderedNotice = notice
            renderedPayload = nil
            webView.callAsyncJavaScript(
                "const node = document.getElementById('diff'); node.className = 'fallback'; node.textContent = message;",
                arguments: ["message": notice],
                in: nil,
                in: .page
            ) { result in
                if case .failure(let error) = result {
                    NSLog("Git diff fallback could not be displayed: %@", error.localizedDescription)
                }
            }
            return
        }
        guard let payload = latestPayload, payload != renderedPayload else { return }
        renderedNotice = nil
        renderedPayload = payload
        webView.callAsyncJavaScript(
            "await window.rbwmRenderDiff(diff, filePath, colorScheme)",
            arguments: [
                "diff": payload.diff,
                "filePath": payload.filePath ?? "",
                "colorScheme": payload.theme
            ],
            in: nil,
            in: .page
        ) { result in
            if case .failure(let error) = result {
                NSLog("Shiki Git diff rendering failed: %@", error.localizedDescription)
            }
        }
    }
}
