import Charts
import Foundation
import SwiftUI

struct UsageView: View {
    @Environment(AppEnvironment.self) private var env
    @AppStorage("accent") private var accentRaw: String = AppAccent.blue.rawValue

    enum UsageTab: String, CaseIterable, Identifiable {
        case limits = "订阅配额"
        case cost = "费用与词元"
        var id: String { rawValue }
    }

    enum ChartMetric: String, CaseIterable, Identifiable {
        case cost = "费用 ($)"
        case tokens = "词元"
        var id: String { rawValue }
    }

    @State private var selectedTab: UsageTab = .limits
    @State private var windowDays: Int = 30
    @State private var chartMetric: ChartMetric = .cost
    @State private var summary: UsageSummaryModel?
    @State private var isLoading: Bool = false
    @State private var grantingInstanceId: ProviderInstanceID?
    @State private var errorMessage: String?

    private let dayWindows: [Int] = [7, 30, 90]

    private var accentColor: Color {
        AppAccent.color(for: accentRaw)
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

                    Picker("视图", selection: $selectedTab) {
                        ForEach(UsageTab.allCases) { tab in
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, T3Spacing.lg)
                    .padding(.bottom, T3Spacing.md)

                    ScrollView {
                        VStack(alignment: .leading, spacing: T3Spacing.lg) {
                            if let errorMessage {
                                T3Style.Card(padding: T3Spacing.md) {
                                    Text(errorMessage)
                                        .font(T3Typography.footnote)
                                        .foregroundStyle(T3Color.danger)
                                }
                            }

                            switch selectedTab {
                            case .limits:
                                limitsContent
                            case .cost:
                                costAndTokensContent
                            }
                        }
                        .padding(.horizontal, T3Spacing.lg)
                        .padding(.bottom, 96)
                    }
                    .refreshable {
                        await refreshAll()
                    }
                }
            }
            .navigationBarHidden(true)
            .task(id: "\(env.activeProfileID ?? "none")|\(windowDays)") {
                await refreshAll()
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: T3Spacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text("用量统计")
                    .font(T3Typography.title)
                    .foregroundStyle(T3Color.textPrimary)
                Text(env.activeServerDisplayName)
                    .font(T3Typography.caption)
                    .foregroundStyle(T3Color.textTertiary)
            }
            Spacer()
            ConnectionPill(state: env.connectionStatus)
            T3Style.ToolbarChip(action: { Task { await refreshAll() } }) {
                if isLoading {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(T3Color.textPrimary)
                }
            }
        }
    }

    // MARK: - Limits Tab & Agent Usage Access (#43948)

    private var usageAccounts: [ProviderUsageAccountModel] {
        env.serverConfig?.usageAccounts ?? []
    }

    private var pendingAccessRequests: [UsageAccessRequestModel] {
        var list = summary?.accessRequests ?? []
        let existingIds = Set(list.map(\.instanceId))
        for acc in usageAccounts where acc.needsUsageAccess {
            if let inst = acc.instanceId, !existingIds.contains(inst) {
                list.append(UsageAccessRequestModel(
                    instanceId: inst,
                    driver: acc.driver,
                    provider: acc.providerLabel,
                    paths: []
                ))
            }
        }
        return list
    }

    @ViewBuilder
    private var limitsContent: some View {
        if !pendingAccessRequests.isEmpty {
            usageAccessPermissionSection
        }

        if usageAccounts.isEmpty {
            T3Style.Card(padding: T3Spacing.xl) {
                VStack(spacing: T3Spacing.sm) {
                    Image(systemName: "gauge.with.dots.needle.33percent")
                        .font(.system(size: 28))
                        .foregroundStyle(T3Color.textTertiary)
                    Text("暂无订阅配额窗口")
                        .font(T3Typography.headline)
                        .foregroundStyle(T3Color.textPrimary)
                    Text("已连接的服务商尚未返回会话或周度配额窗口，可切换至“费用与词元”查看消耗明细。")
                        .font(T3Typography.callout)
                        .foregroundStyle(T3Color.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
            }
        } else {
            ForEach(usageAccounts) { account in
                T3Style.Card(padding: T3Spacing.md) {
                    VStack(alignment: .leading, spacing: T3Spacing.md) {
                        HStack(spacing: T3Spacing.sm) {
                            ProviderIcon(driver: account.driver, size: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(account.providerLabel)
                                    .font(T3Typography.bodyEmphasis)
                                    .foregroundStyle(T3Color.textPrimary)
                                if let sub = account.accountSubtitle, !sub.isEmpty {
                                    Text(sub)
                                        .font(T3Typography.caption)
                                        .foregroundStyle(T3Color.textTertiary)
                                }
                            }
                            Spacer()
                            if account.needsUsageAccess, let inst = account.instanceId {
                                Button {
                                    Task { await authorizeUsage(instanceId: inst) }
                                } label: {
                                    Text(grantingInstanceId == inst ? "授权中…" : "授权读取")
                                        .font(T3Typography.caption.weight(.semibold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(accentColor, in: Capsule())
                                        .foregroundStyle(.white)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if let msg = account.unavailableMessage, account.windows.isEmpty {
                            Text(msg)
                                .font(T3Typography.footnote)
                                .foregroundStyle(T3Color.textSecondary)
                        }

                        ForEach(account.windows) { win in
                            usageWindowRow(win)
                        }
                    }
                }
            }
        }
    }

    private var usageAccessPermissionSection: some View {
        VStack(alignment: .leading, spacing: T3Spacing.xs) {
            T3Style.SectionHeader(title: "需要用量读取权限")
            ForEach(pendingAccessRequests) { req in
                T3Style.Card(padding: T3Spacing.md) {
                    VStack(alignment: .leading, spacing: T3Spacing.sm) {
                        HStack(spacing: T3Spacing.sm) {
                            Image(systemName: "lock.shield")
                                .foregroundStyle(T3Color.warning)
                            Text("允许读取 \(req.provider) 用量统计")
                                .font(T3Typography.bodyEmphasis)
                                .foregroundStyle(T3Color.textPrimary)
                        }
                        Text("授权后，远程服务器可读取该智能体的本地会话与配额日志以展示实时用量。")
                            .font(T3Typography.footnote)
                            .foregroundStyle(T3Color.textSecondary)
                        if !req.paths.isEmpty {
                            Text(req.paths.joined(separator: "\n"))
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(T3Color.textTertiary)
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(T3Color.surfaceMuted, in: RoundedRectangle(cornerRadius: T3Radius.sm, style: .continuous))
                        }
                        HStack {
                            Spacer()
                            T3ToolbarButton(
                                title: "授权访问",
                                systemImage: "checkmark.shield",
                                isLoading: grantingInstanceId == req.instanceId
                            ) {
                                Task { await authorizeUsage(instanceId: req.instanceId) }
                            }
                        }
                    }
                }
            }
        }
    }

    private func usageWindowRow(_ win: ProviderUsageWindowModel) -> some View {
        let clamped = min(100, max(0, win.usedPercent))
        let tint: Color = clamped >= 90 ? T3Color.danger : (clamped >= 75 ? T3Color.warning : accentColor)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(win.label)
                    .font(T3Typography.callout)
                    .foregroundStyle(T3Color.textPrimary)
                Spacer()
                Text(String(format: "%.0f%%", clamped))
                    .font(T3Typography.callout.weight(.semibold))
                    .foregroundStyle(tint)
                    .monospacedDigit()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(T3Color.surfaceMuted)
                    Capsule()
                        .fill(tint)
                        .frame(width: max(4, geo.size.width * (clamped / 100.0)))
                }
            }
            .frame(height: 8)

            if let resetsAt = win.resetsAt {
                Text("重置时间：\(formatResetDate(resetsAt))")
                    .font(T3Typography.caption)
                    .foregroundStyle(T3Color.textTertiary)
            }
        }
    }

    // MARK: - Cost & Tokens Tab

    @ViewBuilder
    private var costAndTokensContent: some View {
        HStack {
            Text("统计周期")
                .font(T3Typography.callout)
                .foregroundStyle(T3Color.textSecondary)
            Spacer()
            Picker("周期", selection: $windowDays) {
                ForEach(dayWindows, id: \.self) { days in
                    Text("近 \(days) 天").tag(days)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 220)
        }

        if !pendingAccessRequests.isEmpty {
            usageAccessPermissionSection
        }

        if let summary {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: T3Spacing.sm) {
                metricTile(title: "累计预估费用", value: formatUSD(summary.totalCostUsd), subtitle: "\(summary.sinceDay) 起")
                metricTile(title: "缓存命中节省", value: formatUSD(summary.cacheSavingsUsd), subtitle: "Prompt 缓存")
                metricTile(title: "总消耗词元", value: formatTokens(summary.totalTokens), subtitle: "输入 + 输出")
                metricTile(title: "统计会话数", value: "\(summary.distinctSessions)", subtitle: "近 \(windowDays) 天")
            }

            T3Style.Card(padding: T3Spacing.md) {
                VStack(alignment: .leading, spacing: T3Spacing.md) {
                    HStack {
                        Text("每日趋势")
                            .font(T3Typography.bodyEmphasis)
                            .foregroundStyle(T3Color.textPrimary)
                        Spacer()
                        Picker("指标", selection: $chartMetric) {
                            ForEach(ChartMetric.allCases) { m in
                                Text(m.rawValue).tag(m)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 150)
                    }

                    if summary.dailyPoints.isEmpty {
                        Text("所选时间范围内暂无用量记录。")
                            .font(T3Typography.callout)
                            .foregroundStyle(T3Color.textTertiary)
                            .padding(.vertical, T3Spacing.lg)
                    } else {
                        Chart(summary.dailyPoints) { point in
                            if chartMetric == .cost {
                                BarMark(
                                    x: .value("日期", point.shortLabel),
                                    y: .value("费用", point.costUsd)
                                )
                                .foregroundStyle(accentColor.gradient)
                                .cornerRadius(4)
                            } else {
                                BarMark(
                                    x: .value("日期", point.shortLabel),
                                    y: .value("词元", point.totalTokens)
                                )
                                .foregroundStyle(accentColor.gradient)
                                .cornerRadius(4)
                            }
                        }
                        .frame(height: 190)
                        .chartXAxis {
                            AxisMarks(values: .automatic(desiredCount: 5))
                        }
                    }
                }
            }

            if !summary.modelBreakdown.isEmpty {
                VStack(alignment: .leading, spacing: T3Spacing.xs) {
                    T3Style.SectionHeader(title: "按模型明细")
                    T3Style.Card(padding: T3Spacing.md) {
                        VStack(spacing: T3Spacing.sm) {
                            ForEach(Array(summary.modelBreakdown.enumerated()), id: \.element.id) { idx, row in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(row.model)
                                            .font(T3Typography.callout.weight(.medium))
                                            .foregroundStyle(T3Color.textPrimary)
                                            .lineLimit(1)
                                        Text("\(row.provider) · \(formatTokens(row.totalTokens)) 词元")
                                            .font(T3Typography.caption)
                                            .foregroundStyle(T3Color.textTertiary)
                                    }
                                    Spacer()
                                    Text(formatUSD(row.costUsd))
                                        .font(T3Typography.callout.weight(.semibold))
                                        .foregroundStyle(T3Color.textPrimary)
                                        .monospacedDigit()
                                }
                                if idx < summary.modelBreakdown.count - 1 {
                                    Divider().overlay(T3Color.separator)
                                }
                            }
                        }
                    }
                }
            }
        } else if isLoading {
            ProgressView("正在汇总用量数据…")
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, T3Spacing.xxl)
        }
    }

    private func metricTile(title: String, value: String, subtitle: String) -> some View {
        T3Style.Card(padding: T3Spacing.md) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(T3Typography.caption)
                    .foregroundStyle(T3Color.textSecondary)
                Text(value)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(T3Color.textPrimary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(T3Color.textTertiary)
            }
        }
    }

    // MARK: - Actions & Formatting

    private func refreshAll() async {
        guard let client = env.client else { return }
        await MainActor.run {
            isLoading = true
            errorMessage = nil
        }
        try? await client.refreshUsageLimits()
        await env.refreshServerConfig()
        do {
            let sum = try await client.getUsageSummary(days: windowDays)
            await MainActor.run {
                summary = sum
                if sum.totalCostUsd == 0 && sum.totalTokens > 0 {
                    chartMetric = .tokens
                }
                isLoading = false
            }
        } catch {
            await MainActor.run {
                errorMessage = ChineseLocalization.errorDescription(error)
                isLoading = false
            }
        }
    }

    private func authorizeUsage(instanceId: ProviderInstanceID) async {
        guard let client = env.client else { return }
        await MainActor.run { grantingInstanceId = instanceId }
        do {
            try await client.grantProviderUsageAccess(instanceId: instanceId, enabled: true)
            await refreshAll()
        } catch {
            await MainActor.run {
                errorMessage = ChineseLocalization.errorDescription(error)
            }
        }
        await MainActor.run { grantingInstanceId = nil }
    }

    private func formatUSD(_ amount: Double) -> String {
        String(format: "$%.2f", amount)
    }

    private func formatTokens(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.2fM", Double(count) / 1_000_000.0)
        }
        if count >= 1_000 {
            return String(format: "%.1fK", Double(count) / 1_000.0)
        }
        return "\(count)"
    }

    private func formatResetDate(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_Hans_CN")
        fmt.dateFormat = "MM月dd日 HH:mm"
        return fmt.string(from: date)
    }
}
