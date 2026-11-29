import Foundation
import SwiftUI
import UIKit

/// Compact inline timeline row that renders a single agent activity (tool run,
/// task progress, file edit) between assistant/user messages.
///
/// Designed for mobile chat: small footprint, leading tone bar, optional
/// tap-to-expand for details that would otherwise dominate the timeline.
struct ActivityRow: View {
    let activity: RenderableActivity
    var threadId: ThreadID? = nil
    var onOpenFileReference: ((String, Int?) -> Void)? = nil
    @State private var isExpanded: Bool = false
    @AppStorage("accent") private var accentRaw: String = AppAccent.blue.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggleExpanded) {
                summaryRow
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
            .disabled(!hasExpansion)

            if let htmlRender = activity.htmlRender {
                T3InlineHtmlRenderCard(mode: .htmlRender(htmlRender))
                    .padding(.top, T3Spacing.sm)
            } else if let mcpApp = activity.mcpApp {
                T3InlineHtmlRenderCard(mode: .mcpApp(mcpApp))
                    .padding(.top, T3Spacing.sm)
            }

            if activity.toolOutputImageCount > 0, let itemId = activity.toolOutputItemId {
                let resolvedThread = threadId ?? activity.toolOutputThreadId.map(ThreadID.init(rawValue:))
                if let resolvedThread {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: T3Spacing.sm) {
                            ForEach(0..<activity.toolOutputImageCount, id: \.self) { idx in
                                ToolOutputImageThumbnail(
                                    threadId: resolvedThread,
                                    itemId: itemId,
                                    index: idx,
                                    title: activity.title
                                )
                            }
                        }
                    }
                    .padding(.top, T3Spacing.sm)
                }
            }

            if isExpanded {
                expandedDetail
                    .padding(.top, T3Spacing.sm)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, T3Spacing.md)
        .padding(.vertical, T3Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(T3Color.surfaceElevated.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(toneColor)
                .frame(width: 2.5)
                .padding(.vertical, 6)
        }
        .overlay(
            RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                .stroke(T3Color.separator, lineWidth: 0.5)
        )
        .animation(.easeInOut(duration: 0.18), value: isExpanded)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(hasExpansion ? "轻点两下\(isExpanded ? "收起" : "展开")详情" : "")
    }

    private var summaryRow: some View {
        HStack(alignment: .top, spacing: T3Spacing.sm) {
            iconView
            VStack(alignment: .leading, spacing: 2) {
                Text(activity.title)
                    .font(T3Typography.footnote.weight(.semibold))
                    .foregroundStyle(T3Color.textPrimary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let preview = inlinePreview {
                    Text(preview)
                        .font(.system(.caption, design: previewIsCommand ? .monospaced : .default))
                        .foregroundStyle(T3Color.textSecondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if hasExpansion {
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(T3Color.textTertiary)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var iconView: some View {
        ZStack {
            Circle()
                .fill(toneColor.opacity(0.16))
                .frame(width: 22, height: 22)
            if activity.isInProgress {
                ProgressView()
                    .controlSize(.mini)
                    .tint(toneColor)
            } else {
                Image(systemName: activity.iconName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(toneColor)
            }
        }
        .padding(.top, 1)
    }

    @ViewBuilder
    private var expandedDetail: some View {
        VStack(alignment: .leading, spacing: T3Spacing.sm) {
            if let command = activity.command, !command.isEmpty {
                Text(command)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(T3Color.textPrimary)
                    .lineSpacing(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, T3Spacing.sm)
                    .padding(.vertical, 6)
                    .background(T3Color.surfaceMuted,
                                in: RoundedRectangle(cornerRadius: T3Radius.sm, style: .continuous))
                    .textSelection(.enabled)
            }
            if !activity.changedFiles.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(activity.changedFiles.enumerated()), id: \.offset) { _, file in
                        Button {
                            onOpenFileReference?(file, nil)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: DocumentPreviewClassifier.classify(fileName: file, mimeType: nil).systemIconName)
                                    .font(.system(size: 9))
                                    .foregroundStyle(onOpenFileReference != nil ? T3Color.primary : T3Color.textTertiary)
                                Text(file)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(onOpenFileReference != nil ? T3Color.primary : T3Color.textSecondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(onOpenFileReference == nil)
                    }
                }
            }
            if let detail = expandableDetail {
                Text(detail)
                    .font(T3Typography.footnote)
                    .foregroundStyle(T3Color.textSecondary)
                    .lineSpacing(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
        }
    }

    // MARK: - Derivations

    private var inlinePreview: String? {
        if let command = activity.command, !command.isEmpty {
            return firstLine(command)
        }
        if !activity.changedFiles.isEmpty {
            if activity.changedFiles.count == 1 {
                return activity.changedFiles[0]
            }
            return "\(activity.changedFiles.count) 个文件"
        }
        if let detail = activity.detail, !detail.isEmpty {
            return firstLine(detail)
        }
        return nil
    }

    private var previewIsCommand: Bool {
        activity.command?.isEmpty == false
    }

    /// Detail to show in expanded view — only when it has more than what's
    /// already in the inline preview (multi-line or long).
    private var expandableDetail: String? {
        guard let detail = activity.detail else { return nil }
        if detail.contains("\n") || detail.count > 80 { return detail }
        return nil
    }

    private var hasExpansion: Bool {
        if let command = activity.command, !command.isEmpty { return true }
        if !activity.changedFiles.isEmpty { return true }
        return expandableDetail != nil
    }

    private func firstLine(_ s: String) -> String {
        if let nl = s.firstIndex(of: "\n") {
            return String(s[..<nl])
        }
        return s
    }

    private var toneColor: Color {
        switch activity.tone {
        case .info: T3Color.textSecondary
        case .tool: AppAccent.color(for: accentRaw)
        case .thinking: T3Color.warning
        case .error: T3Color.danger
        case .approval: T3Color.warning
        case .success: T3Color.success
        }
    }

    private func toggleExpanded() {
        guard hasExpansion else { return }
        isExpanded.toggle()
    }

    private var accessibilityLabel: String {
        var parts: [String] = [activity.title]
        if let preview = inlinePreview { parts.append(preview) }
        return parts.joined(separator: ", ")
    }
}

private struct ToolOutputImageThumbnail: View {
    @Environment(AppEnvironment.self) private var env: AppEnvironment?
    let threadId: ThreadID
    let itemId: String
    let index: Int
    let title: String

    @State private var loadedImage: UIImage?
    @State private var failed: Bool = false
    @State private var retryCount: Int = 0
    @State private var showFullScreen: Bool = false

    private var cacheKey: String {
        "\(env?.activeProfileID ?? "default")|toolimg|\(threadId.rawValue)|\(itemId)|\(index)"
    }

    var body: some View {
        Button {
            if failed {
                retryCount += 1
            } else if loadedImage != nil {
                showFullScreen = true
            }
        } label: {
            if let ui = loadedImage {
                Image(uiImage: ui)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 168, height: 112)
                    .clipShape(RoundedRectangle(cornerRadius: T3Radius.sm, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: T3Radius.sm, style: .continuous)
                            .stroke(T3Color.separator, lineWidth: 0.5)
                    )
            } else {
                RoundedRectangle(cornerRadius: T3Radius.sm, style: .continuous)
                    .fill(T3Color.surfaceMuted)
                    .frame(width: 168, height: 112)
                    .overlay {
                        if failed {
                            Text("重试加载截图")
                                .font(.system(size: 11))
                                .foregroundStyle(T3Color.textTertiary)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
            }
        }
        .buttonStyle(.plain)
        .task(id: "\(cacheKey)|\(retryCount)|\(env?.connectionStatus == .connected)") {
            if let cached = T3ResolvedImageCache.image(for: cacheKey) {
                loadedImage = cached
                return
            }
            guard let client = env?.client else { return }
            do {
                let data = try await client.fetchToolOutputImageData(threadId: threadId, itemId: itemId, index: index)
                if let ui = UIImage(data: data) {
                    T3ResolvedImageCache.store(ui, for: cacheKey)
                    await MainActor.run {
                        loadedImage = ui
                        failed = false
                    }
                } else {
                    await MainActor.run { failed = true }
                }
            } catch {
                await MainActor.run { failed = true }
            }
        }
        .sheet(isPresented: $showFullScreen) {
            T3FullScreenImageViewer(image: loadedImage, title: title)
        }
    }
}
