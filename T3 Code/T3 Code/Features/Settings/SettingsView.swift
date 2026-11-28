import Foundation
import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    var isModal: Bool = true

    @State private var searchText: String = ""
    @State private var confirmSignOut: Bool = false
    @State private var didCopyURL: Bool = false
    @State private var isRefreshingConfig: Bool = false
    @State private var showPairNewServerSheet: Bool = false
    @State private var switchingProfileID: SavedServerProfile.ID?
    @State private var renamingProfile: SavedServerProfile?
    @State private var renameDraft: String = ""
    @State private var pendingDeleteProfile: SavedServerProfile?

    @AppStorage("appearance") private var appearanceRaw: String = AppAppearance.system.rawValue
    @AppStorage("mobileThemeId") private var mobileThemeRaw: String = MobileThemeID.t3Code.rawValue
    @AppStorage("accent") private var accentRaw: String = AppAccent.blue.rawValue
    @AppStorage("tabBarStyle") private var tabBarStyleRaw: String = MobileTabBarStyle.floating.rawValue
    @AppStorage("workspaceTabsOrder") private var workspaceTabsCSV: String = WorkspaceTabItem.defaultCSV
    @AppStorage("defaultFollowUpBehavior") private var followUpRaw: String = FollowUpBehavior.steer.rawValue
    @AppStorage("transcriptDensity") private var transcriptDensityRaw: String = TranscriptDensity.comfortable.rawValue
    @AppStorage("composerSize") private var composerSizeRaw: String = ComposerSize.comfortable.rawValue

    private var accentColor: Color {
        _ = mobileThemeRaw
        return AppAccent.color(for: accentRaw)
    }

    private func matchesSearch(_ keywords: String) -> Bool {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        return keywords.localizedCaseInsensitiveContains(q)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                T3Color.surfaceGrouped.ignoresSafeArea()

                VStack(spacing: 0) {
                    headerBar
                        .padding(.horizontal, T3Spacing.lg)
                        .padding(.top, T3Spacing.md)
                        .padding(.bottom, T3Spacing.sm)

                    searchField
                        .padding(.horizontal, T3Spacing.lg)
                        .padding(.bottom, T3Spacing.md)

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: T3Spacing.xl) {
                            if matchesSearch("连接 服务器 配对 切换 重命名 环境 URL 令牌") {
                                connectionSection
                            }
                            if matchesSearch("外观 主题 深色 浅色 颜色 底部 导航 标签 胶囊 T3 Chat Grove Ocean Ember Iris") {
                                appearanceAndNavigationSection
                            }
                            if matchesSearch("聊天 发送 引导 排队 重跑 间距 输入框 高度") {
                                chatSection
                            }
                            if matchesSearch("自动化 定时任务 计划 cron webhook 归档 会话") {
                                automationAndThreadsSection
                            }
                            if matchesSearch("主机 资源 CPU 内存 磁盘 服务商 模型 权限 服务器") {
                                hostAndProvidersSection
                            }
                            if matchesSearch("关于 版本 官网 账户 退出 登录") {
                                aboutAndAccountSection
                            }
                        }
                        .padding(.horizontal, T3Spacing.lg)
                        .padding(.bottom, isModal ? T3Spacing.xxxl : 96)
                    }
                    .scrollIndicators(.hidden)
                }
            }
            .navigationBarHidden(true)
            .overlay(alignment: .top) {
                if didCopyURL {
                    Text("已复制到剪贴板")
                        .font(T3Typography.caption.weight(.semibold))
                        .padding(.horizontal, T3Spacing.md)
                        .padding(.vertical, T3Spacing.sm)
                        .background(T3Color.surfaceElevated, in: Capsule())
                        .overlay(Capsule().stroke(T3Color.separator, lineWidth: 0.5))
                        .padding(.top, T3Spacing.sm)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.85), value: didCopyURL)
            .sheet(isPresented: $showPairNewServerSheet) {
                ConnectionSetupView(isSheetModal: true)
                    .environment(env)
            }
            .confirmationDialog(
                "退出此服务器？",
                isPresented: $confirmSignOut,
                titleVisibility: .visible
            ) {
                Button("退出登录", role: .destructive) {
                    Task {
                        await env.signOut()
                        if isModal { dismiss() }
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("当前服务器的登录令牌将从此 iPhone 移除。")
            }
            .confirmationDialog(
                "删除已保存的服务器？",
                isPresented: Binding(get: { pendingDeleteProfile != nil },
                                     set: { if !$0 { pendingDeleteProfile = nil } }),
                titleVisibility: .visible,
                presenting: pendingDeleteProfile
            ) { profile in
                Button("删除", role: .destructive) {
                    let target = profile
                    pendingDeleteProfile = nil
                    Task { await env.removeProfile(id: target.id) }
                }
                Button("取消", role: .cancel) { pendingDeleteProfile = nil }
            } message: { profile in
                Text("从此设备移除“\(profile.name)”？")
            }
            .sheet(item: $renamingProfile) { profile in
                NavigationStack {
                    Form {
                        TextField("服务器名称", text: $renameDraft)
                            .textInputAutocapitalization(.never)
                    }
                    .navigationTitle("重命名服务器")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { renamingProfile = nil }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("保存") {
                                env.renameProfile(id: profile.id, name: renameDraft)
                                renamingProfile = nil
                            }
                            .disabled(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
                .presentationDetents([.height(220)])
            }
        }
    }

    // MARK: - Header & Search

    private var headerBar: some View {
        HStack(spacing: T3Spacing.sm) {
            Text("设置")
                .font(T3Typography.title)
                .foregroundStyle(T3Color.textPrimary)
            Spacer()
            ConnectionPill(state: env.connectionStatus)
            if isModal {
                T3Style.ToolbarChip(action: { dismiss() }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(T3Color.textPrimary)
                }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: T3Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14))
                .foregroundStyle(T3Color.textTertiary)
            TextField("搜索设置项（主题、服务器、定时任务…）", text: $searchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(T3Typography.callout)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(T3Color.textTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, T3Spacing.md)
        .frame(height: 38)
        .background(T3Color.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                .stroke(T3Color.separator, lineWidth: 0.5)
        )
    }

    // MARK: - 1. Connections & Environments (#31948)

    private var connectionHeadline: String {
        switch env.connectionStatus {
        case .connected: return "已连接"
        case .connecting: return "连接中…"
        case .reconnecting: return "断线重连中…"
        case .offline: return "离线"
        case .error: return "连接异常"
        }
    }

    private var connectionSection: some View {
        VStack(alignment: .leading, spacing: T3Spacing.sm) {
            HStack {
                T3Style.SectionHeader(title: "连接与多服务器")
                Spacer()
                Button {
                    showPairNewServerSheet = true
                } label: {
                    Label("配对新服务器", systemImage: "plus.circle.fill")
                        .font(T3Typography.caption.weight(.semibold))
                        .foregroundStyle(accentColor)
                }
                .buttonStyle(.plain)
            }

            T3Style.Card {
                VStack(alignment: .leading, spacing: T3Spacing.md) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: T3Spacing.xs) {
                            Text(connectionHeadline)
                                .font(T3Typography.headline)
                                .foregroundStyle(T3Color.textPrimary)
                            if case .configured(let url) = env.sessionState {
                                Text(url.absoluteString)
                                    .font(T3Typography.code)
                                    .foregroundStyle(T3Color.textSecondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            } else {
                                Text("尚未配对远程服务器")
                                    .font(T3Typography.callout)
                                    .foregroundStyle(T3Color.textSecondary)
                            }
                        }
                        Spacer(minLength: T3Spacing.sm)
                        if case .configured(let url) = env.sessionState {
                            Button {
                                UIPasteboard.general.string = url.absoluteString
                                showToast()
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(T3Color.textSecondary)
                                    .frame(width: 30, height: 30)
                                    .background(T3Color.surfaceMuted, in: Circle())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if let detail = env.connectionStatus.detail {
                        Text(detail)
                            .font(T3Typography.footnote)
                            .foregroundStyle(T3Color.danger)
                            .textSelection(.enabled)
                    }

                    if !env.savedProfiles.isEmpty {
                        Divider().overlay(T3Color.separator)
                        VStack(alignment: .leading, spacing: T3Spacing.sm) {
                            Text("已保存的远程环境")
                                .font(T3Typography.caption)
                                .foregroundStyle(T3Color.textSecondary)
                            ForEach(env.savedProfiles.sorted(by: { $0.lastUsedAt > $1.lastUsedAt })) { profile in
                                HStack(spacing: T3Spacing.sm) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(profile.name)
                                            .font(T3Typography.body)
                                            .foregroundStyle(T3Color.textPrimary)
                                            .lineLimit(1)
                                        Text(profile.serverURL.host ?? profile.serverURL.absoluteString)
                                            .font(T3Typography.footnote)
                                            .foregroundStyle(T3Color.textTertiary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: T3Spacing.sm)
                                    if env.activeProfileID == profile.id {
                                        T3Style.Pill(text: "当前使用", tint: T3Color.success, emphasized: true)
                                    } else {
                                        Button {
                                            switchingProfileID = profile.id
                                            Task {
                                                await env.switchToProfile(id: profile.id)
                                                await MainActor.run { switchingProfileID = nil }
                                            }
                                        } label: {
                                            if switchingProfileID == profile.id {
                                                ProgressView().controlSize(.small)
                                            } else {
                                                Text("切换")
                                                    .font(T3Typography.footnote.weight(.semibold))
                                            }
                                        }
                                        .buttonStyle(.bordered)
                                        .disabled(switchingProfileID != nil)
                                    }

                                    Menu {
                                        Button {
                                            renameDraft = profile.name
                                            renamingProfile = profile
                                        } label: {
                                            Label("重命名", systemImage: "pencil")
                                        }
                                        Button(role: .destructive) {
                                            pendingDeleteProfile = profile
                                        } label: {
                                            Label("删除", systemImage: "trash")
                                        }
                                    } label: {
                                        Image(systemName: "ellipsis")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(T3Color.textSecondary)
                                            .frame(width: 28, height: 28)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 2. Appearance, 6 Official Themes & Navigation Bar

    private var appearanceAndNavigationSection: some View {
        VStack(alignment: .leading, spacing: T3Spacing.sm) {
            T3Style.SectionHeader(title: "外观与底部导航")
            T3Style.Card {
                VStack(alignment: .leading, spacing: T3Spacing.lg) {
                    VStack(alignment: .leading, spacing: T3Spacing.xs) {
                        Text("深浅色模式")
                            .font(T3Typography.callout)
                            .foregroundStyle(T3Color.textSecondary)
                        Picker("显示模式", selection: $appearanceRaw) {
                            ForEach(AppAppearance.allCases) { a in
                                Text(a.label).tag(a.rawValue)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    Divider().overlay(T3Color.separator)

                    VStack(alignment: .leading, spacing: T3Spacing.sm) {
                        Text("官方主题色板")
                            .font(T3Typography.callout)
                            .foregroundStyle(T3Color.textSecondary)
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: T3Spacing.sm) {
                            ForEach(MobileThemeID.allCases) { theme in
                                themeSwatchCard(theme)
                            }
                        }
                    }

                    if mobileThemeRaw == MobileThemeID.t3Code.rawValue {
                        VStack(alignment: .leading, spacing: T3Spacing.sm) {
                            Text("强调色 (T3 Code 默认主题)")
                                .font(T3Typography.caption)
                                .foregroundStyle(T3Color.textSecondary)
                            HStack(spacing: T3Spacing.md) {
                                ForEach(AppAccent.allCases) { accent in
                                    accentSwatch(accent)
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }

                    Divider().overlay(T3Color.separator)

                    VStack(alignment: .leading, spacing: T3Spacing.xs) {
                        Text("底部导航栏样式")
                            .font(T3Typography.callout)
                            .foregroundStyle(T3Color.textSecondary)
                        Picker("导航栏样式", selection: $tabBarStyleRaw) {
                            ForEach(MobileTabBarStyle.allCases) { style in
                                Text(style.label).tag(style.rawValue)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    VStack(alignment: .leading, spacing: T3Spacing.xs) {
                        Text("底部导航显示栏目")
                            .font(T3Typography.callout)
                            .foregroundStyle(T3Color.textSecondary)
                        ForEach([WorkspaceTabItem.pullRequests, .issues, .usage]) { tab in
                            let enabled = WorkspaceTabItem.enabledTabs(from: workspaceTabsCSV).contains(tab)
                            Toggle(isOn: Binding(
                                get: { enabled },
                                set: { isOn in toggleWorkspaceTab(tab, isOn: isOn) }
                            )) {
                                Label(tab.label, systemImage: tab.systemImage)
                                    .font(T3Typography.body)
                                    .foregroundStyle(T3Color.textPrimary)
                            }
                            .tint(accentColor)
                        }
                    }
                }
            }
        }
    }

    private func themeSwatchCard(_ theme: MobileThemeID) -> some View {
        let isSelected = mobileThemeRaw == theme.rawValue
        let swatches = theme.previewSwatches
        return Button {
            mobileThemeRaw = theme.rawValue
        } label: {
            HStack(spacing: T3Spacing.sm) {
                HStack(spacing: -6) {
                    Circle().fill(swatches.canvas).frame(width: 18, height: 18)
                        .overlay(Circle().stroke(T3Color.separator, lineWidth: 0.5))
                    Circle().fill(swatches.surface).frame(width: 18, height: 18)
                        .overlay(Circle().stroke(T3Color.separator, lineWidth: 0.5))
                    Circle().fill(swatches.accent).frame(width: 18, height: 18)
                }
                Text(theme.label)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(T3Color.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(swatches.accent)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .background(T3Color.surfaceMuted)
            .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                    .stroke(isSelected ? swatches.accent : T3Color.separator, lineWidth: isSelected ? 1.5 : 0.5)
            )
        }
        .buttonStyle(.plain)
    }

    private func accentSwatch(_ accent: AppAccent) -> some View {
        let selected = accentRaw == accent.rawValue
        return Button {
            accentRaw = accent.rawValue
        } label: {
            ZStack {
                Circle()
                    .fill(accent.color)
                    .frame(width: 30, height: 30)
                if selected {
                    Circle()
                        .stroke(T3Color.textPrimary, lineWidth: 2)
                        .frame(width: 30, height: 30)
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func toggleWorkspaceTab(_ tab: WorkspaceTabItem, isOn: Bool) {
        var current = WorkspaceTabItem.enabledTabs(from: workspaceTabsCSV)
        if isOn {
            if !current.contains(tab) {
                if let settingsIdx = current.firstIndex(of: .settings) {
                    current.insert(tab, at: settingsIdx)
                } else {
                    current.append(tab)
                }
            }
        } else {
            current.removeAll { $0 == tab }
            if env.activeWorkspaceTab == tab {
                env.activeWorkspaceTab = .threads
            }
        }
        workspaceTabsCSV = current.map(\.rawValue).joined(separator: ",")
    }

    // MARK: - 3. Chat Experience

    private var chatSection: some View {
        VStack(alignment: .leading, spacing: T3Spacing.sm) {
            T3Style.SectionHeader(title: "聊天体验")
            T3Style.Card(padding: T3Spacing.md) {
                VStack(spacing: 0) {
                    settingsMenuRow(
                        title: "运行中默认发送方式",
                        value: (FollowUpBehavior(rawValue: followUpRaw) ?? .steer).shortLabel
                    ) {
                        ForEach(FollowUpBehavior.allCases) { b in
                            Button(b.label) { followUpRaw = b.rawValue }
                        }
                    }
                    Divider().overlay(T3Color.separator)
                    settingsMenuRow(
                        title: "消息间距",
                        value: (TranscriptDensity(rawValue: transcriptDensityRaw) ?? .comfortable).label
                    ) {
                        ForEach(TranscriptDensity.allCases) { d in
                            Button(d.label) { transcriptDensityRaw = d.rawValue }
                        }
                    }
                    Divider().overlay(T3Color.separator)
                    settingsMenuRow(
                        title: "输入框最大高度",
                        value: (ComposerSize(rawValue: composerSizeRaw) ?? .comfortable).label
                    ) {
                        ForEach(ComposerSize.allCases) { s in
                            Button(s.label) { composerSizeRaw = s.rawValue }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 4. Automation & Archived Threads

    private var archivedCount: Int {
        env.threadList.threads.filter { $0.archivedAt != nil }.count
    }

    private var automationAndThreadsSection: some View {
        VStack(alignment: .leading, spacing: T3Spacing.sm) {
            T3Style.SectionHeader(title: "自动化与会话归档")
            T3Style.Card(padding: T3Spacing.md) {
                VStack(spacing: 0) {
                    NavigationLink {
                        ScheduledTasksView()
                            .environment(env)
                    } label: {
                        navLinkRow(
                            icon: "clock.badge.checkmark",
                            title: "定时任务 (Scheduled Tasks)",
                            subtitle: "按间隔、每日定时或 Webhook 自动启动会话",
                            badge: nil
                        )
                    }
                    .buttonStyle(.plain)

                    Divider().overlay(T3Color.separator)

                    NavigationLink {
                        ArchivedThreadsView()
                            .environment(env)
                    } label: {
                        navLinkRow(
                            icon: "archivebox",
                            title: "已归档会话",
                            subtitle: archivedCount == 0 ? "尚未归档任何会话" : "已归档 \(archivedCount) 个会话",
                            badge: archivedCount > 0 ? "\(archivedCount)" : nil
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func navLinkRow(icon: String, title: String, subtitle: String, badge: String?) -> some View {
        HStack(spacing: T3Spacing.md) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(accentColor)
                .frame(width: 30, height: 30)
                .background(accentColor.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(T3Typography.body)
                    .foregroundStyle(T3Color.textPrimary)
                Text(subtitle)
                    .font(T3Typography.footnote)
                    .foregroundStyle(T3Color.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: T3Spacing.sm)
            if let badge {
                Text(badge)
                    .font(T3Typography.caption.weight(.semibold))
                    .foregroundStyle(T3Color.textSecondary)
                    .padding(.horizontal, T3Spacing.sm)
                    .padding(.vertical, 3)
                    .background(T3Color.surfaceMuted, in: Capsule())
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(T3Color.textTertiary)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    // MARK: - 5. Host Telemetry & Providers (#44714, #43948)

    private var hostAndProvidersSection: some View {
        VStack(alignment: .leading, spacing: T3Spacing.sm) {
            HStack {
                T3Style.SectionHeader(title: "主机状态与模型服务商")
                Spacer()
                Button {
                    Task {
                        isRefreshingConfig = true
                        await env.refreshServerConfig()
                        await env.refreshHostResources()
                        isRefreshingConfig = false
                    }
                } label: {
                    if isRefreshingConfig {
                        ProgressView().controlSize(.mini)
                    } else {
                        Label("刷新", systemImage: "arrow.clockwise")
                            .font(T3Typography.caption.weight(.semibold))
                            .foregroundStyle(accentColor)
                    }
                }
                .buttonStyle(.plain)
            }

            if let res = env.hostResources {
                T3Style.Card(padding: T3Spacing.md) {
                    HStack(spacing: T3Spacing.md) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("CPU (\(res.cpuCount) 核)")
                                .font(T3Typography.caption)
                                .foregroundStyle(T3Color.textTertiary)
                            Text(res.cpuUtilization.map { String(format: "%.0f%%", $0 * 100) } ?? "—")
                                .font(T3Typography.bodyEmphasis)
                                .monospacedDigit()
                        }
                        Spacer()
                        VStack(alignment: .leading, spacing: 2) {
                            Text("内存占用")
                                .font(T3Typography.caption)
                                .foregroundStyle(T3Color.textTertiary)
                            Text(String(format: "%.0f%% (余 %@)", res.memoryUsedPercent, HostResourcesModel.formatBytes(res.availableMemoryBytes)))
                                .font(T3Typography.bodyEmphasis)
                                .monospacedDigit()
                        }
                        if let free = res.diskFreeBytes {
                            Spacer()
                            VStack(alignment: .leading, spacing: 2) {
                                Text("可用磁盘")
                                    .font(T3Typography.caption)
                                    .foregroundStyle(T3Color.textTertiary)
                                Text(HostResourcesModel.formatBytes(free))
                                    .font(T3Typography.bodyEmphasis)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            }

            if let config = env.serverConfig, !config.providers.isEmpty {
                T3Style.Card(padding: T3Spacing.md) {
                    VStack(spacing: 0) {
                        ForEach(Array(config.providers.enumerated()), id: \.element.id) { index, p in
                            providerRow(p)
                            if index < config.providers.count - 1 {
                                Divider().overlay(T3Color.separator)
                            }
                        }
                    }
                }
            }
        }
    }

    private func providerRow(_ p: ServerProvider) -> some View {
        HStack(spacing: T3Spacing.sm) {
            ProviderIcon(driver: p.driver, size: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(p.label)
                    .font(T3Typography.body)
                    .foregroundStyle(T3Color.textPrimary)
                    .lineLimit(1)
                Text("\(p.brandDisplayName) · \(p.models.count) 个模型")
                    .font(T3Typography.caption)
                    .foregroundStyle(T3Color.textTertiary)
            }
            Spacer(minLength: T3Spacing.sm)
            if p.usageLimits?.needsUsageAccess == true {
                Button {
                    Task {
                        try? await env.client?.grantProviderUsageAccess(instanceId: p.instanceId, enabled: true)
                        await env.refreshServerConfig()
                    }
                } label: {
                    Text("授权用量")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(T3Color.warning.opacity(0.18), in: Capsule())
                        .foregroundStyle(T3Color.warning)
                }
                .buttonStyle(.plain)
            }
            T3Style.Pill(
                text: providerStatusLabel(p),
                tint: providerStatusTint(p),
                emphasized: true
            )
        }
        .padding(.vertical, T3Spacing.sm)
    }

    private func providerStatusLabel(_ p: ServerProvider) -> String {
        if p.isUsable { return "就绪" }
        if !p.installed { return "未安装" }
        if !p.enabled { return "已停用" }
        return "待认证"
    }

    private func providerStatusTint(_ p: ServerProvider) -> Color {
        if p.isUsable { return T3Color.success }
        if !p.enabled || !p.installed { return T3Color.textTertiary }
        return T3Color.warning
    }

    // MARK: - 6. About & Sign Out

    private var aboutAndAccountSection: some View {
        VStack(alignment: .leading, spacing: T3Spacing.sm) {
            T3Style.SectionHeader(title: "关于与账户")
            T3Style.Card(padding: T3Spacing.md) {
                VStack(spacing: T3Spacing.sm) {
                    HStack {
                        Text("客户端版本")
                            .font(T3Typography.body)
                            .foregroundStyle(T3Color.textPrimary)
                        Spacer()
                        Text(appVersion)
                            .font(T3Typography.callout)
                            .foregroundStyle(T3Color.textSecondary)
                            .monospacedDigit()
                    }
                    Divider().overlay(T3Color.separator)
                    HStack {
                        Text("最低系统兼容")
                            .font(T3Typography.body)
                            .foregroundStyle(T3Color.textPrimary)
                        Spacer()
                        Text("iOS 17.0 · TrollStore")
                            .font(T3Typography.callout)
                            .foregroundStyle(T3Color.textSecondary)
                    }
                    Divider().overlay(T3Color.separator)
                    Link(destination: URL(string: "https://t3.codes")!) {
                        HStack {
                            Text("访问 T3 Code 官网")
                                .font(T3Typography.body)
                                .foregroundStyle(T3Color.textPrimary)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(T3Color.textTertiary)
                        }
                    }

                    if case .configured = env.sessionState {
                        Divider().overlay(T3Color.separator)
                        Button(role: .destructive) {
                            confirmSignOut = true
                        } label: {
                            Text("退出当前服务器")
                                .font(T3Typography.bodyEmphasis)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(T3Color.danger)
                    }
                }
            }
        }
    }

    private func settingsMenuRow<MenuContent: View>(
        title: String,
        value: String,
        @ViewBuilder menu: () -> MenuContent
    ) -> some View {
        HStack {
            Text(title)
                .font(T3Typography.body)
                .foregroundStyle(T3Color.textPrimary)
            Spacer()
            Menu {
                menu()
            } label: {
                HStack(spacing: T3Spacing.xs) {
                    Text(value)
                        .font(T3Typography.callout)
                        .foregroundStyle(T3Color.textPrimary)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(T3Color.textTertiary)
                }
                .padding(.horizontal, T3Spacing.md)
                .padding(.vertical, 6)
                .background(T3Color.surfaceMuted, in: Capsule())
                .overlay(Capsule().stroke(T3Color.separator, lineWidth: 0.5))
            }
        }
        .frame(minHeight: 44)
    }

    private func showToast() {
        didCopyURL = true
        Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            await MainActor.run { didCopyURL = false }
        }
    }

    private var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.4.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "5"
        return "\(v) (\(b))"
    }
}

// MARK: - Scheduled Tasks View

struct ScheduledTasksView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @AppStorage("accent") private var accentRaw: String = AppAccent.blue.rawValue

    @State private var tasks: [ScheduledTaskModel] = []
    @State private var subscription: StreamSubscription?
    @State private var showCreateSheet: Bool = false
    @State private var editingTask: ScheduledTaskModel?
    @State private var errorMessage: String?

    private var accentColor: Color {
        AppAccent.color(for: accentRaw)
    }

    var body: some View {
        ZStack {
            T3Color.surfaceGrouped.ignoresSafeArea()

            VStack(spacing: 0) {
                HStack(spacing: T3Spacing.sm) {
                    T3Style.ToolbarChip(action: { dismiss() }) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(T3Color.textPrimary)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("定时任务")
                            .font(T3Typography.headline)
                            .foregroundStyle(T3Color.textPrimary)
                        Text("\(tasks.count) 个自动化计划")
                            .font(T3Typography.caption)
                            .foregroundStyle(T3Color.textTertiary)
                    }
                    Spacer()
                    T3Style.ToolbarChip(action: { showCreateSheet = true }) {
                        Image(systemName: "plus")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(accentColor)
                    }
                }
                .padding(.horizontal, T3Spacing.lg)
                .padding(.top, T3Spacing.md)
                .padding(.bottom, T3Spacing.md)

                if let errorMessage {
                    Text(errorMessage)
                        .font(T3Typography.footnote)
                        .foregroundStyle(T3Color.danger)
                        .padding(.horizontal, T3Spacing.lg)
                        .padding(.bottom, T3Spacing.xs)
                }

                if tasks.isEmpty {
                    VStack(spacing: T3Spacing.md) {
                        Spacer()
                        Image(systemName: "clock.badge.checkmark")
                            .font(.system(size: 28))
                            .foregroundStyle(T3Color.textTertiary)
                        Text("暂无定时任务")
                            .font(T3Typography.headline)
                        Text("创建定时任务或 Webhook，在无需打开客户端的情况下让服务器自动执行巡检、构建或同步提示词。")
                            .font(T3Typography.callout)
                            .foregroundStyle(T3Color.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, T3Spacing.xl)
                        T3ToolbarButton(title: "新建定时任务", systemImage: "plus") {
                            showCreateSheet = true
                        }
                        Spacer()
                    }
                } else {
                    ScrollView {
                        LazyVStack(spacing: T3Spacing.sm) {
                            ForEach(tasks) { task in
                                scheduledTaskCard(task)
                            }
                        }
                        .padding(.horizontal, T3Spacing.lg)
                        .padding(.bottom, T3Spacing.xxxl)
                    }
                }
            }
        }
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .task {
            await attachSubscription()
        }
        .onDisappear {
            let sub = subscription
            subscription = nil
            Task { await sub?.cancel() }
        }
        .sheet(isPresented: $showCreateSheet) {
            ScheduledTaskEditorSheet(existing: nil)
                .environment(env)
        }
        .sheet(item: $editingTask) { item in
            ScheduledTaskEditorSheet(existing: item)
                .environment(env)
        }
    }

    private func scheduledTaskCard(_ task: ScheduledTaskModel) -> some View {
        T3Style.Card(padding: T3Spacing.md) {
            VStack(alignment: .leading, spacing: T3Spacing.sm) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(task.title)
                            .font(T3Typography.bodyEmphasis)
                            .foregroundStyle(T3Color.textPrimary)
                        Text(task.scheduleSummary)
                            .font(T3Typography.caption)
                            .foregroundStyle(accentColor)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { task.enabled },
                        set: { newVal in
                            Task {
                                try? await env.client?.setScheduledTaskEnabled(id: task.id, enabled: newVal)
                            }
                        }
                    ))
                    .labelsHidden()
                    .tint(accentColor)
                }

                Text(task.prompt)
                    .font(T3Typography.footnote)
                    .foregroundStyle(T3Color.textSecondary)
                    .lineLimit(2)

                if let webhook = task.webhookURL, !webhook.isEmpty {
                    HStack(spacing: 6) {
                        Text(webhook)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(T3Color.textTertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("复制 URL") {
                            UIPasteboard.general.string = webhook
                        }
                        .font(T3Typography.caption.weight(.semibold))
                    }
                }

                HStack(spacing: T3Spacing.sm) {
                    Text("已运行 \(task.runCount) 次")
                        .font(T3Typography.caption)
                        .foregroundStyle(T3Color.textTertiary)
                    Spacer()
                    Button {
                        Task { try? await env.client?.runScheduledTaskNow(id: task.id) }
                    } label: {
                        Label("立即运行", systemImage: "play.fill")
                            .font(T3Typography.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)

                    Button {
                        editingTask = task
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 13))
                    }
                    .buttonStyle(.bordered)

                    Button(role: .destructive) {
                        Task { try? await env.client?.deleteScheduledTask(id: task.id) }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 13))
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private func attachSubscription() async {
        guard let client = env.client else { return }
        do {
            subscription = try await client.subscribeScheduledTasks { incoming in
                Task { @MainActor in
                    self.tasks = incoming
                }
            }
        } catch {
            await MainActor.run {
                errorMessage = ChineseLocalization.errorDescription(error)
            }
        }
    }
}

struct ScheduledTaskEditorSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let existing: ScheduledTaskModel?

    @State private var title: String = ""
    @State private var prompt: String = ""
    @State private var enabled: Bool = true
    @State private var scheduleKind: ScheduledTaskScheduleKind = .interval
    @State private var intervalMinutes: Int = 60
    @State private var timeOfDay: String = "09:00"
    @State private var onceDate: Date = Date().addingTimeInterval(3600)
    @State private var selectedProjectId: ProjectID?
    @State private var isSaving: Bool = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("基本信息") {
                    TextField("任务名称", text: $title)
                    Toggle("启用任务", isOn: $enabled)
                    if !env.threadList.projects.isEmpty {
                        Picker("所属项目", selection: $selectedProjectId) {
                            ForEach(env.threadList.projects) { proj in
                                Text(proj.title).tag(Optional(proj.id))
                            }
                        }
                    }
                }

                Section("触发规则") {
                    Picker("类型", selection: $scheduleKind) {
                        ForEach(ScheduledTaskScheduleKind.allCases) { kind in
                            Text(kind.label).tag(kind)
                        }
                    }
                    switch scheduleKind {
                    case .interval:
                        Stepper("每 \(intervalMinutes) 分钟", value: $intervalMinutes, in: 5...1440, step: 15)
                    case .fixedTime:
                        TextField("每日时间 (HH:mm)", text: $timeOfDay)
                            .keyboardType(.numbersAndPunctuation)
                    case .once:
                        DatePicker("执行时间", selection: $onceDate)
                    case .webhook:
                        Text("保存后服务器将生成专属 Webhook 触发地址。")
                            .font(T3Typography.footnote)
                            .foregroundStyle(T3Color.textSecondary)
                    }
                }

                Section("执行提示词") {
                    TextEditor(text: $prompt)
                        .frame(minHeight: 120)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(T3Color.danger)
                            .font(T3Typography.footnote)
                    }
                }
            }
            .navigationTitle(existing == nil ? "新建定时任务" : "编辑定时任务")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if let existing {
                    title = existing.title
                    prompt = existing.prompt
                    enabled = existing.enabled
                    scheduleKind = existing.scheduleKind
                    intervalMinutes = existing.intervalMinutes ?? 60
                    timeOfDay = existing.timeOfDay ?? "09:00"
                    selectedProjectId = existing.projectId
                } else {
                    selectedProjectId = env.threadList.projects.first?.id
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        Task { await save() }
                    }
                    .disabled(isSaving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedProjectId == nil)
                }
            }
        }
    }

    private func save() async {
        guard let client = env.client, let projectId = selectedProjectId else { return }
        let usable = (env.serverConfig?.providers ?? []).filter(\.isUsable)
        let selection = existing?.modelSelection
            ?? usable.first.map { ModelSelection(instanceId: $0.instanceId, model: $0.defaultModel) }
            ?? ModelSelection(instanceId: ProviderInstanceID(rawValue: "codex"), model: "gpt-5.4")

        await MainActor.run {
            isSaving = true
            errorMessage = nil
        }
        do {
            try await client.upsertScheduledTask(
                id: existing?.id,
                title: title,
                prompt: prompt,
                enabled: enabled,
                scheduleKind: scheduleKind,
                intervalMinutes: intervalMinutes,
                timeOfDay: timeOfDay,
                onceDate: onceDate,
                projectId: projectId,
                modelSelection: selection,
                runtimeMode: existing?.runtimeMode ?? .fullAccess,
                interactionMode: existing?.interactionMode ?? .default
            )
            await MainActor.run {
                isSaving = false
                dismiss()
            }
        } catch {
            await MainActor.run {
                errorMessage = ChineseLocalization.errorDescription(error)
                isSaving = false
            }
        }
    }
}
