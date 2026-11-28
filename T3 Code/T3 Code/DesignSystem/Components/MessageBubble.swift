import Foundation
import SwiftUI
import UIKit

struct MessageBubble: View {
    let role: MessageRole
    let text: String
    let attachments: [ChatImageAttachment]?
    let isStreaming: Bool
    let timestamp: Date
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
                    userPlainText
                }
            } else if !text.isEmpty {
                MarkdownText(
                    source: text,
                    baseFont: textFont,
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
                        HStack(spacing: 6) {
                            Image(systemName: "doc.fill")
                                .font(.caption)
                                .foregroundStyle(T3Color.primary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(att.name.isEmpty ? "附件文件" : att.name)
                                    .font(T3Typography.caption.weight(.medium))
                                    .foregroundStyle(T3Color.textPrimary)
                                    .lineLimit(1)
                                Text(att.formattedSize)
                                    .font(.system(size: 10))
                                    .foregroundStyle(T3Color.textTertiary)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(T3Color.surfaceMuted, in: RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
                    } else {
                        ChatImageThumbnailView(attachment: att)
                    }
                }
            }
        }
    }
}

// MARK: - Chat image thumbnail with full-screen zoom & save

private struct ChatImageThumbnailView: View {
    let attachment: ChatImageAttachment
    @State private var showFullScreen: Bool = false

    private let thumbWidth: CGFloat = 160
    private let thumbHeight: CGFloat = 120

    var body: some View {
        Button {
            showFullScreen = true
        } label: {
            thumbnailBody
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showFullScreen) {
            FullScreenImageSheet(attachment: attachment)
        }
    }

    @ViewBuilder
    private var thumbnailBody: some View {
        if let urlStr = attachment.url, let url = URL(string: urlStr) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                case .failure:
                    placeholder
                case .empty:
                    ProgressView()
                @unknown default:
                    placeholder
                }
            }
            .frame(width: thumbWidth, height: thumbHeight)
            .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
        } else if let dataUrl = attachment.dataUrl,
                  let data = Self.dataFromDataURL(dataUrl),
                  let ui = UIImage(data: data) {
            Image(uiImage: ui)
                .resizable()
                .scaledToFill()
                .frame(width: thumbWidth, height: thumbHeight)
                .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: T3Radius.md)
            .fill(T3Color.surfaceMuted)
            .frame(width: thumbWidth, height: thumbHeight)
            .overlay {
                Image(systemName: "photo")
                    .foregroundStyle(T3Color.textTertiary)
            }
    }

    static func dataFromDataURL(_ string: String) -> Data? {
        if let range = string.range(of: ";base64,", range: string.startIndex..<string.endIndex) {
            let b64 = String(string[range.upperBound...])
            return Data(base64Encoded: b64)
        }
        return Data(base64Encoded: string)
    }
}

private struct FullScreenImageSheet: View {
    let attachment: ChatImageAttachment
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1.0
    @State private var didSave: Bool = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let dataUrl = attachment.dataUrl,
                   let data = ChatImageThumbnailView.dataFromDataURL(dataUrl),
                   let ui = UIImage(data: data) {
                    Image(uiImage: ui)
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(scale)
                        .gesture(
                            MagnificationGesture()
                                .onChanged { value in scale = max(1.0, min(4.0, value)) }
                        )
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button(didSave ? "已保存" : "保存相册") {
                                    UIImageWriteToSavedPhotosAlbum(ui, nil, nil, nil)
                                    didSave = true
                                }
                                .foregroundStyle(.white)
                            }
                        }
                } else if let urlStr = attachment.url, let url = URL(string: urlStr) {
                    AsyncImage(url: url) { phase in
                        if case .success(let image) = phase {
                            image.resizable().scaledToFit()
                        } else {
                            ProgressView().tint(.white)
                        }
                    }
                }
            }
            .navigationTitle(attachment.name.isEmpty ? "图片预览" : attachment.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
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
        ["html", "htm", "svg", "markdown", "md"].contains(normalizedLang)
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
            } else {
                HTMLPreviewSheet(title: "代码块预览", htmlSource: code)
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
