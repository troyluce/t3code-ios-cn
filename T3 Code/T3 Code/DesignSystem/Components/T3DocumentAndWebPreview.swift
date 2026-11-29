import AVFoundation
import AVKit
import CoreGraphics
import Foundation
import Observation
import PDFKit
import QuickLook
import SafariServices
import SwiftUI
import UIKit
import WebKit

// MARK: - Weak WKScriptMessageHandler Relay (Prevents WKUserContentController Retain Cycles)

private final class WeakScriptMessageRelay: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

// MARK: - Theme CSS Variable Injector for `html_render` & MCP Apps

enum T3HtmlRenderThemePayload {
    static func themeDictionary(isDark: Bool) -> [String: Any] {
        let vars: [String: String]
        if isDark {
            vars = [
                "--background": "#111215",
                "--foreground": "#f4f4f5",
                "--muted": "#1e2026",
                "--muted-foreground": "#a1a1aa",
                "--card": "#18191e",
                "--card-foreground": "#f4f4f5",
                "--popover": "#18191e",
                "--popover-foreground": "#f4f4f5",
                "--secondary": "#23252c",
                "--secondary-foreground": "#e4e4e7",
                "--border": "#2c2f38",
                "--ring": "#3b82f6",
                "--primary": "#3b82f6",
                "--primary-foreground": "#ffffff",
                "--accent": "#3b82f6",
                "--accent-foreground": "#ffffff",
                "--accent-surface": "rgba(59,130,246,0.16)",
                "--destructive": "#ef4444",
                "--destructive-foreground": "#fca5a5",
                "--destructive-surface": "rgba(239,68,68,0.16)",
                "--warning": "#f59e0b",
                "--warning-foreground": "#fcd34d",
                "--warning-surface": "rgba(245,158,11,0.16)",
                "--success": "#10b981",
                "--success-foreground": "#34d399",
                "--info": "#3b82f6",
                "--info-foreground": "#60a5fa",
                "--code-background": "#16181d",
                "--chart-1": "#2dd4bf",
                "--chart-2": "#fbbf24",
                "--chart-3": "#c084fc",
                "--chart-4": "#fb7185",
                "--chart-5": "#a3e635",
                "--chart-6": "#60a5fa",
                "--radius": "10px",
                "--font-sans": "-apple-system, BlinkMacSystemFont, \"PingFang SC\", system-ui, sans-serif",
                "--font-mono": "\"SF Mono\", Menlo, Consolas, monospace"
            ]
        } else {
            vars = [
                "--background": "#ffffff",
                "--foreground": "#18181b",
                "--muted": "#f4f4f5",
                "--muted-foreground": "#71717a",
                "--card": "#f9fafb",
                "--card-foreground": "#18181b",
                "--popover": "#ffffff",
                "--popover-foreground": "#18181b",
                "--secondary": "#f4f4f5",
                "--secondary-foreground": "#27272a",
                "--border": "#e4e4e7",
                "--ring": "#2563eb",
                "--primary": "#2563eb",
                "--primary-foreground": "#ffffff",
                "--accent": "#2563eb",
                "--accent-foreground": "#ffffff",
                "--accent-surface": "rgba(37,99,235,0.12)",
                "--destructive": "#dc2626",
                "--destructive-foreground": "#b91c1c",
                "--destructive-surface": "rgba(220,38,38,0.10)",
                "--warning": "#d97706",
                "--warning-foreground": "#b45309",
                "--warning-surface": "rgba(217,119,6,0.12)",
                "--success": "#10b981",
                "--success-foreground": "#047857",
                "--info": "#3b82f6",
                "--info-foreground": "#1d4ed8",
                "--code-background": "#f4f4f5",
                "--chart-1": "#0d9488",
                "--chart-2": "#d97706",
                "--chart-3": "#9333ea",
                "--chart-4": "#e11d48",
                "--chart-5": "#65a30d",
                "--chart-6": "#2563eb",
                "--radius": "10px",
                "--font-sans": "-apple-system, BlinkMacSystemFont, \"PingFang SC\", system-ui, sans-serif",
                "--font-mono": "\"SF Mono\", Menlo, Consolas, monospace"
            ]
        }
        return [
            "appearance": isDark ? "dark" : "light",
            "variables": vars
        ]
    }

    static func appendThemeFragment(to baseURL: URL, isDark: Bool, containScroll: Bool) -> URL {
        let dict = themeDictionary(isDark: isDark)
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let jsonStr = String(data: data, encoding: .utf8) else {
            return baseURL
        }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = jsonStr.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        var raw = baseURL.absoluteString
        if let hashIdx = raw.firstIndex(of: "#") {
            raw = String(raw[..<hashIdx])
        }
        var fragment = "t3-theme=\(encoded)"
        if containScroll {
            fragment += "&t3-contain-scroll"
        }
        return URL(string: "\(raw)#\(fragment)") ?? baseURL
    }

    static func fallbackVariablesCSS(isDark: Bool) -> String {
        let dict = themeDictionary(isDark: isDark)
        let vars = (dict["variables"] as? [String: String]) ?? [:]
        let decls = vars.map { "\($0.key):\($0.value);" }.sorted().joined()
        let scheme = isDark ? "dark" : "light"
        return ":root{color-scheme:\(scheme);\(decls)}"
    }
}

// MARK: - Observable Web Navigation Controller

@Observable
final class T3WebNavigationController {
    var currentURLString: String = ""
    var pageTitle: String = ""
    var isLoading: Bool = false
    var estimatedProgress: Double = 0
    var canGoBack: Bool = false
    var canGoForward: Bool = false
    var loadError: String?
    fileprivate weak var webView: WKWebView?

    func load(_ url: URL) {
        loadError = nil
        currentURLString = url.absoluteString
        webView?.load(URLRequest(url: url))
    }

    func goBack() {
        webView?.goBack()
    }

    func goForward() {
        webView?.goForward()
    }

    func reload() {
        loadError = nil
        if webView?.url != nil {
            webView?.reload()
        } else if let url = URL(string: currentURLString) {
            webView?.load(URLRequest(url: url))
        }
    }
}

// MARK: - Interactive WKWebView Surface (URL or HTML String)

struct T3InteractiveWebSurface: UIViewRepresentable {
    enum Source: Equatable {
        case remoteURL(URL)
        case htmlString(html: String, baseURL: URL?)
    }

    let source: Source
    var controller: T3WebNavigationController? = nil
    var injectT3Theme: Bool = false
    var isDark: Bool = true
    var allowScrolling: Bool = true
    var onMeasuredHeight: ((CGFloat) -> Void)? = nil
    var onOpenPDFURL: ((URL) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        if injectT3Theme {
            let css = T3HtmlRenderThemePayload.fallbackVariablesCSS(isDark: isDark)
            let escapedCSS = css.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
            let themeJS = """
            (function(){
              if (!document.getElementById('t3-ios-theme-fallback')) {
                var s = document.createElement('style');
                s.id = 't3-ios-theme-fallback';
                s.textContent = '\(escapedCSS)';
                (document.head || document.documentElement).prepend(s);
              }
            })();
            """
            config.userContentController.addUserScript(
                WKUserScript(source: themeJS, injectionTime: .atDocumentStart, forMainFrameOnly: false)
            )
        }

        if onMeasuredHeight != nil {
            let relay = WeakScriptMessageRelay(target: context.coordinator)
            config.userContentController.add(relay, name: "t3Height")
            let heightJS = """
            (function(){
              var lastH = 0;
              function postH() {
                var d = document.documentElement, b = document.body;
                var h = Math.ceil(Math.max(d ? d.scrollHeight : 0, b ? b.scrollHeight : 0));
                if (h > 0 && Math.abs(h - lastH) > 2) {
                  lastH = h;
                  if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.t3Height) {
                    window.webkit.messageHandlers.t3Height.postMessage(h);
                  }
                }
              }
              window.addEventListener('load', postH);
              window.addEventListener('resize', postH);
              if (window.ResizeObserver) {
                var ro = new ResizeObserver(postH);
                if (document.documentElement) ro.observe(document.documentElement);
              }
              setTimeout(postH, 120);
              setTimeout(postH, 500);
            })();
            """
            config.userContentController.addUserScript(
                WKUserScript(source: heightJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
            )
        }

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = allowScrolling
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = allowScrolling
        webView.scrollView.contentInsetAdjustmentBehavior = allowScrolling ? .automatic : .never

        context.coordinator.attachObservers(to: webView)
        controller?.webView = webView
        context.coordinator.loadedSource = source
        loadSource(source, into: webView)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.parent = self
        controller?.webView = uiView
        if uiView.scrollView.isScrollEnabled != allowScrolling {
            uiView.scrollView.isScrollEnabled = allowScrolling
        }
        if context.coordinator.loadedSource != source {
            context.coordinator.loadedSource = source
            loadSource(source, into: uiView)
        }
    }

    private func loadSource(_ src: Source, into webView: WKWebView) {
        switch src {
        case .remoteURL(let url):
            controller?.currentURLString = url.absoluteString
            webView.load(URLRequest(url: url))
        case .htmlString(let html, let baseURL):
            webView.loadHTMLString(html, baseURL: baseURL)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        var parent: T3InteractiveWebSurface
        var loadedSource: Source?
        private var observations: [NSKeyValueObservation] = []

        init(parent: T3InteractiveWebSurface) {
            self.parent = parent
        }

        func attachObservers(to webView: WKWebView) {
            observations.removeAll()
            observations.append(webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
                self?.parent.controller?.estimatedProgress = wv.estimatedProgress
            })
            observations.append(webView.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in
                self?.parent.controller?.canGoBack = wv.canGoBack
            })
            observations.append(webView.observe(\.canGoForward, options: [.new]) { [weak self] wv, _ in
                self?.parent.controller?.canGoForward = wv.canGoForward
            })
            observations.append(webView.observe(\.title, options: [.new]) { [weak self] wv, _ in
                if let t = wv.title, !t.isEmpty {
                    self?.parent.controller?.pageTitle = t
                }
            })
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "t3Height" else { return }
            let rawHeight: CGFloat?
            if let num = message.body as? NSNumber {
                rawHeight = CGFloat(truncating: num)
            } else if let d = message.body as? Double {
                rawHeight = CGFloat(d)
            } else {
                rawHeight = nil
            }
            if let h = rawHeight, h > 0 {
                parent.onMeasuredHeight?(h)
            }
        }

        @MainActor
        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            if let url = navigationAction.request.url,
               navigationAction.targetFrame?.isMainFrame != false,
               url.pathExtension.lowercased() == "pdf",
               let onOpenPDFURL = parent.onOpenPDFURL {
                onOpenPDFURL(url)
                return .cancel
            }
            return .allow
        }

        func webView(_ webView: WKWebView,
                     createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            // Load target="_blank" popup links inside the active web view
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                webView.load(URLRequest(url: url))
            }
            return nil
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            parent.controller?.isLoading = true
            parent.controller?.loadError = nil
            if let current = webView.url?.absoluteString, !current.isEmpty {
                parent.controller?.currentURLString = current
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.controller?.isLoading = false
            if let current = webView.url?.absoluteString, !current.isEmpty {
                parent.controller?.currentURLString = current
            }
            if let title = webView.title, !title.isEmpty {
                parent.controller?.pageTitle = title
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            handleError(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            handleError(error)
        }

        private func handleError(_ error: any Error) {
            parent.controller?.isLoading = false
            let nsErr = error as NSError
            if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
                return
            }
            parent.controller?.loadError = error.localizedDescription
        }
    }
}

// MARK: - Full-Featured In-App Browser Sheet (Supports Remote Host Port Mapping)

struct T3WebBrowserSheet: View {
    @Environment(AppEnvironment.self) private var env: AppEnvironment?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let initialURL: URL
    var initialTitle: String? = nil

    @State private var nav = T3WebNavigationController()
    @State private var addressInput: String = ""
    @State private var activeURL: URL
    @State private var remoteServerURL: URL?
    @State private var useRemoteHostMapping: Bool = true
    @State private var linkedPDFURL: URL?
    @State private var showSafariSheet: Bool = false

    init(initialURL: URL, initialTitle: String? = nil) {
        self.initialURL = initialURL
        self.initialTitle = initialTitle
        _activeURL = State(initialValue: initialURL)
        _addressInput = State(initialValue: initialURL.absoluteString)
    }

    private var canRewriteLoopback: Bool {
        MarkdownLinkClassifier.rewriteLoopbackURL(initialURL, remoteServerURL: remoteServerURL) != nil
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                addressChromeBar

                if canRewriteLoopback, let remoteHost = remoteServerURL?.host {
                    loopbackMappingBanner(remoteHost: remoteHost)
                }

                if nav.isLoading && nav.estimatedProgress > 0 && nav.estimatedProgress < 1 {
                    ProgressView(value: nav.estimatedProgress, total: 1.0)
                        .progressViewStyle(.linear)
                        .tint(T3Color.primary)
                }

                ZStack {
                    T3InteractiveWebSurface(
                        source: .remoteURL(activeURL),
                        controller: nav,
                        injectT3Theme: false,
                        isDark: colorScheme == .dark,
                        allowScrolling: true,
                        onOpenPDFURL: { pdfURL in
                            linkedPDFURL = pdfURL
                        }
                    )

                    if let err = nav.loadError {
                        VStack(spacing: T3Spacing.md) {
                            Image(systemName: "wifi.exclamationmark")
                                .font(.system(size: 32))
                                .foregroundStyle(T3Color.warning)
                            Text("无法打开该网页")
                                .font(T3Typography.bodyEmphasis)
                                .foregroundStyle(T3Color.textPrimary)
                            Text(err)
                                .font(T3Typography.footnote)
                                .foregroundStyle(T3Color.textSecondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, T3Spacing.xl)
                            Button("重试加载") {
                                nav.reload()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                        .padding(T3Spacing.xl)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(T3Color.surfaceGrouped)
                    }
                }
            }
            .background(T3Color.surfaceGrouped)
            .navigationTitle(nav.pageTitle.isEmpty ? (initialTitle ?? "网页预览") : nav.pageTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button {
                        nav.goBack()
                    } label: {
                        Image(systemName: "chevron.backward")
                    }
                    .disabled(!nav.canGoBack)

                    Button {
                        nav.goForward()
                    } label: {
                        Image(systemName: "chevron.forward")
                    }
                    .disabled(!nav.canGoForward)
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            nav.reload()
                        } label: {
                            Label("刷新页面", systemImage: "arrow.clockwise")
                        }
                        Button {
                            UIPasteboard.general.string = nav.currentURLString.isEmpty ? activeURL.absoluteString : nav.currentURLString
                        } label: {
                            Label("复制链接", systemImage: "doc.on.doc")
                        }
                        if let currentURL = URL(string: nav.currentURLString.isEmpty ? activeURL.absoluteString : nav.currentURLString),
                           ["http", "https"].contains(currentURL.scheme?.lowercased() ?? "") {
                            Button {
                                showSafariSheet = true
                            } label: {
                                Label("使用 Safari 视图打开", systemImage: "safari")
                            }
                            ShareLink(item: currentURL) {
                                Label("分享链接", systemImage: "square.and.arrow.up")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }

                    Button("完成") { dismiss() }
                }
            }
            .task {
                if let client = env?.client {
                    let srv = await client.currentServerBaseURL()
                    remoteServerURL = srv
                    if useRemoteHostMapping,
                       let rewritten = MarkdownLinkClassifier.rewriteLoopbackURL(initialURL, remoteServerURL: srv) {
                        activeURL = rewritten
                        addressInput = rewritten.absoluteString
                    }
                }
            }
            .onChange(of: nav.currentURLString) { _, newValue in
                if !newValue.isEmpty {
                    addressInput = newValue
                }
            }
            .sheet(item: Binding(
                get: { linkedPDFURL.map { IdentifiableURL(url: $0) } },
                set: { linkedPDFURL = $0?.url }
            )) { item in
                RemotePDFPreviewSheet(url: item.url)
            }
            .sheet(isPresented: $showSafariSheet) {
                if let currentURL = URL(string: nav.currentURLString.isEmpty ? activeURL.absoluteString : nav.currentURLString),
                   ["http", "https"].contains(currentURL.scheme?.lowercased() ?? "") {
                    SafariControllerRepresentable(url: currentURL)
                        .ignoresSafeArea()
                }
            }
        }
    }

    private var addressChromeBar: some View {
        HStack(spacing: 8) {
            Image(systemName: activeURL.scheme == "https" ? "lock.fill" : "globe")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(T3Color.textTertiary)

            TextField("输入 http:// 或 https:// 网址", text: $addressInput)
                .font(.system(size: 13, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .submitLabel(.go)
                .onSubmit {
                    navigateToTypedAddress()
                }

            if nav.isLoading {
                ProgressView().controlSize(.mini)
            } else {
                Button {
                    nav.reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(T3Color.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(T3Color.surfaceMuted, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, T3Spacing.md)
        .padding(.vertical, 6)
    }

    private func loopbackMappingBanner(remoteHost: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "network")
                .font(.system(size: 12))
                .foregroundStyle(T3Color.primary)
            Text(useRemoteHostMapping ? "已自动映射至远程服务器 \(remoteHost)" : "当前访问 iOS 设备本机 localhost")
                .font(T3Typography.caption)
                .foregroundStyle(T3Color.textSecondary)
                .lineLimit(1)
            Spacer()
            Button(useRemoteHostMapping ? "切回 localhost" : "映射远程主机") {
                useRemoteHostMapping.toggle()
                if useRemoteHostMapping,
                   let mapped = MarkdownLinkClassifier.rewriteLoopbackURL(initialURL, remoteServerURL: remoteServerURL) {
                    activeURL = mapped
                    addressInput = mapped.absoluteString
                } else {
                    activeURL = initialURL
                    addressInput = initialURL.absoluteString
                }
            }
            .font(T3Typography.caption.weight(.semibold))
            .foregroundStyle(T3Color.primary)
        }
        .padding(.horizontal, T3Spacing.md)
        .padding(.vertical, 5)
        .background(T3Color.primary.opacity(0.08))
    }

    private func navigateToTypedAddress() {
        var raw = addressInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        if !raw.lowercased().hasPrefix("http://") && !raw.lowercased().hasPrefix("https://") {
            raw = "http://" + raw
        }
        if let parsed = URL(string: raw) {
            if useRemoteHostMapping,
               let mapped = MarkdownLinkClassifier.rewriteLoopbackURL(parsed, remoteServerURL: remoteServerURL) {
                activeURL = mapped
                addressInput = mapped.absoluteString
                nav.load(mapped)
            } else {
                activeURL = parsed
                nav.load(parsed)
            }
        }
    }
}

private struct IdentifiableURL: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

private struct SafariControllerRepresentable: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}

// MARK: - Inline `html_render` & `t3McpApp` Interactive Card (Android HtmlRenderWebView / McpAppWebView Parity)

struct T3InlineHtmlRenderCard: View {
    enum Mode: Equatable {
        case htmlRender(HtmlRenderDescriptor)
        case mcpApp(McpAppDescriptor)

        var title: String {
            switch self {
            case .htmlRender(let r): r.title
            case .mcpApp(let app): app.displayTitle
            }
        }

        var defaultHeight: CGFloat {
            switch self {
            case .htmlRender(let r): CGFloat(min(720, r.clampedHeight))
            case .mcpApp: 320
            }
        }

        var cacheKey: String {
            switch self {
            case .htmlRender(let r): "hr:\(r.attachmentId)"
            case .mcpApp(let app): "mcp:\(app.attachmentId)"
            }
        }
    }

    @Environment(AppEnvironment.self) private var env: AppEnvironment?
    @Environment(\.colorScheme) private var colorScheme
    let mode: Mode

    @State private var resolvedURL: URL?
    @State private var measuredHeight: CGFloat?
    @State private var errorMessage: String?
    @State private var retryCount: Int = 0
    @State private var showFullScreen: Bool = false

    private var effectiveHeight: CGFloat {
        if let measured = measuredHeight {
            return min(760, max(96, measured))
        }
        return mode.defaultHeight
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "macwindow")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(T3Color.primary)
                Text(mode.title)
                    .font(T3Typography.caption.weight(.semibold))
                    .foregroundStyle(T3Color.textSecondary)
                    .lineLimit(1)
                Spacer()
                if resolvedURL != nil {
                    Button {
                        showFullScreen = true
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 10, weight: .semibold))
                            Text("全屏预览")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(T3Color.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(T3Color.primary.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            ZStack {
                if let url = resolvedURL {
                    let themedURL = T3HtmlRenderThemePayload.appendThemeFragment(
                        to: url,
                        isDark: colorScheme == .dark,
                        containScroll: true
                    )
                    T3InteractiveWebSurface(
                        source: .remoteURL(themedURL),
                        injectT3Theme: true,
                        isDark: colorScheme == .dark,
                        allowScrolling: (measuredHeight ?? 0) > 760,
                        onMeasuredHeight: { h in
                            measuredHeight = h
                        }
                    )
                    .frame(height: effectiveHeight)
                } else if let errorMessage {
                    Button {
                        retryCount += 1
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle")
                                .foregroundStyle(T3Color.warning)
                            Text("页面加载失败 · 轻点重试")
                                .font(T3Typography.caption.weight(.medium))
                                .foregroundStyle(T3Color.textSecondary)
                            Text(errorMessage)
                                .font(.system(size: 10))
                                .foregroundStyle(T3Color.textTertiary)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 120)
                    }
                    .buttonStyle(.plain)
                } else {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在加载交互视图…")
                            .font(T3Typography.caption)
                            .foregroundStyle(T3Color.textTertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 140)
                }
            }
            .background(T3Color.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                    .stroke(T3Color.separator, lineWidth: 0.5)
            )
        }
        .task(id: "\(mode.cacheKey)|\(retryCount)|\(env?.connectionStatus == .connected)") {
            await mintSignedURL()
        }
        .sheet(isPresented: $showFullScreen) {
            if let url = resolvedURL {
                let fullURL = T3HtmlRenderThemePayload.appendThemeFragment(
                    to: url,
                    isDark: colorScheme == .dark,
                    containScroll: false
                )
                NavigationStack {
                    T3InteractiveWebSurface(
                        source: .remoteURL(fullURL),
                        injectT3Theme: true,
                        isDark: colorScheme == .dark,
                        allowScrolling: true
                    )
                    .background(T3Color.surfaceGrouped)
                    .navigationTitle(mode.title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showFullScreen = false }
                        }
                    }
                }
            }
        }
    }

    private func mintSignedURL() async {
        guard let client = env?.client else { return }
        await MainActor.run {
            errorMessage = nil
        }
        do {
            let signed: URL
            switch mode {
            case .htmlRender(let render):
                signed = try await client.createHtmlRenderAssetURL(render)
            case .mcpApp(let app):
                signed = try await client.createMcpAppAssetURL(app)
            }
            await MainActor.run {
                resolvedURL = signed
            }
        } catch {
            await MainActor.run {
                errorMessage = ChineseLocalization.errorDescription(error)
            }
        }
    }
}

// MARK: - Native PDFKit Document Viewer (iOS 17+)

struct T3PDFPreviewView: UIViewRepresentable {
    let data: Data

    func makeUIView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.backgroundColor = .secondarySystemBackground
        pdfView.document = PDFDocument(data: data)
        return pdfView
    }

    func updateUIView(_ uiView: PDFView, context: Context) {
        if uiView.document == nil {
            uiView.document = PDFDocument(data: data)
            uiView.autoScales = true
        }
    }
}

private struct RemotePDFPreviewSheet: View {
    @Environment(AppEnvironment.self) private var env: AppEnvironment?
    @Environment(\.dismiss) private var dismiss
    let url: URL

    @State private var pdfData: Data?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if let pdfData {
                    T3PDFPreviewView(data: pdfData)
                } else if let errorMessage {
                    Text(errorMessage)
                        .font(T3Typography.footnote)
                        .foregroundStyle(T3Color.danger)
                        .padding()
                } else {
                    ProgressView("正在加载 PDF 文档…")
                }
            }
            .navigationTitle(url.lastPathComponent.isEmpty ? "PDF 预览" : url.lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                do {
                    if let client = env?.client {
                        pdfData = try await client.downloadAssetBytes(from: url, includeBearerAuth: false)
                    } else {
                        let (data, _) = try await URLSession.shared.data(from: url)
                        pdfData = data
                    }
                } catch {
                    errorMessage = ChineseLocalization.errorDescription(error)
                }
            }
        }
    }
}

// MARK: - Native QuickLook Rich Document Viewer (.docx, .xlsx, .pptx, .doc, .xls, .ppt, .rtf, .pages, .numbers, .key, .zip)

struct T3QuickLookPreviewView: UIViewControllerRepresentable {
    let fileURL: URL

    func makeCoordinator() -> Coordinator {
        Coordinator(fileURL: fileURL)
    }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: QLPreviewController, context: Context) {
        if context.coordinator.fileURL != fileURL {
            context.coordinator.fileURL = fileURL
            uiViewController.reloadData()
        }
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var fileURL: URL

        init(fileURL: URL) {
            self.fileURL = fileURL
        }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
            1
        }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
            fileURL as NSURL
        }
    }
}

// MARK: - Native Video & Audio Media Player (iOS 17 AVKit)

struct T3MediaPlayerView: View {
    let mediaURL: URL
    let fileName: String
    let isAudioOnly: Bool

    @State private var player: AVPlayer?

    var body: some View {
        VStack(spacing: T3Spacing.lg) {
            if isAudioOnly {
                VStack(spacing: T3Spacing.sm) {
                    Image(systemName: "waveform.circle.fill")
                        .font(.system(size: 56))
                        .foregroundStyle(T3Color.primary)
                    Text(fileName)
                        .font(T3Typography.bodyEmphasis)
                        .foregroundStyle(T3Color.textPrimary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, T3Spacing.xl)
            }

            if let player {
                VideoPlayer(player: player)
                    .frame(maxWidth: .infinity)
                    .frame(height: isAudioOnly ? 120 : 320)
                    .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
                    .padding(.horizontal, isAudioOnly ? T3Spacing.lg : 0)
            } else {
                ProgressView("正在准备媒体播放器…")
            }

            if isAudioOnly {
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if player == nil {
                player = AVPlayer(url: mediaURL)
            }
        }
        .onDisappear {
            player?.pause()
        }
    }
}

// MARK: - Mermaid Diagram Web Renderer

struct T3MermaidDiagramView: View {
    @Environment(\.colorScheme) private var colorScheme
    let mermaidSource: String

    var body: some View {
        T3InteractiveWebSurface(
            source: .htmlString(html: htmlDocument, baseURL: nil),
            injectT3Theme: false,
            isDark: colorScheme == .dark,
            allowScrolling: true
        )
    }

    private var htmlDocument: String {
        let escaped = mermaidSource
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        let theme = colorScheme == .dark ? "dark" : "default"
        let bg = colorScheme == .dark ? "#111215" : "#ffffff"
        let fg = colorScheme == .dark ? "#e4e4e7" : "#18181b"
        return """
        <!doctype html>
        <html>
        <head>
          <meta name="viewport" content="width=device-width, initial-scale=1.0">
          <style>
            body { margin: 0; padding: 16px; background: \(bg); color: \(fg); font-family: -apple-system, sans-serif; }
            .mermaid { display: flex; justify-content: center; }
            pre { white-space: pre-wrap; font-family: "SF Mono", Menlo, monospace; font-size: 12px; }
          </style>
        </head>
        <body>
          <pre class="mermaid">\(escaped)</pre>
          <script type="module">
            import mermaid from 'https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.esm.min.mjs';
            mermaid.initialize({ startOnLoad: true, theme: '\(theme)' });
          </script>
        </body>
        </html>
        """
    }
}

// MARK: - Universal Chat Attachment Preview Sheet (Replaces Share-Only Attachment Tap)

struct T3UniversalAttachmentPreviewSheet: View {
    @Environment(AppEnvironment.self) private var env: AppEnvironment?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let attachment: ChatImageAttachment
    var threadId: ThreadID? = nil
    var workspaceRoot: String? = nil

    @State private var isLoading: Bool = true
    @State private var errorMessage: String?
    @State private var rawBytes: Data?
    @State private var signedRemoteURL: URL?
    @State private var localTempFileURL: URL?
    @State private var decodedText: String?
    @State private var isTextTruncated: Bool = false
    @State private var showRenderedPreview: Bool = true
    @State private var didCopy: Bool = false
    @State private var retryToken: Int = 0

    private var fileName: String {
        attachment.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "attachment-\(attachment.id)"
            : (attachment.name as NSString).lastPathComponent
    }

    private var previewKind: DocumentPreviewKind {
        DocumentPreviewClassifier.classify(fileName: fileName, mimeType: attachment.mimeType)
    }

    private var supportsModeToggle: Bool {
        switch previewKind {
        case .html, .markdown, .tabular, .ipynb, .mermaid:
            return decodedText != nil
        default:
            return false
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if supportsModeToggle {
                    Picker("预览模式", selection: $showRenderedPreview) {
                        Text("渲染预览").tag(true)
                        Text("源码文本").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, T3Spacing.lg)
                    .padding(.vertical, T3Spacing.sm)
                }

                if isTextTruncated {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle")
                            .font(.caption)
                        Text("预览已截取前 1 MB 内容，点击右上角分享可导出完整文件。")
                            .font(T3Typography.caption)
                    }
                    .foregroundStyle(T3Color.warning)
                    .padding(.horizontal, T3Spacing.md)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(T3Color.warning.opacity(0.10))
                }

                contentBody
            }
            .background(T3Color.surfaceGrouped)
            .navigationTitle(fileName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if let decodedText {
                        Button {
                            UIPasteboard.general.string = decodedText
                            didCopy = true
                            Task {
                                try? await Task.sleep(nanoseconds: 1_500_000_000)
                                await MainActor.run { didCopy = false }
                            }
                        } label: {
                            Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                        }
                    }

                    if let localTempFileURL {
                        ShareLink(item: localTempFileURL) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel("分享或存储到文件")
                    }

                    Button("完成") { dismiss() }
                }
            }
            .task(id: retryToken) {
                await loadAttachmentPreview()
            }
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        if isLoading {
            ProgressView("正在加载文件预览…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage {
            VStack(spacing: T3Spacing.md) {
                Image(systemName: "doc.badge.exclamationmark")
                    .font(.system(size: 36))
                    .foregroundStyle(T3Color.warning)
                Text("无法加载附件预览")
                    .font(T3Typography.bodyEmphasis)
                Text(errorMessage)
                    .font(T3Typography.footnote)
                    .foregroundStyle(T3Color.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, T3Spacing.xl)
                Button("重试") { retryToken += 1 }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            switch previewKind {
            case .pdf:
                if let rawBytes {
                    T3PDFPreviewView(data: rawBytes)
                } else if let localTempFileURL {
                    T3QuickLookPreviewView(fileURL: localTempFileURL)
                }
            case .html:
                if showRenderedPreview {
                    if let signedRemoteURL {
                        T3InteractiveWebSurface(
                            source: .remoteURL(signedRemoteURL),
                            injectT3Theme: true,
                            isDark: colorScheme == .dark,
                            allowScrolling: true
                        )
                    } else if let decodedText {
                        T3InteractiveWebSurface(
                            source: .htmlString(html: decodedText, baseURL: nil),
                            injectT3Theme: true,
                            isDark: colorScheme == .dark,
                            allowScrolling: true
                        )
                    }
                } else if let decodedText {
                    T3PlainSourceCodeView(contents: decodedText, targetLine: nil)
                }
            case .markdown:
                if let decodedText {
                    if showRenderedPreview {
                        ScrollView {
                            MarkdownText(
                                source: decodedText,
                                threadId: threadId,
                                workspaceRoot: workspaceRoot
                            )
                            .padding(T3Spacing.lg)
                        }
                    } else {
                        T3PlainSourceCodeView(contents: decodedText, targetLine: nil)
                    }
                }
            case .ipynb:
                if showRenderedPreview, let rawBytes, let notebookMD = NotebookPreviewParser.renderMarkdown(from: rawBytes) {
                    ScrollView {
                        MarkdownText(
                            source: notebookMD,
                            threadId: threadId,
                            workspaceRoot: workspaceRoot
                        )
                        .padding(T3Spacing.lg)
                    }
                } else if let decodedText {
                    T3PlainSourceCodeView(contents: decodedText, targetLine: nil)
                }
            case .mermaid:
                if let decodedText {
                    if showRenderedPreview {
                        T3MermaidDiagramView(mermaidSource: decodedText)
                    } else {
                        T3PlainSourceCodeView(contents: decodedText, targetLine: nil)
                    }
                }
            case .tabular:
                if let decodedText {
                    if showRenderedPreview {
                        T3DelimitedTableView(
                            contents: decodedText,
                            delimiter: fileName.lowercased().hasSuffix(".tsv") ? "\t" : ","
                        )
                    } else {
                        T3PlainSourceCodeView(contents: decodedText, targetLine: nil)
                    }
                }
            case .officeOrRich, .archive:
                if let localTempFileURL {
                    T3QuickLookPreviewView(fileURL: localTempFileURL)
                        .ignoresSafeArea(edges: .bottom)
                }
            case .video, .audio:
                if let mediaURL = localTempFileURL ?? signedRemoteURL {
                    T3MediaPlayerView(
                        mediaURL: mediaURL,
                        fileName: fileName,
                        isAudioOnly: previewKind == .audio
                    )
                }
            case .image:
                if let rawBytes, let uiImage = UIImage(data: rawBytes) {
                    ScrollView([.horizontal, .vertical]) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFit()
                            .padding()
                    }
                } else if let decodedText, fileName.lowercased().hasSuffix(".svg") {
                    InlineHTMLWebView(html: decodedText)
                }
            case .text, .binary:
                if let decodedText {
                    T3PlainSourceCodeView(contents: decodedText, targetLine: nil)
                } else if let localTempFileURL {
                    T3QuickLookPreviewView(fileURL: localTempFileURL)
                        .ignoresSafeArea(edges: .bottom)
                }
            }
        }
    }

    private func loadAttachmentPreview() async {
        guard let client = env?.client else {
            await MainActor.run {
                errorMessage = "当前未连接到 T3 服务器。"
                isLoading = false
            }
            return
        }
        await MainActor.run {
            isLoading = true
            errorMessage = nil
        }
        do {
            if let remote = try? await client.createChatAttachmentSignedURL(attachment) {
                await MainActor.run { signedRemoteURL = remote }
            }
            let data = try await client.fetchChatAttachmentData(attachment)
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("t3-attachments", isDirectory: true)
            try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let tempURL = tempDir.appendingPathComponent(fileName)
            try? data.write(to: tempURL, options: .atomic)

            let decoded = MultiEncodingTextDecoder.decode(data)
            await MainActor.run {
                rawBytes = data
                localTempFileURL = tempURL
                decodedText = decoded?.text
                isTextTruncated = decoded?.truncated ?? false
                isLoading = false
            }
        } catch {
            await MainActor.run {
                errorMessage = ChineseLocalization.errorDescription(error)
                isLoading = false
            }
        }
    }
}

// MARK: - Shared Reusable Table & Numbered Source Views

struct T3DelimitedTableView: View {
    let contents: String
    let delimiter: Character

    var body: some View {
        let rows = contents
            .split(whereSeparator: \.isNewline)
            .prefix(200)
            .map { line in
                line.split(separator: delimiter, omittingEmptySubsequences: false).map(String.init)
            }
        ScrollView([.horizontal, .vertical]) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { rIdx, row in
                    HStack(spacing: 0) {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            Text(cell)
                                .font(rIdx == 0 ? T3Typography.caption.weight(.bold) : T3Typography.caption)
                                .foregroundStyle(rIdx == 0 ? T3Color.textPrimary : T3Color.textSecondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .frame(minWidth: 96, alignment: .leading)
                        }
                    }
                    .background(rIdx == 0 ? T3Color.surfaceMuted : Color.clear)
                    Divider().overlay(T3Color.separator)
                }
            }
            .padding(T3Spacing.md)
        }
    }
}

struct T3PlainSourceCodeView: View {
    let contents: String
    let targetLine: Int?

    var body: some View {
        let lines = contents.components(separatedBy: "\n")
        ScrollViewReader { proxy in
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                        let lineNo = idx + 1
                        let isHighlighted = (targetLine == lineNo)
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("\(lineNo)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(T3Color.textTertiary)
                                .frame(width: 42, alignment: .trailing)
                            Text(line.isEmpty ? " " : line)
                                .font(.system(.footnote, design: .monospaced))
                                .foregroundStyle(T3Color.textPrimary)
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, 1)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(isHighlighted ? T3Color.warning.opacity(0.22) : Color.clear)
                        .id(lineNo)
                    }
                }
                .padding(.vertical, T3Spacing.sm)
            }
            .onAppear {
                if let targetLine {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        withAnimation { proxy.scrollTo(targetLine, anchor: .center) }
                    }
                }
            }
        }
    }
}

// MARK: - Standalone Direct File Preview Sheet (Opened When Tapping Any File Link in Chat)

struct T3DirectFilePreviewSheet: View {
    @Environment(AppEnvironment.self) private var env: AppEnvironment?
    @Environment(\.dismiss) private var dismiss

    let threadId: ThreadID?
    let cwd: String
    let filePath: String
    var targetLine: Int? = nil
    var onBrowseFolder: (() -> Void)? = nil

    var body: some View {
        NavigationStack {
            WorkspaceFileDetailView(
                threadId: threadId,
                cwd: cwd,
                relativePath: filePath,
                targetLine: targetLine
            )
            .toolbar {
                if let onBrowseFolder, !cwd.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            dismiss()
                            onBrowseFolder()
                        } label: {
                            Label("目录", systemImage: "folder")
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .environment(env)
    }
}
