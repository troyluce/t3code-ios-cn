import Foundation
import SwiftUI
import UIKit

struct MessageTimelineView: View {
    @Environment(AppEnvironment.self) private var env
    @Bindable var store: ThreadStore
    let threadShell: ThreadShell
    var onOpenFileReference: ((String, Int?) -> Void)? = nil

    @AppStorage("transcriptDensity") private var transcriptDensityRaw: String = TranscriptDensity.comfortable.rawValue
    @AppStorage("accent") private var accentRaw: String = AppAccent.blue.rawValue

    @State private var isNearBottom: Bool = true
    @State private var didInitialScroll: Bool = false
    @State private var hasNewWhileScrolledUp: Bool = false

    private let bottomAnchor = "BOTTOM"

    var body: some View {
        ScrollViewReader { proxy in
            GeometryReader { viewport in
                ZStack(alignment: .bottom) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: messageSpacing) {
                            if rows.isEmpty {
                                emptyState.padding(.top, 96)
                            } else {
                                ForEach(rows) { row in
                                    rowView(row)
                                }
                            }
                            Color.clear
                                .frame(height: 1)
                                .id(bottomAnchor)
                                .background(
                                    GeometryReader { anchorGeo in
                                        Color.clear.preference(
                                            key: BottomAnchorMaxYKey.self,
                                            value: anchorGeo.frame(in: .named("messageTimeline")).maxY
                                        )
                                    }
                                )
                        }
                        .padding(.horizontal, horizontalPadding)
                        .padding(.top, T3Spacing.md)
                        .padding(.bottom, T3Spacing.xxl + 16)
                    }
                    .background(T3Color.surfaceGrouped)
                    .contentShape(Rectangle())
                    .scrollDismissesKeyboard(.interactively)
                    .onTapGesture {
                        UIApplication.dismissKeyboard()
                    }
                    .coordinateSpace(name: "messageTimeline")
                    .onPreferenceChange(BottomAnchorMaxYKey.self) { maxY in
                        let near = (maxY - viewport.size.height) <= 140
                        if near != isNearBottom {
                            isNearBottom = near
                            if near { hasNewWhileScrolledUp = false }
                        }
                    }
                    .onChange(of: rows.count) { _, _ in
                        handleStreamUpdate(proxy: proxy, animated: true)
                    }
                    .onChange(of: store.messages.last?.text) { _, _ in
                        handleStreamUpdate(proxy: proxy, animated: false)
                    }
                    .onChange(of: store.messages.last?.attachments?.count) { _, _ in
                        handleStreamUpdate(proxy: proxy, animated: false)
                    }
                    .onChange(of: latestActivitySignature) { _, _ in
                        handleStreamUpdate(proxy: proxy, animated: false)
                    }
                    .onAppear {
                        guard !didInitialScroll else { return }
                        didInitialScroll = true
                        DispatchQueue.main.async {
                            proxy.scrollTo(bottomAnchor, anchor: .bottom)
                        }
                    }

                    HStack {
                        // Floating Reconnecting / Working Pill (#25471)
                        if env.connectionStatus == .reconnecting {
                            floatingStatusPill(
                                text: "连接已断开 · 正在重连服务器…",
                                tint: T3Color.warning,
                                isSpinning: true
                            )
                        } else if store.isTurnRunning {
                            floatingStatusPill(
                                text: store.activeActivityTitle ?? "正在思考与执行…",
                                tint: accentColor,
                                isSpinning: true
                            )
                        }

                        Spacer(minLength: 8)

                        if !isNearBottom && !rows.isEmpty {
                            jumpToLatestButton(proxy: proxy)
                        }
                    }
                    .padding(.horizontal, T3Spacing.lg)
                    .padding(.bottom, T3Spacing.sm)
                }
                .animation(.spring(response: 0.32, dampingFraction: 0.85), value: isNearBottom)
                .animation(.easeInOut(duration: 0.2), value: hasNewWhileScrolledUp)
            }
        }
    }

    private func floatingStatusPill(text: String, tint: Color, isSpinning: Bool) -> some View {
        HStack(spacing: 6) {
            if isSpinning {
                ProgressView()
                    .controlSize(.mini)
                    .tint(tint)
            }
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(T3Color.textPrimary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            Capsule().fill(T3Color.surfaceElevated.opacity(0.95))
        )
        .overlay(
            Capsule().stroke(tint.opacity(0.35), lineWidth: 0.7)
        )
        .shadow(color: .black.opacity(0.14), radius: 6, y: 2)
    }

    private var projectWorkspaceRoot: String? {
        env.threadList.project(id: threadShell.projectId)?.workspaceRoot
    }

    @ViewBuilder
    private func rowView(_ row: TimelineRow) -> some View {
        switch row {
        case .message(let message):
            MessageBubble(
                role: message.role,
                text: message.text,
                attachments: message.attachments,
                isStreaming: message.streaming,
                timestamp: message.createdAt,
                threadId: threadShell.id,
                workspaceRoot: projectWorkspaceRoot,
                onOpenFileReference: onOpenFileReference
            )
            .id(row.id)
        case .activity(let activity):
            ActivityRow(
                activity: activity,
                threadId: threadShell.id,
                onOpenFileReference: onOpenFileReference
            )
            .id(row.id)
        }
    }

    private enum TimelineRow: Identifiable {
        case message(Message)
        case activity(RenderableActivity)

        var id: String {
            switch self {
            case .message(let m): return "msg:" + m.id.rawValue
            case .activity(let a): return "act:" + a.id
            }
        }

        var createdAt: Date {
            switch self {
            case .message(let m): return m.createdAt
            case .activity(let a): return a.createdAt
            }
        }

        var sortRank: Int {
            switch self {
            case .activity: return 0
            case .message: return 1
            }
        }
    }

    private var rows: [TimelineRow] {
        let activityRows: [TimelineRow] = RenderableActivity
            .collapse(store.activities)
            .map { TimelineRow.activity($0) }
        let messageRows: [TimelineRow] = store.messages.map { TimelineRow.message($0) }
        return (activityRows + messageRows).sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.sortRank < rhs.sortRank
        }
    }

    private var latestActivitySignature: String {
        guard let last = store.activities.last else { return "" }
        return last.id + ":" + last.kind
    }

    private func handleStreamUpdate(proxy: ScrollViewProxy, animated: Bool) {
        if isNearBottom {
            if animated {
                withAnimation(.easeOut(duration: 0.18)) {
                    proxy.scrollTo(bottomAnchor, anchor: .bottom)
                }
            } else {
                proxy.scrollTo(bottomAnchor, anchor: .bottom)
            }
        } else {
            hasNewWhileScrolledUp = true
        }
    }

    private func jumpToLatestButton(proxy: ScrollViewProxy) -> some View {
        let isStreaming = store.messages.last?.streaming == true
        let label = hasNewWhileScrolledUp || isStreaming ? "新消息" : "底部"
        return Button {
            hasNewWhileScrolledUp = false
            withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                proxy.scrollTo(bottomAnchor, anchor: .bottom)
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: hasNewWhileScrolledUp || isStreaming
                      ? "arrow.down.circle.fill" : "arrow.down")
                    .font(.system(size: 13, weight: .semibold))
                Text(label)
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(accentColor)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(T3Color.surfaceElevated))
            .overlay(Capsule().stroke(T3Color.separator, lineWidth: 0.6))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var density: TranscriptDensity {
        TranscriptDensity(rawValue: transcriptDensityRaw) ?? .comfortable
    }

    private var messageSpacing: CGFloat {
        density == .compact ? T3Spacing.sm : T3Spacing.md
    }

    private var horizontalPadding: CGFloat {
        density == .compact ? T3Spacing.lg : T3Spacing.xl
    }

    private var accentColor: Color {
        AppAccent.color(for: accentRaw)
    }

    private var emptyState: some View {
        VStack(spacing: T3Spacing.md) {
            Image(systemName: "sparkles")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(accentColor)
                .frame(width: 48, height: 48)
                .background(T3Color.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                        .stroke(T3Color.separator, lineWidth: 0.5)
                )
            VStack(spacing: T3Spacing.xs) {
                Text("就绪")
                    .font(T3Typography.headline)
                    .foregroundStyle(T3Color.textPrimary)
                Text("发送消息，开始或继续此编码会话。")
                    .font(T3Typography.callout)
                    .foregroundStyle(T3Color.textSecondary)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct BottomAnchorMaxYKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}
