import Foundation
import SwiftUI
import UIKit
import WebKit

struct MarkdownText: View {
    @Environment(AppEnvironment.self) private var env: AppEnvironment?
    let source: String
    var baseFont: Font = T3Typography.body
    var secondaryColor: Color = T3Color.textSecondary
    var inlineCodeBackground: Color = T3Color.surfaceMuted
    var threadId: ThreadID? = nil
    var workspaceRoot: String? = nil
    var onOpenFileReference: ((String, Int?) -> Void)? = nil

    @State private var activeWebPreviewURL: URL?
    @State private var activeDirectFileTarget: DetectedFileReference?

    var body: some View {
        VStack(alignment: .leading, spacing: T3Spacing.sm) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            handleTappedLink(url)
        })
        .sheet(item: Binding(
            get: { activeWebPreviewURL.map { MarkdownPreviewURLItem(url: $0) } },
            set: { activeWebPreviewURL = $0?.url }
        )) { item in
            T3WebBrowserSheet(initialURL: item.url)
                .environment(env)
        }
        .sheet(item: $activeDirectFileTarget) { ref in
            T3DirectFilePreviewSheet(
                threadId: threadId,
                cwd: workspaceRoot ?? "",
                filePath: ref.path,
                targetLine: ref.line
            )
            .environment(env)
        }
    }

    private func handleTappedLink(_ url: URL) -> OpenURLAction.Result {
        guard let action = MarkdownLinkClassifier.classify(
            rawHref: url.absoluteString,
            workspaceRoot: workspaceRoot
        ) else {
            return .systemAction
        }
        switch action {
        case .workspaceFile(let path, let line):
            if let onOpenFileReference {
                onOpenFileReference(path, line)
            } else {
                activeDirectFileTarget = DetectedFileReference(path: path, line: line)
            }
            return .handled
        case .webURL(let targetURL, _):
            activeWebPreviewURL = targetURL
            return .handled
        case .threadConversation(let id):
            env?.navigateToThreadID(ThreadID(rawValue: id))
            return .handled
        case .systemExternal(let sysURL):
            return .systemAction(sysURL)
        }
    }

    private var blocks: [Block] {
        MarkdownBlockCache.blocks(for: source)
    }

    @ViewBuilder
    private func blockView(_ block: Block) -> some View {
        switch block {
        case .paragraph(let text):
            let inlineImages = MarkdownImageExtractor.extractAll(from: text)
            let cleaned = inlineImages.isEmpty
                ? text
                : MarkdownImageExtractor.stripImageTokens(from: text).trimmingCharacters(in: .whitespacesAndNewlines)
            VStack(alignment: .leading, spacing: 6) {
                if !cleaned.isEmpty {
                    paragraphText(cleaned)
                }
                ForEach(inlineImages) { desc in
                    T3MarkdownImageView(descriptor: desc, threadId: threadId, workspaceRoot: workspaceRoot)
                }
                fileReferenceChips(in: text)
            }
        case .image(let descriptor):
            T3MarkdownImageView(descriptor: descriptor, threadId: threadId, workspaceRoot: workspaceRoot)
        case .heading(let level, let text):
            paragraphText(text, font: headingFont(for: level), bold: true)
                .padding(.top, level <= 2 ? T3Spacing.xs : 0)
        case .code(let code, let language):
            CodeBlockView(code: code, language: language)
        case .table(let headers, let rows):
            MarkdownTableBlockView(headers: headers, rows: rows)
        case .bullet(let items):
            let combined = items.map(\.text).joined(separator: "\n")
            let inlineImages = MarkdownImageExtractor.extractAll(from: combined)
            let cleanedItems = inlineImages.isEmpty
                ? items
                : items.map { ListItem(depth: $0.depth, text: MarkdownImageExtractor.stripImageTokens(from: $0.text)) }
            VStack(alignment: .leading, spacing: 6) {
                ListBlockView(items: cleanedItems,
                              ordered: false,
                              baseFont: baseFont,
                              inlineBackground: inlineCodeBackground)
                ForEach(inlineImages) { desc in
                    T3MarkdownImageView(descriptor: desc, threadId: threadId, workspaceRoot: workspaceRoot)
                }
                fileReferenceChips(in: combined)
            }
        case .numbered(let items):
            let combined = items.map(\.text).joined(separator: "\n")
            let inlineImages = MarkdownImageExtractor.extractAll(from: combined)
            let cleanedItems = inlineImages.isEmpty
                ? items
                : items.map { ListItem(depth: $0.depth, text: MarkdownImageExtractor.stripImageTokens(from: $0.text)) }
            VStack(alignment: .leading, spacing: 6) {
                ListBlockView(items: cleanedItems,
                              ordered: true,
                              baseFont: baseFont,
                              inlineBackground: inlineCodeBackground)
                ForEach(inlineImages) { desc in
                    T3MarkdownImageView(descriptor: desc, threadId: threadId, workspaceRoot: workspaceRoot)
                }
                fileReferenceChips(in: combined)
            }
        case .quote(let lines):
            let combined = lines.joined(separator: "\n")
            let inlineImages = MarkdownImageExtractor.extractAll(from: combined)
            let cleanedLines = inlineImages.isEmpty
                ? lines
                : lines.map { MarkdownImageExtractor.stripImageTokens(from: $0) }
            VStack(alignment: .leading, spacing: 6) {
                QuoteBlockView(lines: cleanedLines,
                               baseFont: baseFont,
                               inlineBackground: inlineCodeBackground,
                               textColor: secondaryColor)
                ForEach(inlineImages) { desc in
                    T3MarkdownImageView(descriptor: desc, threadId: threadId, workspaceRoot: workspaceRoot)
                }
            }
        case .divider:
            Rectangle()
                .fill(T3Color.separator)
                .frame(height: 0.5)
                .padding(.vertical, T3Spacing.xs)
        }
    }

    @ViewBuilder
    private func fileReferenceChips(in raw: String) -> some View {
        let refs = InlineFileReferenceDetector.extract(from: raw, workspaceRoot: workspaceRoot)
        if !refs.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(refs) { ref in
                        Button {
                            if let onOpenFileReference {
                                onOpenFileReference(ref.path, ref.line)
                            } else {
                                activeDirectFileTarget = ref
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: ref.iconName)
                                    .font(.system(size: 10, weight: .semibold))
                                Text(ref.displayLabel)
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                            }
                            .foregroundStyle(T3Color.primary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(T3Color.primary.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func paragraphText(_ source: String,
                               font: Font? = nil,
                               bold: Bool = false) -> some View {
        Text(InlineMarkdown.attributed(source,
                                       inlineCodeBackground: inlineCodeBackground,
                                       boldAll: bold))
            .font(font ?? baseFont)
            .foregroundStyle(T3Color.textPrimary)
            .lineSpacing(3)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func headingFont(for level: Int) -> Font {
        switch level {
        case 1: return T3Typography.title
        case 2: return T3Typography.headline
        case 3: return T3Typography.bodyEmphasis
        default: return T3Typography.callout
        }
    }

    enum Block {
        case paragraph(String)
        case image(MarkdownImageDescriptor)
        case heading(Int, String)
        case code(String, String?)
        case table([String], [[String]])
        case bullet([ListItem])
        case numbered([ListItem])
        case quote([String])
        case divider
    }

    struct ListItem {
        let depth: Int
        let text: String
    }
}

// MARK: - Markdown Embedded Image View (`![alt](src)` via `assets.createUrl` / HTTP / Data URI)

private struct T3MarkdownImageView: View {
    @Environment(AppEnvironment.self) private var env: AppEnvironment?
    let descriptor: MarkdownImageDescriptor
    let threadId: ThreadID?
    let workspaceRoot: String?

    @State private var loadedImage: UIImage?
    @State private var svgMarkup: String?
    @State private var isLoading: Bool = false
    @State private var failed: Bool = false
    @State private var retryToken: Int = 0
    @State private var showFullScreen: Bool = false

    private var cacheKey: String {
        "\(env?.activeProfileID ?? "default")|mdimg|\(threadId?.rawValue ?? "")|\(workspaceRoot ?? "")|\(descriptor.rawSource)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                if failed {
                    retryToken += 1
                } else if loadedImage != nil || svgMarkup != nil {
                    showFullScreen = true
                }
            } label: {
                imageSurface
            }
            .buttonStyle(.plain)

            if !descriptor.alt.isEmpty {
                Text(descriptor.alt)
                    .font(T3Typography.caption)
                    .foregroundStyle(T3Color.textTertiary)
                    .lineLimit(2)
            }
        }
        .task(id: "\(cacheKey)|\(retryToken)|\(env?.connectionStatus == .connected)") {
            await resolveAndLoad()
        }
        .sheet(isPresented: $showFullScreen) {
            T3FullScreenImageViewer(
                image: loadedImage,
                svgMarkup: svgMarkup,
                title: descriptor.alt.isEmpty ? ((descriptor.rawSource as NSString).lastPathComponent) : descriptor.alt
            )
        }
    }

    @ViewBuilder
    private var imageSurface: some View {
        if let ui = loadedImage {
            let ratio = max(0.25, min(4.0, ui.size.width / max(1, ui.size.height)))
            Image(uiImage: ui)
                .resizable()
                .aspectRatio(ratio, contentMode: .fit)
                .frame(maxWidth: 320, maxHeight: 340, alignment: .leading)
                .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                        .stroke(T3Color.separator, lineWidth: 0.5)
                )
        } else if let svg = svgMarkup {
            InlineHTMLWebView(html: wrappedSVG(svg))
                .allowsHitTesting(false)
                .frame(maxWidth: 320, minHeight: 160, maxHeight: 240)
                .background(T3Color.codeSurface)
                .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                        .stroke(T3Color.separator, lineWidth: 0.5)
                )
        } else {
            RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                .fill(T3Color.codeSurface)
                .frame(maxWidth: 280)
                .frame(height: 150)
                .overlay {
                    if isLoading {
                        VStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("正在加载图片…")
                                .font(.system(size: 11))
                                .foregroundStyle(T3Color.textTertiary)
                        }
                    } else if failed {
                        VStack(spacing: 4) {
                            Image(systemName: "photo.badge.exclamationmark")
                                .font(.system(size: 20))
                                .foregroundStyle(T3Color.textSecondary)
                            Text("图片暂不可用 · 轻点重试")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(T3Color.textTertiary)
                        }
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                        .stroke(T3Color.separator, lineWidth: 0.5)
                )
        }
    }

    private func resolveAndLoad() async {
        if let cached = T3ResolvedImageCache.image(for: cacheKey) {
            await MainActor.run {
                loadedImage = cached
                failed = false
            }
            return
        }

        // Direct external HTTP(S) or data URI can load even without an active T3Client
        if env?.client == nil {
            let trimmed = descriptor.rawSource.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.lowercased().hasPrefix("data:image/"),
               let data = T3Client.decodeDataURLBytes(trimmed),
               let ui = UIImage(data: data) {
                T3ResolvedImageCache.store(ui, for: cacheKey)
                await MainActor.run { loadedImage = ui }
                return
            }
            if (trimmed.lowercased().hasPrefix("https://") || trimmed.lowercased().hasPrefix("http://")),
               let url = URL(string: trimmed),
               let (data, _) = try? await URLSession.shared.data(from: url),
               let ui = UIImage(data: data) {
                T3ResolvedImageCache.store(ui, for: cacheKey)
                await MainActor.run { loadedImage = ui }
                return
            }
            return
        }

        guard let client = env?.client else { return }
        await MainActor.run {
            isLoading = true
            failed = false
        }
        do {
            let result = try await client.fetchMarkdownImageData(
                rawSource: descriptor.rawSource,
                threadId: threadId,
                workspaceRoot: workspaceRoot
            )
            if result.isSVG, let xml = String(data: result.data, encoding: .utf8) {
                await MainActor.run {
                    svgMarkup = xml
                    isLoading = false
                }
            } else if let ui = UIImage(data: result.data) {
                T3ResolvedImageCache.store(ui, for: cacheKey)
                await MainActor.run {
                    loadedImage = ui
                    isLoading = false
                }
            } else {
                await MainActor.run {
                    failed = true
                    isLoading = false
                }
            }
        } catch {
            await MainActor.run {
                failed = true
                isLoading = false
            }
        }
    }

    private func wrappedSVG(_ svg: String) -> String {
        """
        <!doctype html>
        <html>
        <head><meta name="viewport" content="width=device-width, initial-scale=1.0">
        <style>html,body{margin:0;padding:8px;box-sizing:border-box;width:100%;height:100%;display:flex;align-items:center;justify-content:center;background:transparent;overflow:hidden;}svg{max-width:100%;max-height:100%;width:auto;height:auto;}</style>
        </head>
        <body>\(svg)</body>
        </html>
        """
    }
}

// MARK: - Inline File Reference Detector (#44767 Clickable file:line chips)

private struct MarkdownPreviewURLItem: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

struct DetectedFileReference: Identifiable, Hashable {
    let path: String
    let line: Int?
    var id: String { "\(path):\(line ?? 0)" }
    var displayLabel: String {
        let name = (path as NSString).lastPathComponent
        if let line { return "\(name):\(line)" }
        return name
    }
    var iconName: String {
        DocumentPreviewClassifier.classify(fileName: path, mimeType: nil).systemIconName
    }
}

private enum InlineFileReferenceDetector {
    private static let knownExtensions: Set<String> = [
        "swift", "ts", "tsx", "js", "jsx", "mjs", "cjs", "py", "go", "rs", "java", "kt",
        "json", "yml", "yaml", "toml", "xml", "md", "markdown", "mdx", "css", "scss",
        "html", "htm", "sql", "sh", "c", "cpp", "h", "plist",
        "pdf", "docx", "doc", "xlsx", "xls", "pptx", "ppt", "rtf",
        "pages", "numbers", "key", "odt", "ods", "odp", "epub", "ipynb",
        "csv", "tsv", "txt", "log", "mmd", "mermaid", "zip",
        "mp4", "mov", "m4v", "mp3", "m4a", "wav"
    ]

    static func extract(from text: String, workspaceRoot: String? = nil) -> [DetectedFileReference] {
        var results: [DetectedFileReference] = []
        var seen: Set<String> = []

        // 1. Extract Markdown file links `[label](href)` (excluding `![alt](img)`)
        if text.contains("](") {
            for linkHref in extractMarkdownLinkTargets(from: text) {
                if case .workspaceFile(let path, let line) = MarkdownLinkClassifier.classify(rawHref: linkHref, workspaceRoot: workspaceRoot) {
                    let ext = (path as NSString).pathExtension.lowercased()
                    guard !ext.isEmpty else { continue }
                    let kind = DocumentPreviewClassifier.classify(fileName: path, mimeType: nil)
                    // Skip raster images already shown inline by `T3MarkdownImageView` unless explicitly linked
                    if kind == .image && text.contains("![" ) && text.contains(linkHref) { continue }
                    let ref = DetectedFileReference(path: path, line: line)
                    if seen.insert(ref.id).inserted {
                        results.append(ref)
                    }
                }
            }
        }

        // 2. Extract backticked file/document paths `` `path/to/file.ext:line` ``
        guard text.contains("`") else { return results }
        let parts = text.split(separator: "`", omittingEmptySubsequences: false)
        for idx in stride(from: 1, to: parts.count, by: 2) {
            let candidate = String(parts[idx]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !candidate.isEmpty, !candidate.contains("\n"), !candidate.hasPrefix("http") else { continue }
            if candidate.contains(" "), !candidate.hasPrefix("/"), !candidate.hasPrefix("file://") { continue }
            if case .workspaceFile(let resolvedPath, let lineNum) = MarkdownLinkClassifier.classify(rawHref: candidate, workspaceRoot: workspaceRoot) {
                let ext = (resolvedPath as NSString).pathExtension.lowercased()
                guard knownExtensions.contains(ext) else { continue }
                let ref = DetectedFileReference(path: resolvedPath, line: lineNum)
                if seen.insert(ref.id).inserted {
                    results.append(ref)
                }
            }
        }
        return results
    }

    static func extractMarkdownLinkTargets(from text: String) -> [String] {
        var targets: [String] = []
        var cursor = text.startIndex
        while cursor < text.endIndex {
            guard let openBracket = text[cursor..<text.endIndex].firstIndex(of: "[") else { break }
            let isImage = openBracket > text.startIndex && text[text.index(before: openBracket)] == "!"
            let afterOpen = text.index(after: openBracket)
            guard let closeBracket = text[afterOpen..<text.endIndex].firstIndex(of: "]") else {
                cursor = afterOpen
                continue
            }
            let afterClose = text.index(after: closeBracket)
            guard afterClose < text.endIndex, text[afterClose] == "(" else {
                cursor = afterClose
                continue
            }
            let insideStart = text.index(after: afterClose)
            var pCursor = insideStart
            var depth = 1
            while pCursor < text.endIndex && depth > 0 {
                let ch = text[pCursor]
                if ch == "(" { depth += 1 }
                else if ch == ")" { depth -= 1 }
                if depth > 0 { pCursor = text.index(after: pCursor) }
            }
            guard depth == 0, pCursor < text.endIndex else { break }
            if !isImage {
                let rawTarget = String(text[insideStart..<pCursor]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !rawTarget.isEmpty {
                    targets.append(rawTarget)
                }
            }
            cursor = text.index(after: pCursor)
        }
        return targets
    }
}

// MARK: - Markdown Table View (#44055 Copy table as aligned text)

private struct MarkdownTableBlockView: View {
    let headers: [String]
    let rows: [[String]]
    @State private var didCopy: Bool = false

    private var columnCount: Int {
        max(headers.count, rows.map(\.count).max() ?? 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("表格")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(T3Color.textTertiary)
                Spacer()
                Button {
                    UIPasteboard.general.string = alignedPlainText()
                    didCopy = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        await MainActor.run { didCopy = false }
                    }
                } label: {
                    Label(didCopy ? "已复制对齐表格" : "复制表格", systemImage: didCopy ? "checkmark" : "tablecells")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(didCopy ? T3Color.success : T3Color.textSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, T3Spacing.md)
            .padding(.vertical, 6)
            .background(T3Color.codeSurface)

            Divider().overlay(T3Color.separator)

            ScrollView(.horizontal, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 0) {
                    tableRow(cells: headers, isHeader: true)
                    Divider().overlay(T3Color.separator)
                    ForEach(Array(rows.enumerated()), id: \.offset) { idx, row in
                        tableRow(cells: row, isHeader: false)
                        if idx < rows.count - 1 {
                            Divider().overlay(T3Color.separator.opacity(0.6))
                        }
                    }
                }
            }
        }
        .background(T3Color.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                .stroke(T3Color.separator, lineWidth: 0.5)
        )
    }

    private func tableRow(cells: [String], isHeader: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<columnCount, id: \.self) { col in
                let text = col < cells.count ? cells[col] : ""
                Text(text)
                    .font(isHeader ? T3Typography.footnote.weight(.semibold) : T3Typography.footnote)
                    .foregroundStyle(isHeader ? T3Color.textPrimary : T3Color.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(minWidth: 92, maxWidth: 240, alignment: .leading)
            }
        }
        .background(isHeader ? T3Color.surfaceMuted.opacity(0.65) : Color.clear)
    }

    private func alignedPlainText() -> String {
        let allRows = [headers] + rows
        var widths = Array(repeating: 0, count: columnCount)
        for r in allRows {
            for col in 0..<columnCount {
                let cell = col < r.count ? r[col] : ""
                widths[col] = max(widths[col], displayWidth(cell))
            }
        }
        var lines: [String] = []
        for (rIdx, r) in allRows.enumerated() {
            let formatted = (0..<columnCount).map { col -> String in
                let cell = col < r.count ? r[col] : ""
                let pad = max(0, widths[col] - displayWidth(cell))
                return cell + String(repeating: " ", count: pad)
            }.joined(separator: "  |  ")
            lines.append(formatted.trimmingCharacters(in: .whitespaces))
            if rIdx == 0 {
                let sep = widths.map { String(repeating: "-", count: max(3, $0)) }.joined(separator: "--+--")
                lines.append(sep)
            }
        }
        return lines.joined(separator: "\n")
    }

    private func displayWidth(_ text: String) -> Int {
        text.unicodeScalars.reduce(0) { sum, scalar in
            sum + (scalar.value > 0x2E80 ? 2 : 1)
        }
    }
}

// MARK: - HTML / SVG Web Preview (#43101 Code block & html_render preview)

struct HTMLPreviewSheet: View {
    let title: String
    let htmlSource: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            InlineHTMLWebView(html: wrappedHTML)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("关闭") { dismiss() }
                    }
                }
        }
    }

    private var wrappedHTML: String {
        if htmlSource.lowercased().contains("<html") {
            return htmlSource
        }
        return """
        <!doctype html>
        <html>
        <head>
        <meta name="viewport" content="width=device-width, initial-scale=1.0">
        <style>
          body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; padding: 16px; margin: 0; color: #18181b; background: #ffffff; }
          @media (prefers-color-scheme: dark) { body { color: #f4f4f5; background: #111111; } }
          img, svg { max-width: 100%; height: auto; }
        </style>
        </head>
        <body>\(htmlSource)</body>
        </html>
        """
    }
}

struct InlineHTMLWebView: UIViewRepresentable {
    let html: String

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        let web = WKWebView(frame: .zero, configuration: cfg)
        web.isOpaque = false
        web.backgroundColor = .clear
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        uiView.loadHTMLString(html, baseURL: nil)
    }
}

// MARK: - Inline rendering (#42238 CJK bold support)

private enum InlineMarkdown {
    /// Rewrites non-HTTP or non-ASCII Markdown link destinations `[label](target)` into `t3link://open?target=...` so Foundation's `AttributedString(markdown:)` always preserves clickable links for `file:///.../中文.docx`, `/abs/path#L10`, and relative `docs/report.pdf`.
    private static func normalizeLinksForAttributedMarkdown(_ source: String) -> String {
        guard source.contains("](") else { return source }
        var output = ""
        var cursor = source.startIndex
        while cursor < source.endIndex {
            guard let openBracket = source[cursor..<source.endIndex].firstIndex(of: "[") else {
                output.append(contentsOf: source[cursor..<source.endIndex])
                break
            }
            let isImage = openBracket > source.startIndex && source[source.index(before: openBracket)] == "!"
            output.append(contentsOf: source[cursor..<openBracket])
            let afterOpen = source.index(after: openBracket)
            guard !isImage,
                  let closeBracket = source[afterOpen..<source.endIndex].firstIndex(of: "]") else {
                output.append("[")
                cursor = afterOpen
                continue
            }
            let afterClose = source.index(after: closeBracket)
            guard afterClose < source.endIndex, source[afterClose] == "(" else {
                output.append(contentsOf: source[openBracket..<afterClose])
                cursor = afterClose
                continue
            }
            let insideStart = source.index(after: afterClose)
            var pCursor = insideStart
            var depth = 1
            while pCursor < source.endIndex && depth > 0 {
                let ch = source[pCursor]
                if ch == "(" { depth += 1 }
                else if ch == ")" { depth -= 1 }
                if depth > 0 { pCursor = source.index(after: pCursor) }
            }
            guard depth == 0, pCursor < source.endIndex else {
                output.append(contentsOf: source[openBracket..<source.endIndex])
                break
            }
            let label = String(source[afterOpen..<closeBracket])
            let rawTarget = String(source[insideStart..<pCursor]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let wrapped = MarkdownLinkClassifier.encodeInternalLinkURL(rawTarget: rawTarget) {
                output.append("[\(label)](\(wrapped.absoluteString))")
            } else {
                output.append(contentsOf: source[openBracket...pCursor])
            }
            cursor = source.index(after: pCursor)
        }
        return output
    }

    static func attributed(_ source: String,
                           inlineCodeBackground: Color,
                           boldAll: Bool = false) -> AttributedString {
        let normalized = normalizeLinksForAttributedMarkdown(source)
        let mdOptions = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        guard var attributed = try? AttributedString(markdown: normalized, options: mdOptions) else {
            var fallback = AttributedString(source)
            if boldAll { fallback.font = .body.bold() }
            return fallback
        }
        for run in attributed.runs {
            if run.link != nil {
                attributed[run.range].foregroundColor = T3Color.primary
                attributed[run.range].underlineStyle = .single
            }
            guard let intent = run.inlinePresentationIntent,
                  intent.contains(.code) else { continue }
            attributed[run.range].backgroundColor = inlineCodeBackground
            attributed[run.range].foregroundColor = run.link != nil ? T3Color.primary : T3Color.textPrimary
            attributed[run.range].font = .system(.footnote, design: .monospaced).weight(.medium)
        }
        return attributed
    }
}

// MARK: - List & quote helpers

private struct ListBlockView: View {
    let items: [MarkdownText.ListItem]
    let ordered: Bool
    let baseFont: Font
    let inlineBackground: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    marker(index: index)
                        .font(baseFont)
                        .foregroundStyle(T3Color.textSecondary)
                        .frame(minWidth: ordered ? 22 : 14, alignment: .trailing)
                    Text(InlineMarkdown.attributed(item.text,
                                                   inlineCodeBackground: inlineBackground))
                        .font(baseFont)
                        .foregroundStyle(T3Color.textPrimary)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, CGFloat(item.depth) * 16)
            }
        }
    }

    @ViewBuilder
    private func marker(index: Int) -> some View {
        if ordered {
            Text("\(index + 1).").fontWeight(.semibold)
        } else {
            Text("•")
        }
    }
}

private struct QuoteBlockView: View {
    let lines: [String]
    let baseFont: Font
    let inlineBackground: Color
    let textColor: Color

    var body: some View {
        HStack(alignment: .top, spacing: T3Spacing.sm) {
            Rectangle()
                .fill(T3Color.separator)
                .frame(width: 3)
            Text(InlineMarkdown.attributed(lines.joined(separator: "\n"),
                                           inlineCodeBackground: inlineBackground))
                .font(baseFont)
                .foregroundStyle(textColor)
                .lineSpacing(3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, T3Spacing.xs)
    }
}

// MARK: - Block parser & Cache

private final class MarkdownBlockBox: NSObject {
    let blocks: [MarkdownText.Block]
    init(_ blocks: [MarkdownText.Block]) {
        self.blocks = blocks
    }
}

private enum MarkdownBlockCache {
    nonisolated(unsafe) private static let cache: NSCache<NSString, MarkdownBlockBox> = {
        let c = NSCache<NSString, MarkdownBlockBox>()
        c.countLimit = 240
        return c
    }()

    static func blocks(for source: String) -> [MarkdownText.Block] {
        // Skip caching huge transient strings (> 120 KB) to keep memory footprint tight
        guard source.utf8.count <= 120_000 else {
            return MarkdownBlockParser.parse(source)
        }
        let key = source as NSString
        if let hit = cache.object(forKey: key) {
            return hit.blocks
        }
        let parsed = MarkdownBlockParser.parse(source)
        cache.setObject(MarkdownBlockBox(parsed), forKey: key)
        return parsed
    }
}

private enum MarkdownBlockParser {
    static func parse(_ source: String) -> [MarkdownText.Block] {
        var blocks: [MarkdownText.Block] = []
        let lines = source.components(separatedBy: "\n")
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                let langCandidate = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                let language = langCandidate.isEmpty ? nil : String(langCandidate)
                i += 1
                var codeLines: [String] = []
                while i < lines.count {
                    let l = lines[i]
                    if l.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                        i += 1
                        break
                    }
                    codeLines.append(l)
                    i += 1
                }
                blocks.append(.code(codeLines.joined(separator: "\n"), language))
                continue
            }

            if let table = consumeTable(lines: lines, start: i) {
                blocks.append(.table(table.headers, table.rows))
                i = table.end
                continue
            }

            if let heading = parseHeading(trimmed) {
                blocks.append(.heading(heading.level, heading.text))
                i += 1
                continue
            }

            if isHorizontalRule(trimmed) {
                blocks.append(.divider)
                i += 1
                continue
            }

            if let standaloneImage = MarkdownImageExtractor.parseStandaloneLine(trimmed) {
                blocks.append(.image(standaloneImage))
                i += 1
                continue
            }

            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count {
                    let lineTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                    if !lineTrimmed.hasPrefix(">") { break }
                    var content = lineTrimmed
                    content.removeFirst()
                    if content.hasPrefix(" ") { content.removeFirst() }
                    quoteLines.append(content)
                    i += 1
                }
                blocks.append(.quote(quoteLines))
                continue
            }

            if let diff = consumeUnfencedDiff(lines: lines, start: i) {
                blocks.append(.code(diff.text, "diff"))
                i = diff.end
                continue
            }

            if let kind = listKind(for: line) {
                var items: [MarkdownText.ListItem] = []
                while i < lines.count, let next = listKind(for: lines[i]), next == kind {
                    items.append(parseListItem(line: lines[i]))
                    i += 1
                }
                blocks.append(kind == .bullet ? .bullet(items) : .numbered(items))
                continue
            }

            if trimmed.isEmpty {
                i += 1
                continue
            }

            var paraLines: [String] = []
            while i < lines.count {
                let raw = lines[i]
                let lineTrimmed = raw.trimmingCharacters(in: .whitespaces)
                if lineTrimmed.isEmpty { break }
                if lineTrimmed.hasPrefix("```") { break }
                if consumeTable(lines: lines, start: i) != nil { break }
                if isHorizontalRule(lineTrimmed) { break }
                if MarkdownImageExtractor.parseStandaloneLine(lineTrimmed) != nil { break }
                if parseHeading(lineTrimmed) != nil { break }
                if lineTrimmed.hasPrefix(">") { break }
                if listKind(for: raw) != nil { break }
                if isDiffStrongHeader(lineTrimmed) { break }
                if looksLikeWeakDiffRun(lines: lines, start: i) { break }
                paraLines.append(raw)
                i += 1
            }
            if !paraLines.isEmpty {
                blocks.append(.paragraph(paraLines.joined(separator: "\n")))
            }
        }
        return blocks
    }

    private static func consumeTable(lines: [String], start: Int) -> (headers: [String], rows: [[String]], end: Int)? {
        guard start + 1 < lines.count else { return nil }
        let headerLine = lines[start].trimmingCharacters(in: .whitespaces)
        let sepLine = lines[start + 1].trimmingCharacters(in: .whitespaces)
        guard headerLine.contains("|"), sepLine.contains("|"), isTableSeparator(sepLine) else { return nil }
        let headers = splitTableCells(headerLine)
        guard !headers.isEmpty else { return nil }
        var rows: [[String]] = []
        var j = start + 2
        while j < lines.count {
            let candidate = lines[j].trimmingCharacters(in: .whitespaces)
            guard candidate.contains("|"), !candidate.isEmpty else { break }
            rows.append(splitTableCells(candidate))
            j += 1
        }
        return (headers, rows, j)
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let cells = splitTableCells(line)
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            let stripped = cell.trimmingCharacters(in: CharacterSet(charactersIn: ":- "))
            return stripped.isEmpty && cell.contains("-")
        }
    }

    private static func splitTableCells(_ line: String) -> [String] {
        var s = line
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func parseHeading(_ trimmed: String) -> (level: Int, text: String)? {
        guard trimmed.hasPrefix("#") else { return nil }
        var level = 0
        var rest = Substring(trimmed)
        while rest.first == "#", level < 6 {
            rest = rest.dropFirst()
            level += 1
        }
        guard level > 0, rest.first == " " else { return nil }
        let text = rest.dropFirst().trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return (level, text)
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        guard trimmed.count >= 3 else { return false }
        let chars = Set(trimmed)
        return chars == ["-"] || chars == ["*"] || chars == ["_"]
    }

    enum ListKind { case bullet, numbered }

    private static func listKind(for raw: String) -> ListKind? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
            return .bullet
        }
        if let dot = trimmed.firstIndex(of: ".") {
            let prefix = trimmed[..<dot]
            if !prefix.isEmpty,
               prefix.allSatisfy({ $0.isASCII && $0.isNumber }) {
                let after = trimmed.index(after: dot)
                if after < trimmed.endIndex, trimmed[after] == " " {
                    return .numbered
                }
            }
        }
        return nil
    }

    private static func parseListItem(line: String) -> MarkdownText.ListItem {
        var leadingSpaces = 0
        for c in line {
            if c == " " { leadingSpaces += 1 }
            else if c == "\t" { leadingSpaces += 4 }
            else { break }
        }
        let depth = max(0, leadingSpaces / 2)
        var text = line.trimmingCharacters(in: .whitespaces)
        if let first = text.first, "-*".contains(first), text.count >= 2 {
            let afterMarker = text.index(after: text.startIndex)
            if text[afterMarker] == " " {
                text = String(text[text.index(after: afterMarker)...])
            }
        } else if let dot = text.firstIndex(of: ".") {
            let prefix = text[..<dot]
            if prefix.allSatisfy({ $0.isASCII && $0.isNumber }) {
                let after = text.index(after: dot)
                if after < text.endIndex, text[after] == " " {
                    text = String(text[text.index(after: after)...])
                }
            }
        }
        return MarkdownText.ListItem(depth: depth, text: text)
    }

    private static func consumeUnfencedDiff(lines: [String], start: Int) -> (text: String, end: Int)? {
        guard start < lines.count else { return nil }
        let line = lines[start]
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if isDiffStrongHeader(trimmed) {
            return consumeDiffBody(lines: lines, start: start)
        }
        guard looksLikeWeakDiffRun(lines: lines, start: start) else { return nil }
        return consumeDiffBody(lines: lines, start: start)
    }

    private static func consumeDiffBody(lines: [String], start: Int) -> (text: String, end: Int)? {
        var j = start
        var collected: [String] = []
        while j < lines.count {
            let raw = lines[j]
            let t = raw.trimmingCharacters(in: .whitespaces)
            if t.isEmpty {
                if !collected.isEmpty { break }
                j += 1
                continue
            }
            if !isDiffBodyLine(raw) { break }
            collected.append(raw)
            j += 1
        }
        guard !collected.isEmpty else { return nil }
        return (collected.joined(separator: "\n"), j)
    }

    private static func isDiffStrongHeader(_ trimmed: String) -> Bool {
        if trimmed.hasPrefix("@@") { return true }
        if trimmed.hasPrefix("diff --git") { return true }
        if trimmed.hasPrefix("Index: ") { return true }
        if trimmed.hasPrefix("--- a/") || trimmed.hasPrefix("--- b/")
            || trimmed.hasPrefix("+++ a/") || trimmed.hasPrefix("+++ b/") {
            return true
        }
        return false
    }

    private static func looksLikeWeakDiffRun(lines: [String], start: Int) -> Bool {
        guard start + 1 < lines.count else { return false }
        var i = start
        var sawPlus = false
        var sawMinus = false
        var allMinusSpaceBullets = true

        while i < lines.count {
            let raw = lines[i]
            if raw.trimmingCharacters(in: .whitespaces).isEmpty { break }
            guard let first = raw.first else { break }

            if first == "+" {
                sawPlus = true
                allMinusSpaceBullets = false
            } else if first == "-" {
                sawMinus = true
                let rest = raw.dropFirst()
                if rest.first != " " {
                    allMinusSpaceBullets = false
                }
            } else if first == " " || first == "\t" {
                allMinusSpaceBullets = false
            } else {
                break
            }
            i += 1
        }

        let count = i - start
        guard count >= 2 else { return false }
        if sawPlus { return true }
        if allMinusSpaceBullets { return false }
        return sawMinus
    }

    private static func isDiffBodyLine(_ raw: String) -> Bool {
        let t = raw.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("@@") || t.hasPrefix("diff --git") || t.hasPrefix("Index: ") {
            return true
        }
        if t.hasPrefix("+++ ") || t.hasPrefix("--- ") {
            return true
        }
        if t.hasPrefix("index ") && t.contains("..") {
            return true
        }
        if t == "\\ No newline at end of file" {
            return true
        }
        guard let first = raw.first else { return false }
        if first == "+" || first == "-" {
            return true
        }
        if first == " " || first == "\t" {
            return raw.count > 1
        }
        if first == "\\" {
            return true
        }
        return false
    }
}
