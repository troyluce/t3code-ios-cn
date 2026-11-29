import Foundation
import SwiftUI
import UIKit

enum T3ResolvedImageCache {
    nonisolated(unsafe) private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 140
        return c
    }()

    static func image(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    static func store(_ image: UIImage, for key: String) {
        cache.setObject(image, forKey: key as NSString)
    }
}

struct MessageBubble: View {
    let role: MessageRole
    let text: String
    let attachments: [ChatImageAttachment]?
    let isStreaming: Bool
    let timestamp: Date
    var threadId: ThreadID? = nil
    var workspaceRoot: String? = nil
    var onOpenFileReference: ((String, Int?) -> Void)? = nil

    @State private var didCopyMessage: Bool = false
    @AppStorage("transcriptDensity") private var transcriptDensityRaw: String = TranscriptDensity.comfortable.rawValue
    @AppStorage("accent") private var accentRaw: String = AppAccent.blue.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: T3Spacing.sm) {
            if role != .user {
                roleHeader
            }

            if let attachments, !attachments.isEmpty {
                attachmentStrip(attachments)
            }

            if role == .user {
                if !text.isEmpty {
                    if text.contains("![") || text.contains("](") || text.contains("http://") || text.contains("https://") || text.contains("`") {
                        MarkdownText(
                            source: text,
                            baseFont: textFont,
                            threadId: threadId,
                            workspaceRoot: workspaceRoot,
                            onOpenFileReference: onOpenFileReference
                        )
                    } else {
                        userPlainText
                    }
                }
            } else if !text.isEmpty {
                MarkdownText(
                    source: text,
                    baseFont: textFont,
                    threadId: threadId,
                    workspaceRoot: workspaceRoot,
                    onOpenFileReference: onOpenFileReference
                )
            }

            if isStreaming {
                StreamingDots()
                    .padding(.top, T3Spacing.xs)
            }

            HStack(spacing: T3Spacing.md) {
                if role == .assistant && !isStreaming && !text.isEmpty {
                    Button {
                        UIPasteboard.general.string = text
                        didCopyMessage = true
                        Task {
                            try? await Task.sleep(nanoseconds: 1_500_000_000)
                            await MainActor.run { didCopyMessage = false }
                        }
                    } label: {
                        Label(didCopyMessage ? "已复制" : "复制", systemImage: didCopyMessage ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(didCopyMessage ? T3Color.success : T3Color.textTertiary)
                    }
                    .buttonStyle(.plain)

                    // Native system share sheet for final assistant response (#30661)
                    ShareLink(item: text) {
                        Label("分享", systemImage: "square.and.arrow.up")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(T3Color.textTertiary)
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Text(timestamp, style: .time)
                    .font(T3Typography.footnote)
                    .foregroundStyle(T3Color.textTertiary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, verticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: T3Radius.lg, style: .continuous)
                .fill(role == .user ? T3Color.userBubble : T3Color.surfaceElevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: T3Radius.lg, style: .continuous)
                .stroke(T3Color.separator, lineWidth: 0.5)
        )
    }

    private var userPlainText: some View {
        Text(text)
            .font(textFont)
            .foregroundStyle(T3Color.textPrimary)
            .lineSpacing(3)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var roleHeader: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(roleColor)
                .frame(width: 6, height: 6)
            Text(roleLabel)
                .font(T3Typography.caption)
                .foregroundStyle(T3Color.textSecondary)
                .tracking(0.4)
            Spacer()
        }
    }

    private var roleLabel: String {
        switch role {
        case .system: "系统"
        case .assistant: "T3 CODE"
        case .user: "你"
        }
    }

    private var roleColor: Color {
        switch role {
        case .system: T3Color.textTertiary
        case .assistant: AppAccent.color(for: accentRaw)
        case .user: T3Color.textSecondary
        }
    }

    private var textFont: Font {
        if density == .compact {
            return text.contains("\n") ? T3Typography.footnote : T3Typography.callout
        }
        return text.contains("\n") ? T3Typography.callout : T3Typography.body
    }

    private var horizontalPadding: CGFloat {
        density == .compact ? T3Spacing.md : T3Spacing.lg
    }

    private var verticalPadding: CGFloat {
        density == .compact ? T3Spacing.md : T3Spacing.lg
    }

    private var density: TranscriptDensity {
        TranscriptDensity(rawValue: transcriptDensityRaw) ?? .comfortable
    }

    private func attachmentStrip(_ items: [ChatImageAttachment]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: T3Spacing.sm) {
                ForEach(items) { att in
                    if att.isFileAttachment {
                        ChatFileAttachmentChip(
                            attachment: att,
                            threadId: threadId,
                            workspaceRoot: workspaceRoot
                        )
                    } else {
                        ChatImageThumbnailView(attachment: att)
                    }
                }
            }
        }
    }
}

// MARK: - File Attachment Chip with In-App Document/Web Preview & Share

private struct ChatFileAttachmentChip: View {
    @Environment(AppEnvironment.self) private var env: AppEnvironment?
    let attachment: ChatImageAttachment
    var threadId: ThreadID? = nil
    var workspaceRoot: String? = nil

    @State private var showPreviewSheet: Bool = false
    @State private var isSharing: Bool = false

    private var kind: DocumentPreviewKind {
        DocumentPreviewClassifier.classify(fileName: attachment.name, mimeType: attachment.mimeType)
    }

    var body: some View {
        Button {
            showPreviewSheet = true
        } label: {
            HStack(spacing: 6) {
                if isSharing {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: kind.systemIconName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(T3Color.primary)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(attachment.name.isEmpty ? "附件文件" : attachment.name)
                        .font(T3Typography.caption.weight(.medium))
                        .foregroundStyle(T3Color.textPrimary)
                        .lineLimit(1)
                    Text("\(kind.badgeLabel) · \(attachment.formattedSize)")
                        .font(.system(size: 10))
                        .foregroundStyle(T3Color.textTertiary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(T3Color.surfaceMuted, in: RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                    .stroke(T3Color.separator, lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                showPreviewSheet = true
            } label: {
                Label("预览文件", systemImage: "eye")
            }
            Button {
                Task { await exportAndShare() }
            } label: {
                Label("分享或存储到文件", systemImage: "square.and.arrow.up")
            }
        }
        .sheet(isPresented: $showPreviewSheet) {
            T3UniversalAttachmentPreviewSheet(
                attachment: attachment,
                threadId: threadId,
                workspaceRoot: workspaceRoot
            )
            .environment(env)
        }
    }

    private func exportAndShare() async {
        guard let client = env?.client, !isSharing else { return }
        await MainActor.run { isSharing = true }
        defer { Task { @MainActor in isSharing = false } }
        guard let data = try? await client.fetchChatAttachmentData(attachment) else { return }
        let safeName = attachment.name.isEmpty ? "attachment-\(attachment.id)" : (attachment.name as NSString).lastPathComponent
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent(safeName)
        try? data.write(to: fileURL, options: .atomic)
        await MainActor.run {
            guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
                  let root = scene.windows.first?.rootViewController else { return }
            var top = root
            while let presented = top.presentedViewController { top = presented }
            let vc = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
            vc.popoverPresentationController?.sourceView = top.view
            top.present(vc, animated: true)
        }
    }
}

// MARK: - Chat Image Thumbnail (Resolves Signed URL via `assets.createUrl`)

private struct ChatImageThumbnailView: View {
    @Environment(AppEnvironment.self) private var env: AppEnvironment?
    let attachment: ChatImageAttachment

    @State private var loadedImage: UIImage?
    @State private var svgMarkup: String?
    @State private var isLoading: Bool = false
    @State private var failed: Bool = false
    @State private var retryCount: Int = 0
    @State private var showFullScreen: Bool = false

    private let thumbWidth: CGFloat = 176
    private let thumbHeight: CGFloat = 132

    private var cacheKey: String {
        "\(env?.activeProfileID ?? "default")|att|\(attachment.id)"
    }

    var body: some View {
        Button {
            if failed {
                retryCount += 1
            } else if loadedImage != nil || svgMarkup != nil {
                showFullScreen = true
            }
        } label: {
            thumbnailBody
        }
        .buttonStyle(.plain)
        .task(id: "\(cacheKey)|\(retryCount)|\(env?.connectionStatus == .connected)") {
            await loadAttachmentImage()
        }
        .sheet(isPresented: $showFullScreen) {
            T3FullScreenImageViewer(
                image: loadedImage,
                svgMarkup: svgMarkup,
                title: attachment.name.isEmpty ? "图片预览" : attachment.name
            )
        }
    }

    @ViewBuilder
    private var thumbnailBody: some View {
        if let ui = loadedImage {
            Image(uiImage: ui)
                .resizable()
                .scaledToFill()
                .frame(width: thumbWidth, height: thumbHeight)
                .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                        .stroke(T3Color.separator, lineWidth: 0.5)
                )
        } else if let svg = svgMarkup {
            InlineHTMLWebView(html: Self.wrapSVG(svg))
                .allowsHitTesting(false)
                .frame(width: thumbWidth, height: thumbHeight)
                .background(T3Color.surfaceMuted)
                .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                        .stroke(T3Color.separator, lineWidth: 0.5)
                )
        } else {
            RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                .fill(T3Color.surfaceMuted)
                .frame(width: thumbWidth, height: thumbHeight)
                .overlay {
                    if isLoading {
                        ProgressView()
                            .controlSize(.small)
                    } else if failed {
                        VStack(spacing: 4) {
                            Image(systemName: "arrow.clockwise.circle")
                                .font(.system(size: 18))
                                .foregroundStyle(T3Color.textSecondary)
                            Text("轻点重试加载")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(T3Color.textTertiary)
                        }
                    } else {
                        Image(systemName: "photo")
                            .foregroundStyle(T3Color.textTertiary)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                        .stroke(T3Color.separator, lineWidth: 0.5)
                )
        }
    }

    private func loadAttachmentImage() async {
        if let cached = T3ResolvedImageCache.image(for: cacheKey) {
            await MainActor.run {
                loadedImage = cached
                failed = false
            }
            return
        }

        if let dataUrl = attachment.dataUrl,
           let inlineData = T3Client.decodeDataURLBytes(dataUrl),
           let ui = UIImage(data: inlineData) {
            T3ResolvedImageCache.store(ui, for: cacheKey)
            await MainActor.run {
                loadedImage = ui
                failed = false
            }
            return
        }

        guard let client = env?.client else { return }
        await MainActor.run {
            isLoading = true
            failed = false
        }
        do {
            let data = try await client.fetchChatAttachmentData(attachment)
            let isSVG = attachment.mimeType.lowercased().contains("svg")
                || attachment.name.lowercased().hasSuffix(".svg")
            if isSVG, let text = String(data: data, encoding: .utf8) {
                await MainActor.run {
                    svgMarkup = text
                    isLoading = false
                }
            } else if let ui = UIImage(data: data) {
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

    static func wrapSVG(_ svg: String) -> String {
        """
        <!doctype html>
        <html>
        <head><meta name="viewport" content="width=device-width, initial-scale=1.0">
        <style>html,body{margin:0;padding:0;width:100%;height:100%;display:flex;align-items:center;justify-content:center;background:transparent;overflow:hidden;}svg{max-width:100%;max-height:100%;width:auto;height:auto;}</style>
        </head>
        <body>\(svg)</body>
        </html>
        """
    }
}

// MARK: - Shared Full-Screen Zoomable Image Viewer

struct T3FullScreenImageViewer: View {
    let image: UIImage?
    var svgMarkup: String? = nil
    let title: String

    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var didSave: Bool = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if let ui = image {
                    Image(uiImage: ui)
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(scale)
                        .offset(offset)
                        .gesture(
                            MagnificationGesture()
                                .onChanged { val in
                                    scale = max(1.0, min(5.0, lastScale * val))
                                }
                                .onEnded { _ in
                                    lastScale = scale
                                    if scale <= 1.02 {
                                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                            scale = 1.0
                                            lastScale = 1.0
                                            offset = .zero
                                            lastOffset = .zero
                                        }
                                    }
                                }
                        )
                        .simultaneousGesture(
                            DragGesture()
                                .onChanged { value in
                                    guard scale > 1.02 else { return }
                                    offset = CGSize(
                                        width: lastOffset.width + value.translation.width,
                                        height: lastOffset.height + value.translation.height
                                    )
                                }
                                .onEnded { _ in
                                    lastOffset = offset
                                }
                        )
                        .onTapGesture(count: 2) {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                if scale > 1.05 {
                                    scale = 1.0
                                    lastScale = 1.0
                                    offset = .zero
                                    lastOffset = .zero
                                } else {
                                    scale = 2.5
                                    lastScale = 2.5
                                }
                            }
                        }
                } else if let svgMarkup {
                    InlineHTMLWebView(html: ChatImageThumbnailView.wrapSVG(svgMarkup))
                        .padding()
                } else {
                    ProgressView().tint(.white)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let ui = image {
                    ToolbarItem(placement: .topBarLeading) {
                        HStack(spacing: 14) {
                            Button(didSave ? "已保存" : "保存相册") {
                                UIImageWriteToSavedPhotosAlbum(ui, nil, nil, nil)
                                didSave = true
                            }
                            .foregroundStyle(.white)

                            ShareLink(
                                item: Image(uiImage: ui),
                                preview: SharePreview(title, image: Image(uiImage: ui))
                            ) {
                                Image(systemName: "square.and.arrow.up")
                                    .foregroundStyle(.white)
                            }
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(.white)
                }
            }
        }
    }
}

// MARK: - Code block with Copy & Preview (#43101)

struct CodeBlockView: View {
    @Environment(AppEnvironment.self) private var env: AppEnvironment?
    let code: String
    let language: String?

    @State private var didCopy: Bool = false
    @State private var showPreviewSheet: Bool = false

    private var normalizedLang: String {
        (language ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var isDiffLikeLanguage: Bool {
        ["diff", "patch", "udiff", "git"].contains(normalizedLang)
    }

    private var isPreviewableLanguage: Bool {
        ["html", "htm", "svg", "markdown", "md", "mermaid", "mmd", "csv", "tsv"].contains(normalizedLang)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: T3Spacing.sm) {
                Text(normalizedLang.isEmpty ? "code" : normalizedLang)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(T3Color.textTertiary)
                Spacer()

                if isPreviewableLanguage {
                    Button {
                        showPreviewSheet = true
                    } label: {
                        Label("预览", systemImage: "eye")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(T3Color.primary)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    UIPasteboard.general.string = code
                    didCopy = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        await MainActor.run { didCopy = false }
                    }
                } label: {
                    Label(didCopy ? "已复制" : "复制", systemImage: didCopy ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(didCopy ? T3Color.success : T3Color.textSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, T3Spacing.md)
            .padding(.vertical, 6)
            .background(T3Color.surfaceElevated.opacity(0.6))

            Divider().overlay(T3Color.separator)

            ScrollView(.horizontal, showsIndicators: false) {
                Group {
                    if isDiffLikeLanguage {
                        DiffCodeLines(code: code)
                    } else {
                        Text(code)
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(T3Color.textPrimary)
                            .lineSpacing(3)
                            .multilineTextAlignment(.leading)
                            .textSelection(.enabled)
                    }
                }
                .padding(.horizontal, T3Spacing.md)
                .padding(.vertical, T3Spacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(T3Color.codeSurface)
        .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                .stroke(T3Color.separator, lineWidth: 0.5)
        )
        .sheet(isPresented: $showPreviewSheet) {
            if ["markdown", "md"].contains(normalizedLang) {
                NavigationStack {
                    ScrollView {
                        MarkdownText(source: code)
                            .padding(T3Spacing.lg)
                    }
                    .background(T3Color.surfaceGrouped)
                    .navigationTitle("Markdown 预览")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("关闭") { showPreviewSheet = false }
                        }
                    }
                }
                .environment(env)
            } else if ["mermaid", "mmd"].contains(normalizedLang) {
                NavigationStack {
                    T3MermaidDiagramView(mermaidSource: code)
                        .navigationTitle("流程图预览")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("关闭") { showPreviewSheet = false }
                            }
                        }
                }
            } else if ["csv", "tsv"].contains(normalizedLang) {
                NavigationStack {
                    T3DelimitedTableView(
                        contents: code,
                        delimiter: normalizedLang == "tsv" ? "\t" : ","
                    )
                    .background(T3Color.surfaceGrouped)
                    .navigationTitle("表格预览")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("关闭") { showPreviewSheet = false }
                        }
                    }
                }
            } else {
                HTMLPreviewSheet(title: "网页代码块预览", htmlSource: code)
            }
        }
    }
}

private struct DiffCodeLines: View {
    let code: String

    private var lines: [String] {
        code.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map(String.init)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(foreground(for: line))
                    .multilineTextAlignment(.leading)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func foreground(for line: String) -> Color {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("+++ ") || t.hasPrefix("--- ") || t.hasPrefix("diff --git") || t.hasPrefix("Index: ") {
            return T3Color.textSecondary
        }
        if t.hasPrefix("@@") {
            return T3Color.warning
        }
        guard let c = line.first else { return T3Color.textPrimary }
        switch c {
        case "+": return T3Color.success
        case "-": return T3Color.danger
        default: return T3Color.textPrimary
        }
    }
}
