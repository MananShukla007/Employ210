//
//  ProgressWebView.swift
//  Employ210
//
//  WKWebView wrapper for the bundled progress3d.html. Loads only that file;
//  every other navigation (links, window.open, redirects) is cancelled.
//

import SwiftUI
import WebKit

enum ProgressPage {
    static let backgroundHex = UIColor(red: 0x0b / 255, green: 0x16 / 255, blue: 0x22 / 255, alpha: 1)

    /// The bundled page. `demo` (DEBUG builds only) appends ?demo.
    static func url(demo: Bool = false) -> URL? {
        guard let base = Bundle.main.url(forResource: "progress3d", withExtension: "html") else { return nil }
        #if DEBUG
        if demo {
            var c = URLComponents(url: base, resolvingAgainstBaseURL: false)
            c?.query = "demo"
            return c?.url ?? base
        }
        #endif
        return base
    }
}

enum ProgressNavigationPolicy {
    /// Allows only the bundled file itself (query string ignored, so ?demo works).
    static func allows(_ url: URL?, bundledFile: URL?) -> Bool {
        guard let url, let bundledFile, url.isFileURL else { return false }
        return url.standardizedFileURL.path == bundledFile.standardizedFileURL.path
    }
}

/// Avoids WKUserContentController retaining the coordinator.
private final class WeakMessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        target?.userContentController(c, didReceive: m)
    }
}

struct ProgressWebView: UIViewRepresentable {
    let model: TraineeProgressModel
    var demo: Bool = false

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(WeakMessageProxy(context.coordinator), name: "progress")

        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = ProgressPage.backgroundHex
        web.scrollView.backgroundColor = ProgressPage.backgroundHex
        web.underPageBackgroundColor = ProgressPage.backgroundHex
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        #if DEBUG
        web.isInspectable = true
        #endif

        context.coordinator.bundledFile = ProgressPage.url()
        model.attach(web)
        if let url = ProgressPage.url(demo: demo), let root = Bundle.main.resourceURL {
            web.loadFileURL(url, allowingReadAccessTo: root)
        } else {
            model.pageMissing()
        }
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "progress")
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        let model: TraineeProgressModel
        var bundledFile: URL?
        init(model: TraineeProgressModel) { self.model = model }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let ok = ProgressNavigationPolicy.allows(action.request.url, bundledFile: bundledFile)
            decisionHandler(ok ? .allow : .cancel)
        }

        // window.open and target=_blank: never open anything.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? { nil }

        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let webgl = ProgressReadyMessage.parse(message.body) else { return }
            Task { @MainActor in model.handleReady(webgl: webgl) }
        }
    }
}
