import CoreGraphics
import Foundation
import SwiftUI
import UIKit

struct MessageTimelineView: View {
    @Environment(AppEnvironment.self) private var env
    @Bindable var store: ThreadStore
    let threadShell: ThreadShell
    var onOpenFileReference: ((String, Int?) -> Void)? = nil
    var onRetryLoad: (() -> Void)? = nil

    @AppStorage("transcriptDensity") private var transcriptDensityRaw: String = TranscriptDensity.comfortable.rawValue
    @AppStorage("accent") private var accentRaw: String = AppAccent.blue.rawValue

    @State private var isNearBottom: Bool = true
    @State private var hasNewWhileScrolledUp: Bool = false
    @State private var visibleTailCount: Int = 40
    @State private var isInitialBottomLockActive: Bool = true
    @State private var userDraggedAway: Bool = false
    @State private var contentOverflowsViewport: Bool = false
    @State private var bottomSettleTask: Task<Void, Never>?

    private let bottomAnchor = "BOTTOM"
    private let pageIncrement = 50

    private var allRows: [ThreadTimelineRow] {
        store.timelineRows
    }

    private var hiddenOlderCount: Int {
        max(0, allRows.count - visibleTailCount)
    }

    private var displayedRows: [ThreadTimelineRow] {
        if hiddenOlderCount > 0 {
            return Array(allRows.suffix(visibleTailCount))
        }
        return allRows
    }

    var body: some View {
        ScrollViewReader { proxy in
            GeometryReader { viewport in
                ZStack(alignment: .bottom) {
                    if store.isLoadingInitial && allRows.isEmpty {
                        ThreadTimelineLoadingView(
                            serverName: env.activeServerDisplayName,
                            accentColor: accentColor,
                            isStalled: store.loadStalled,
                            onRetry: onRetryLoad
                        )
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: messageSpacing) {
                                if hiddenOlderCount > 0 {
                                    loadOlderBanner(proxy: proxy)
                                }

                                if displayedRows.isEmpty {
                                    emptyState.padding(.top, 96)
                                } else {
                                    ForEach(displayedRows) { row in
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
                        .defaultScrollAnchor(.bottom)
                        .background(T3Color.surfaceGrouped)
                        .contentShape(Rectangle())
                        .scrollDismissesKeyboard(.interactively)
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 8)
                                .onChanged { value in
                                    if value.translation.height > 14 && (contentOverflowsViewport || displayedRows.count > 4) {
                                        userDraggedAway = true
                                        isInitialBottomLockActive = false
                                        bottomSettleTask?.cancel()
                                    }
                                }
                        )
                        .onTapGesture {
                            UIApplication.dismissKeyboard()
                        }
                        .coordinateSpace(name: "messageTimeline")
                        .onPreferenceChange(BottomAnchorMaxYKey.self) { maxY in
                            let overflows = maxY > viewport.size.height + 24
                            if overflows != contentOverflowsViewport {
                                contentOverflowsViewport = overflows
                            }
                            guard !isInitialBottomLockActive else { return }
                            let near = (maxY - viewport.size.height) <= 160
                            if near != isNearBottom {
                                isNearBottom = near
                                if near {
                                    hasNewWhileScrolledUp = false
                                    userDraggedAway = false
                                }
                            }
                        }
                        .onAppear {
                            userDraggedAway = false
                            isNearBottom = true
                            isInitialBottomLockActive = true
                            if !displayedRows.isEmpty {
                                scheduleReliableScrollToBottom(proxy: proxy)
                            }
                        }
                        .onDisappear {
                            bottomSettleTask?.cancel()
                            bottomSettleTask = nil
                        }
                        .onChange(of: store.snapshotRevision) { _, _ in
                            // Initial cache load or live server snapshot arrived: always land on latest message
                            if !userDraggedAway {
                                isNearBottom = true
                                hasNewWhileScrolledUp = false
                                isInitialBottomLockActive = true
                                scheduleReliableScrollToBottom(proxy: proxy)
                            }
                        }
                        .onChange(of: store.latestUserSendRevision) { _, _ in
                            userDraggedAway = false
                            isNearBottom = true
                            hasNewWhileScrolledUp = false
                            scheduleReliableScrollToBottom(proxy: proxy, animatedFirst: true)
                        }
                        .onChange(of: allRows.count) { oldCount, newCount in
                            guard newCount > oldCount else { return }
                            if oldCount == 0 || isInitialBottomLockActive {
                                scheduleReliableScrollToBottom(proxy: proxy)
                            } else {
                                handleStreamUpdate(proxy: proxy, animated: true)
                            }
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
                    }

                    HStack {
                        // Floating Reconnecting / Syncing / Working Pill
                        if env.connectionStatus == .reconnecting {
                            floatingStatusPill(
                                text: "连接已断开 · 正在重连服务器…",
                                tint: T3Color.warning,
                                isSpinning: true
                            )
                        } else if store.isSyncingFromCache && !allRows.isEmpty {
                            floatingStatusPill(
                                text: "正在同步最新消息…",
                                tint: accentColor,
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

                        if !isNearBottom && !displayedRows.isEmpty && !store.isLoadingInitial {
                            jumpToLatestButton(proxy: proxy)
                        }
                    }
                    .padding(.horizontal, T3Spacing.lg)
                    .padding(.bottom, T3Spacing.sm)
                }
                .animation(.spring(response: 0.32, dampingFraction: 0.85), value: isNearBottom)
                .animation(.easeInOut(duration: 0.2), value: hasNewWhileScrolledUp)
                .animation(.easeInOut(duration: 0.2), value: store.isLoadingInitial)
            }
        }
    }

    private func loadOlderBanner(proxy: ScrollViewProxy) -> some View {
        HStack(spacing: T3Spacing.sm) {
            Button {
                let anchorId = displayedRows.first?.id
                userDraggedAway = true
                isInitialBottomLockActive = false
                visibleTailCount += pageIncrement
                if let anchorId {
                    DispatchQueue.main.async {
                        proxy.scrollTo(anchorId, anchor: .top)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 12, weight: .semibold))
                    Text("加载更早的记录（还有 \(hiddenOlderCount) 条）")
                        .font(T3Typography.caption.weight(.semibold))
                }
                .foregroundStyle(accentColor)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(T3Color.surfaceElevated, in: Capsule())
                .overlay(Capsule().stroke(T3Color.separator, lineWidth: 0.6))
            }
            .buttonStyle(.plain)

            if hiddenOlderCount > pageIncrement {
                Button("全部") {
                    let anchorId = displayedRows.first?.id
                    userDraggedAway = true
                    isInitialBottomLockActive = false
                    visibleTailCount = allRows.count
                    if let anchorId {
                        DispatchQueue.main.async {
                            proxy.scrollTo(anchorId, anchor: .top)
                        }
                    }
                }
                .font(T3Typography.caption.weight(.medium))
                .foregroundStyle(T3Color.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(T3Color.surfaceMuted, in: Capsule())
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, T3Spacing.xs)
    }

    private func scheduleReliableScrollToBottom(proxy: ScrollViewProxy, animatedFirst: Bool = false) {
        bottomSettleTask?.cancel()
        if animatedFirst {
            withAnimation(.easeOut(duration: 0.18)) {
                proxy.scrollTo(bottomAnchor, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(bottomAnchor, anchor: .bottom)
        }

        bottomSettleTask = Task { @MainActor in
            // Re-pin after LazyVStack finishes measuring tall Markdown / code / image rows
            for delayNs: UInt64 in [55_000_000, 140_000_000, 260_000_000] {
                try? await Task.sleep(nanoseconds: delayNs)
                guard !Task.isCancelled, !userDraggedAway else {
                    isInitialBottomLockActive = false
                    return
                }
                proxy.scrollTo(bottomAnchor, anchor: .bottom)
            }
            isInitialBottomLockActive = false
            isNearBottom = true
            hasNewWhileScrolledUp = false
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
    private func rowView(_ row: ThreadTimelineRow) -> some View {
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

    private var latestActivitySignature: String {
        guard let last = store.activities.last else { return "" }
        return last.id + ":" + last.kind
    }

    private func handleStreamUpdate(proxy: ScrollViewProxy, animated: Bool) {
        if isNearBottom && !userDraggedAway {
            if animated {
                withAnimation(.easeOut(duration: 0.16)) {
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
        let label = hasNewWhileScrolledUp || isStreaming ? "新消息" : "最新消息"
        return Button {
            userDraggedAway = false
            isNearBottom = true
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

// MARK: - Animated Shimmer Skeleton Loading View

private struct ThreadTimelineLoadingView: View {
    let serverName: String
    let accentColor: Color
    let isStalled: Bool
    var onRetry: (() -> Void)? = nil

    @State private var pulse: Bool = false

    var body: some View {
        ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: T3Spacing.md) {
                    skeletonBubble(isUser: true, lineFractions: [0.62, 0.38])
                    skeletonBubble(isUser: false, lineFractions: [0.92, 0.85, 0.72, 0.48])
                    skeletonActivityChip
                    skeletonBubble(isUser: false, lineFractions: [0.88, 0.78, 0.56])
                    skeletonBubble(isUser: true, lineFractions: [0.54])
                    skeletonBubble(isUser: false, lineFractions: [0.94, 0.82, 0.64])
                }
                .padding(.horizontal, T3Spacing.lg)
                .padding(.top, T3Spacing.lg)
                .opacity(pulse ? 0.52 : 0.92)
            }
            .scrollDisabled(true)
            .allowsHitTesting(false)

            VStack(spacing: T3Spacing.sm) {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("正在加载远程会话…")
                            .font(T3Typography.callout.weight(.semibold))
                            .foregroundStyle(T3Color.textPrimary)
                        Text("连接自 \(serverName)")
                            .font(T3Typography.caption)
                            .foregroundStyle(T3Color.textTertiary)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(T3Color.surfaceElevated.opacity(0.96), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(T3Color.separator, lineWidth: 0.7)
                )
                .shadow(color: .black.opacity(0.14), radius: 12, y: 4)

                if isStalled, let onRetry {
                    Button {
                        onRetry()
                    } label: {
                        Label("网络响应较慢 · 轻点重新拉取", systemImage: "arrow.clockwise")
                            .font(T3Typography.caption.weight(.semibold))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(T3Color.surfaceElevated, in: Capsule())
                            .overlay(Capsule().stroke(accentColor.opacity(0.35), lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(T3Color.surfaceGrouped)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }

    private func skeletonBubble(isUser: Bool, lineFractions: [CGFloat]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !isUser {
                HStack(spacing: 6) {
                    Circle()
                        .fill(accentColor.opacity(0.45))
                        .frame(width: 6, height: 6)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(T3Color.surfaceMuted)
                        .frame(width: 56, height: 9)
                }
            }
            ForEach(Array(lineFractions.enumerated()), id: \.offset) { _, frac in
                GeometryReader { geo in
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(T3Color.surfaceMuted)
                        .frame(width: max(48, geo.size.width * frac), height: 12)
                }
                .frame(height: 12)
            }
        }
        .padding(T3Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: T3Radius.lg, style: .continuous)
                .fill(isUser ? T3Color.userBubble : T3Color.surfaceElevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: T3Radius.lg, style: .continuous)
                .stroke(T3Color.separator, lineWidth: 0.5)
        )
    }

    private var skeletonActivityChip: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(accentColor.opacity(0.22))
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 5) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(T3Color.surfaceMuted)
                    .frame(width: 120, height: 10)
                RoundedRectangle(cornerRadius: 4)
                    .fill(T3Color.surfaceMuted.opacity(0.75))
                    .frame(width: 190, height: 9)
            }
            Spacer()
        }
        .padding(.horizontal, T3Spacing.md)
        .padding(.vertical, T3Spacing.sm)
        .background(T3Color.surfaceElevated.opacity(0.65), in: RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                .stroke(T3Color.separator, lineWidth: 0.5)
        )
    }
}

private struct BottomAnchorMaxYKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}
