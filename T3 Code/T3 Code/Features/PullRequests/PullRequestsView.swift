import Foundation
import SwiftUI
import UIKit

struct PullRequestsView: View {
    @Environment(AppEnvironment.self) private var env
    @AppStorage("accent") private var accentRaw: String = AppAccent.blue.rawValue

    @State private var stateFilter: String = "open"
    @State private var involvementFilter: String = "all"
    @State private var selectedProjectId: ProjectID?
    @State private var searchQuery: String = ""
    @State private var items: [PullRequestListItem] = []
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    @State private var selectedItem: PullRequestListItem?

    private let stateOptions: [(id: String, label: String)] = [
        ("open", "开启"),
        ("merged", "已合并"),
        ("closed", "已关闭"),
        ("all", "全部")
    ]

    private let involvementOptions: [(id: String, label: String)] = [
        ("all", "全部"),
        ("review-requested", "待我评审"),
        ("authored", "我发起的")
    ]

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

                    filterStrip
                        .padding(.horizontal, T3Spacing.lg)
                        .padding(.bottom, T3Spacing.sm)

                    contentBody
                }
            }
            .navigationBarHidden(true)
            .task(id: reloadTriggerKey) {
                await reload()
            }
            .sheet(item: $selectedItem) { pr in
                PullRequestDetailSheet(initialItem: pr) {
                    Task { await reload() }
                }
                .environment(env)
            }
        }
    }

    private var reloadTriggerKey: String {
        "\(env.activeProfileID ?? "none")|\(stateFilter)|\(involvementFilter)|\(selectedProjectId?.rawValue ?? "all")|\(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    // MARK: - Header & Filters

    private var headerBar: some View {
        HStack(spacing: T3Spacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text("拉取请求")
                    .font(T3Typography.title)
                    .foregroundStyle(T3Color.textPrimary)
                Text(env.activeServerDisplayName)
                    .font(T3Typography.caption)
                    .foregroundStyle(T3Color.textTertiary)
            }
            Spacer()
            ConnectionPill(state: env.connectionStatus)
            T3Style.ToolbarChip(action: { Task { await reload() } }) {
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

    private var filterStrip: some View {
        VStack(spacing: T3Spacing.sm) {
            HStack(spacing: T3Spacing.sm) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14))
                    .foregroundStyle(T3Color.textTertiary)
                TextField("搜索 PR 标题、编号或分支…", text: $searchQuery)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(T3Typography.callout)
                    .onChange(of: searchQuery) { _, newValue in
                        if newValue.count > 200 {
                            searchQuery = String(newValue.prefix(200))
                        }
                    }
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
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

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: T3Spacing.xs) {
                    ForEach(stateOptions, id: \.id) { opt in
                        chipButton(title: opt.label, isSelected: stateFilter == opt.id) {
                            stateFilter = opt.id
                        }
                    }

                    Divider()
                        .frame(height: 18)
                        .padding(.horizontal, 2)

                    ForEach(involvementOptions, id: \.id) { opt in
                        chipButton(title: opt.label, isSelected: involvementFilter == opt.id) {
                            involvementFilter = opt.id
                        }
                    }

                    if !env.threadList.projects.isEmpty {
                        Menu {
                            Button {
                                selectedProjectId = nil
                            } label: {
                                if selectedProjectId == nil {
                                    Label("全部项目", systemImage: "checkmark")
                                } else {
                                    Text("全部项目")
                                }
                            }
                            ForEach(env.threadList.projects) { proj in
                                Button {
                                    selectedProjectId = proj.id
                                } label: {
                                    if selectedProjectId == proj.id {
                                        Label(proj.title, systemImage: "checkmark")
                                    } else {
                                        Text(proj.title)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "folder")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(selectedProjectTitle)
                                    .font(.system(size: 12, weight: .medium))
                                    .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9, weight: .semibold))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .foregroundStyle(selectedProjectId != nil ? accentColor : T3Color.textSecondary)
                            .background(
                                Capsule().fill(selectedProjectId != nil ? accentColor.opacity(0.14) : T3Color.surfaceElevated)
                            )
                            .overlay(Capsule().stroke(T3Color.separator, lineWidth: 0.5))
                        }
                    }
                }
            }
        }
    }

    private var selectedProjectTitle: String {
        guard let selectedProjectId,
              let proj = env.threadList.project(id: selectedProjectId) else {
            return "全部项目"
        }
        return proj.title
    }

    private func chipButton(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .foregroundStyle(isSelected ? accentColor : T3Color.textSecondary)
                .background(
                    Capsule().fill(isSelected ? accentColor.opacity(0.14) : T3Color.surfaceElevated)
                )
                .overlay(
                    Capsule().stroke(isSelected ? accentColor.opacity(0.4) : T3Color.separator, lineWidth: 0.5)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Content

    @ViewBuilder
    private var contentBody: some View {
        if let errorMessage, items.isEmpty {
            VStack(spacing: T3Spacing.md) {
                Spacer()
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 28))
                    .foregroundStyle(T3Color.warning)
                Text("无法加载拉取请求")
                    .font(T3Typography.headline)
                Text(errorMessage)
                    .font(T3Typography.footnote)
                    .foregroundStyle(T3Color.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, T3Spacing.xl)
                T3ToolbarButton(title: "重试", systemImage: "arrow.clockwise") {
                    Task { await reload() }
                }
                Spacer()
            }
            .padding(.bottom, 84)
        } else if isLoading && items.isEmpty {
            VStack(spacing: T3Spacing.md) {
                Spacer()
                ProgressView()
                Text("正在同步拉取请求…")
                    .font(T3Typography.footnote)
                    .foregroundStyle(T3Color.textSecondary)
                Spacer()
            }
            .padding(.bottom, 84)
        } else if items.isEmpty {
            VStack(spacing: T3Spacing.md) {
                Spacer()
                Image(systemName: "arrow.triangle.pull")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(T3Color.textTertiary)
                    .frame(width: 56, height: 56)
                    .background(T3Color.surfaceElevated)
                    .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                            .stroke(T3Color.separator, lineWidth: 0.5)
                    )
                Text("暂无匹配的拉取请求")
                    .font(T3Typography.headline)
                Text("当前筛选条件下没有拉取请求。可切换状态或在桌面端关联 GitHub / GitLab 仓库。")
                    .font(T3Typography.callout)
                    .foregroundStyle(T3Color.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, T3Spacing.xl)
                Spacer()
            }
            .padding(.bottom, 84)
        } else {
            ScrollView {
                LazyVStack(spacing: T3Spacing.sm) {
                    ForEach(items) { item in
                        Button {
                            selectedItem = item
                        } label: {
                            pullRequestCard(item)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, T3Spacing.lg)
                .padding(.top, T3Spacing.xs)
                .padding(.bottom, 96)
            }
            .refreshable {
                await reload()
            }
        }
    }

    private func pullRequestCard(_ pr: PullRequestListItem) -> some View {
        T3Style.Card(padding: T3Spacing.md) {
            VStack(alignment: .leading, spacing: T3Spacing.sm) {
                HStack(spacing: T3Spacing.xs) {
                    Text("\(pr.repository) #\(pr.number)")
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(T3Color.textSecondary)
                        .lineLimit(1)
                    Spacer()
                    T3Style.Pill(
                        text: pr.stateLabel,
                        systemImage: stateIcon(for: pr),
                        tint: stateTint(for: pr),
                        emphasized: true
                    )
                }

                Text(pr.title)
                    .font(T3Typography.bodyEmphasis)
                    .foregroundStyle(T3Color.textPrimary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)

                HStack(spacing: T3Spacing.xs) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(T3Color.textTertiary)
                    Text("\(pr.headBranch) → \(pr.baseBranch)")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(T3Color.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    if pr.additions > 0 || pr.deletions > 0 {
                        HStack(spacing: 4) {
                            Text("+\(pr.additions)")
                                .foregroundStyle(T3Color.success)
                            Text("-\(pr.deletions)")
                                .foregroundStyle(T3Color.danger)
                        }
                        .font(.system(.caption2, design: .monospaced).weight(.semibold))
                    }
                }

                HStack(spacing: T3Spacing.xs) {
                    if let author = pr.authorLogin, !author.isEmpty {
                        Text("@\(author)")
                            .font(T3Typography.caption)
                            .foregroundStyle(T3Color.textTertiary)
                    }
                    if pr.viewerReviewRequested {
                        T3Style.Pill(text: "待我评审", tint: T3Color.warning, emphasized: true)
                    } else if let decision = reviewDecisionLabel(pr.reviewDecision) {
                        T3Style.Pill(text: decision.label, tint: decision.tint, emphasized: true)
                    }
                    if let checks = checksStateBadge(pr.checksState) {
                        T3Style.Pill(text: checks.label, systemImage: checks.icon, tint: checks.tint, emphasized: true)
                    }
                    Spacer()
                    Text(relativeTime(pr.updatedAt))
                        .font(T3Typography.caption)
                        .foregroundStyle(T3Color.textTertiary)
                }
            }
        }
    }

    // MARK: - Helpers

    private func reload() async {
        guard let client = env.client else { return }
        await MainActor.run {
            isLoading = true
            errorMessage = nil
        }
        do {
            let fetched = try await client.listPullRequests(
                state: stateFilter,
                involvement: involvementFilter,
                projectId: selectedProjectId,
                query: searchQuery
            )
            await MainActor.run {
                items = fetched
                isLoading = false
            }
        } catch {
            await MainActor.run {
                errorMessage = ChineseLocalization.errorDescription(error)
                isLoading = false
            }
        }
    }

    private func stateIcon(for pr: PullRequestListItem) -> String {
        if pr.isDraft && pr.state == "open" { return "doc.text" }
        switch pr.state {
        case "merged": return "arrow.triangle.merge"
        case "closed": return "xmark.circle"
        default: return "arrow.triangle.pull"
        }
    }

    private func stateTint(for pr: PullRequestListItem) -> Color {
        if pr.isDraft && pr.state == "open" { return T3Color.textSecondary }
        switch pr.state {
        case "merged": return Color(hex: "#9d7df2")
        case "closed": return T3Color.danger
        default: return T3Color.success
        }
    }

    private func reviewDecisionLabel(_ raw: String?) -> (label: String, tint: Color)? {
        switch raw?.lowercased() {
        case "approved": return ("已批准", T3Color.success)
        case "changes_requested", "changes-requested": return ("需修改", T3Color.danger)
        case "review_required", "review-required": return ("待评审", T3Color.warning)
        default: return nil
        }
    }

    private func checksStateBadge(_ raw: String?) -> (label: String, icon: String, tint: Color)? {
        switch raw?.lowercased() {
        case "success", "passed", "passing":
            return ("检查通过", "checkmark.circle.fill", T3Color.success)
        case "failure", "failed", "failing", "error":
            return ("检查失败", "xmark.circle.fill", T3Color.danger)
        case "pending", "running", "in_progress":
            return ("检查中", "clock.fill", T3Color.warning)
        default:
            return nil
        }
    }

    private func relativeTime(_ date: Date) -> String {
        let fmt = RelativeDateTimeFormatter()
        fmt.locale = Locale(identifier: "zh_Hans_CN")
        fmt.unitsStyle = .abbreviated
        return fmt.localizedString(for: date, relativeTo: Date())
    }
}

// MARK: - Pull Request Detail Sheet (#44663 Hide Viewed Files + Review + Merge)

struct PullRequestDetailSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @AppStorage("accent") private var accentRaw: String = AppAccent.blue.rawValue

    let initialItem: PullRequestListItem
    var onMutated: () -> Void

    enum SectionTab: String, CaseIterable, Identifiable {
        case overview = "概览"
        case files = "变更文件"
        case activity = "检查与讨论"
        var id: String { rawValue }
    }

    @State private var activeTab: SectionTab = .overview
    @State private var detail: PullRequestDetailModel?
    @State private var diffFiles: [ParsedDiffFile] = []
    @State private var expandedFileIds: Set<String> = []
    @State private var hideViewedFiles: Bool = false
    @State private var isLoading: Bool = true
    @State private var isLoadingDiff: Bool = false
    @State private var actionBusy: Bool = false
    @State private var errorMessage: String?
    @State private var commentDraft: String = ""
    @State private var showReviewSheet: Bool = false
    @State private var reviewBodyDraft: String = ""
    @State private var reviewVerdict: String = "approve"

    private var accentColor: Color {
        AppAccent.color(for: accentRaw)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                T3Color.surfaceGrouped.ignoresSafeArea()

                VStack(spacing: 0) {
                    sheetHeader
                        .padding(.horizontal, T3Spacing.lg)
                        .padding(.top, T3Spacing.md)
                        .padding(.bottom, T3Spacing.sm)

                    Picker("栏目", selection: $activeTab) {
                        ForEach(SectionTab.allCases) { tab in
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, T3Spacing.lg)
                    .padding(.bottom, T3Spacing.sm)

                    if let errorMessage {
                        Text(errorMessage)
                            .font(T3Typography.footnote)
                            .foregroundStyle(T3Color.danger)
                            .padding(.horizontal, T3Spacing.lg)
                            .padding(.bottom, T3Spacing.xs)
                    }

                    switch activeTab {
                    case .overview:
                        overviewSection
                    case .files:
                        filesSection
                    case .activity:
                        activitySection
                    }
                }
            }
            .navigationBarHidden(true)
            .task {
                await loadDetail()
            }
            .sheet(isPresented: $showReviewSheet) {
                reviewSubmissionSheet
            }
        }
    }

    private var sheetHeader: some View {
        HStack(spacing: T3Spacing.sm) {
            T3Style.ToolbarChip(action: { dismiss() }) {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(T3Color.textPrimary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("\(initialItem.repository) #\(initialItem.number)")
                    .font(.system(.subheadline, design: .monospaced).weight(.bold))
                    .foregroundStyle(T3Color.textPrimary)
                    .lineLimit(1)
                Text("\(initialItem.headBranch) → \(initialItem.baseBranch)")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(T3Color.textTertiary)
                    .lineLimit(1)
            }
            Spacer()
            if let url = URL(string: initialItem.url), url.scheme != nil {
                Link(destination: url) {
                    Image(systemName: "safari")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 34, height: 34)
                        .foregroundStyle(T3Color.textPrimary)
                        .background(T3Color.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                                .stroke(T3Color.separator, lineWidth: 0.5)
                        )
                }
            }
        }
    }

    // MARK: - Overview

    private var overviewSection: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: T3Spacing.lg) {
                T3Style.Card(padding: T3Spacing.md) {
                    VStack(alignment: .leading, spacing: T3Spacing.sm) {
                        HStack(spacing: T3Spacing.xs) {
                            T3Style.Pill(
                                text: initialItem.stateLabel,
                                tint: initialItem.state == "merged" ? Color(hex: "#9d7df2") : (initialItem.state == "open" ? T3Color.success : T3Color.danger),
                                emphasized: true
                            )
                            if let detail {
                                T3Style.Pill(text: "\(detail.changedFiles) 个变更文件", tint: T3Color.textSecondary)
                            }
                            Spacer()
                            HStack(spacing: 4) {
                                Text("+\(initialItem.additions)")
                                    .foregroundStyle(T3Color.success)
                                Text("-\(initialItem.deletions)")
                                    .foregroundStyle(T3Color.danger)
                            }
                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                        }

                        Text(initialItem.title)
                            .font(T3Typography.headline)
                            .foregroundStyle(T3Color.textPrimary)

                        if !initialItem.labels.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(initialItem.labels) { label in
                                        T3Style.Pill(
                                            text: label.name,
                                            tint: label.colorHex.map { Color(hex: $0) } ?? accentColor,
                                            emphasized: true
                                        )
                                    }
                                }
                            }
                        }
                    }
                }

                actionToolbarCard

                T3Style.Card(padding: T3Spacing.md) {
                    VStack(alignment: .leading, spacing: T3Spacing.sm) {
                        T3Style.SectionHeader(title: "描述")
                        if isLoading && detail == nil {
                            ProgressView().frame(maxWidth: .infinity, alignment: .center)
                        } else if let bodyText = detail?.body, !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            MarkdownText(source: bodyText, baseFont: T3Typography.callout)
                        } else {
                            Text("此拉取请求暂无正文描述。")
                                .font(T3Typography.callout)
                                .foregroundStyle(T3Color.textTertiary)
                        }
                    }
                }
            }
            .padding(.horizontal, T3Spacing.lg)
            .padding(.bottom, T3Spacing.xxxl)
        }
    }

    private var actionToolbarCard: some View {
        T3Style.Card(padding: T3Spacing.md) {
            VStack(alignment: .leading, spacing: T3Spacing.sm) {
                T3Style.SectionHeader(title: "操作")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: T3Spacing.sm) {
                        Button {
                            let bodyPreview = detail?.body ?? ""
                            let prompt = "请评审或协助处理拉取请求 #\(initialItem.number)：\(initialItem.title)\n分支：\(initialItem.headBranch) -> \(initialItem.baseBranch)\n链接：\(initialItem.url)\n\n\(String(bodyPreview.prefix(2000)))"
                            dismiss()
                            Task {
                                try? await Task.sleep(nanoseconds: 250_000_000)
                                await MainActor.run {
                                    env.openNewThread(prompt: prompt, projectId: initialItem.projectId)
                                }
                            }
                        } label: {
                            Label("以此 PR 新建会话", systemImage: "sparkles")
                                .font(.system(size: 13, weight: .semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(accentColor.opacity(0.15), in: Capsule())
                                .foregroundStyle(accentColor)
                        }
                        .buttonStyle(.plain)

                        if initialItem.state == "open" {
                            T3ToolbarButton(title: "提交评审", systemImage: "checkmark.bubble", isLoading: actionBusy) {
                                showReviewSheet = true
                            }
                        }

                        if let detail, detail.canMerge {
                            Menu {
                                ForEach(detail.mergeMethods, id: \.self) { method in
                                    Button {
                                        Task { await performAction("merge", mergeMethod: method) }
                                    } label: {
                                        Text(mergeMethodLabel(method))
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.triangle.merge")
                                    Text("合并 PR")
                                    Image(systemName: "chevron.down").font(.system(size: 9))
                                }
                                .font(.system(size: 13, weight: .semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .foregroundStyle(.white)
                                .background(T3Color.success, in: Capsule())
                            }
                            .disabled(actionBusy)
                        }

                        if initialItem.state == "open" {
                            T3ToolbarButton(title: "关闭 PR", systemImage: "xmark.circle", isLoading: actionBusy) {
                                Task { await performAction("close", mergeMethod: nil) }
                            }
                        } else if initialItem.state == "closed" {
                            T3ToolbarButton(title: "重新开启", systemImage: "arrow.uturn.backward.circle", isLoading: actionBusy) {
                                Task { await performAction("reopen", mergeMethod: nil) }
                            }
                        }
                    }
                }
            }
        }
    }

    private func mergeMethodLabel(_ raw: String) -> String {
        switch raw {
        case "squash": return "Squash 压缩合并"
        case "rebase": return "Rebase 变基合并"
        default: return "Merge 普通合并"
        }
    }

    // MARK: - Files & Viewed Filter (#44663)

    private var visibleDiffFiles: [ParsedDiffFile] {
        guard hideViewedFiles, let viewed = detail?.viewedFilePaths else {
            return diffFiles
        }
        return diffFiles.filter { !viewed.contains($0.path) }
    }

    private var filesSection: some View {
        VStack(spacing: 0) {
            HStack {
                let viewedCount = detail?.viewedFilePaths.count ?? 0
                Text("已读 \(viewedCount) / \(max(diffFiles.count, detail?.changedFiles ?? 0))")
                    .font(T3Typography.caption)
                    .foregroundStyle(T3Color.textSecondary)
                Spacer()
                Toggle(isOn: $hideViewedFiles) {
                    Text("隐藏已读文件")
                        .font(T3Typography.caption.weight(.medium))
                        .foregroundStyle(T3Color.textPrimary)
                }
                .toggleStyle(.switch)
                .labelsHidden()
                Text("隐藏已读")
                    .font(T3Typography.caption)
                    .foregroundStyle(T3Color.textSecondary)
            }
            .padding(.horizontal, T3Spacing.lg)
            .padding(.vertical, T3Spacing.xs)

            if isLoadingDiff {
                Spacer()
                ProgressView("正在加载分支差异…")
                    .font(T3Typography.footnote)
                Spacer()
            } else if visibleDiffFiles.isEmpty {
                VStack(spacing: T3Spacing.sm) {
                    Spacer()
                    Image(systemName: hideViewedFiles && !diffFiles.isEmpty ? "checkmark.circle.fill" : "doc.text.magnifyingglass")
                        .font(.system(size: 28))
                        .foregroundStyle(hideViewedFiles && !diffFiles.isEmpty ? T3Color.success : T3Color.textTertiary)
                    Text(hideViewedFiles && !diffFiles.isEmpty ? "所有变更文件均已标记为已读" : "暂无本地工作区分支差异预览")
                        .font(T3Typography.callout)
                        .foregroundStyle(T3Color.textSecondary)
                    Spacer()
                }
                .padding(.horizontal, T3Spacing.xl)
            } else {
                ScrollView {
                    LazyVStack(spacing: T3Spacing.sm) {
                        ForEach(visibleDiffFiles) { file in
                            diffFileCard(file)
                        }
                    }
                    .padding(.horizontal, T3Spacing.lg)
                    .padding(.bottom, T3Spacing.xxxl)
                }
            }
        }
    }

    private func diffFileCard(_ file: ParsedDiffFile) -> some View {
        let isViewed = detail?.viewedFilePaths.contains(file.path) == true
        let isExpanded = expandedFileIds.contains(file.id)
        return T3Style.Card(padding: T3Spacing.sm) {
            VStack(alignment: .leading, spacing: T3Spacing.xs) {
                HStack(spacing: T3Spacing.sm) {
                    Button {
                        if isExpanded {
                            expandedFileIds.remove(file.id)
                        } else {
                            expandedFileIds.insert(file.id)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(T3Color.textTertiary)
                            Text(file.path)
                                .font(.system(.caption, design: .monospaced).weight(.semibold))
                                .foregroundStyle(isViewed ? T3Color.textSecondary : T3Color.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Text("+\(file.additions) -\(file.deletions)")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(T3Color.textSecondary)

                    Button {
                        Task { await toggleFileViewed(path: file.path, currentlyViewed: isViewed) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isViewed ? "checkmark.square.fill" : "square")
                                .foregroundStyle(isViewed ? T3Color.success : T3Color.textTertiary)
                            Text("已读")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(isViewed ? T3Color.success : T3Color.textSecondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(T3Color.surfaceMuted, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if isExpanded {
                    Divider().overlay(T3Color.separator)
                    ScrollView(.horizontal, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(file.lines.prefix(400)) { line in
                                Text(diffPrefix(for: line.kind) + line.text)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(diffTextColor(for: line.kind))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(diffLineBackground(for: line.kind))
                            }
                        }
                    }
                    .background(T3Color.codeSurface)
                    .clipShape(RoundedRectangle(cornerRadius: T3Radius.sm, style: .continuous))
                }
            }
        }
    }

    private func diffPrefix(for kind: ParsedDiffLine.Kind) -> String {
        switch kind {
        case .addition: return "+ "
        case .deletion: return "- "
        case .hunkHeader, .header: return ""
        case .context: return "  "
        }
    }

    private func diffTextColor(for kind: ParsedDiffLine.Kind) -> Color {
        switch kind {
        case .addition: return T3Color.success
        case .deletion: return T3Color.danger
        case .hunkHeader: return accentColor
        default: return T3Color.textPrimary
        }
    }

    private func diffLineBackground(for kind: ParsedDiffLine.Kind) -> Color {
        switch kind {
        case .addition: return T3Color.success.opacity(0.12)
        case .deletion: return T3Color.danger.opacity(0.12)
        case .hunkHeader: return accentColor.opacity(0.08)
        default: return Color.clear
        }
    }

    // MARK: - Checks & Activity

    private var activitySection: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: T3Spacing.lg) {
                    if let checks = detail?.checks, !checks.isEmpty {
                        VStack(alignment: .leading, spacing: T3Spacing.xs) {
                            T3Style.SectionHeader(title: "流水线检查 (\(checks.count))")
                            T3Style.Card(padding: T3Spacing.md) {
                                VStack(spacing: T3Spacing.sm) {
                                    ForEach(checks) { check in
                                        HStack(spacing: T3Spacing.sm) {
                                            Image(systemName: checkIcon(check.status))
                                                .foregroundStyle(checkColor(check.status))
                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack(spacing: 6) {
                                                    Text(check.name)
                                                        .font(T3Typography.callout.weight(.medium))
                                                        .foregroundStyle(T3Color.textPrimary)
                                                    if check.isRequired {
                                                        T3Style.Pill(text: "必选", tint: T3Color.warning)
                                                    }
                                                }
                                                if let desc = check.description, !desc.isEmpty {
                                                    Text(desc)
                                                        .font(T3Typography.caption)
                                                        .foregroundStyle(T3Color.textTertiary)
                                                }
                                            }
                                            Spacer()
                                            if let raw = check.url, let u = URL(string: raw) {
                                                Link(destination: u) {
                                                    Image(systemName: "arrow.up.right.square")
                                                        .foregroundStyle(T3Color.textSecondary)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: T3Spacing.xs) {
                        T3Style.SectionHeader(title: "评审与评论 (\(detail?.comments.count ?? 0))")
                        if let comments = detail?.comments, !comments.isEmpty {
                            ForEach(comments) { c in
                                T3Style.Card(padding: T3Spacing.md) {
                                    VStack(alignment: .leading, spacing: T3Spacing.xs) {
                                        HStack {
                                            Text("@\(c.authorLogin)")
                                                .font(T3Typography.footnote.weight(.semibold))
                                                .foregroundStyle(T3Color.textPrimary)
                                            if let path = c.path {
                                                Text(c.line != nil ? "\(path):\(c.line!)" : path)
                                                    .font(.system(.caption2, design: .monospaced))
                                                    .foregroundStyle(accentColor)
                                                    .lineLimit(1)
                                            }
                                            Spacer()
                                            if c.isResolved {
                                                T3Style.Pill(text: "已解决", tint: T3Color.success, emphasized: true)
                                            }
                                        }
                                        MarkdownText(source: c.body, baseFont: T3Typography.callout)
                                    }
                                }
                            }
                        } else {
                            T3Style.Card(padding: T3Spacing.md) {
                                Text("暂无评论。")
                                    .font(T3Typography.callout)
                                    .foregroundStyle(T3Color.textTertiary)
                            }
                        }
                    }
                }
                .padding(.horizontal, T3Spacing.lg)
                .padding(.bottom, T3Spacing.xl)
            }

            if detail?.canComment != false {
                HStack(spacing: T3Spacing.sm) {
                    TextField("发表 PR 评论…", text: $commentDraft, axis: .vertical)
                        .lineLimit(1...4)
                        .font(T3Typography.callout)
                        .padding(.horizontal, T3Spacing.md)
                        .padding(.vertical, 8)
                        .background(T3Color.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                                .stroke(T3Color.separator, lineWidth: 0.5)
                        )

                    Button {
                        Task { await sendComment() }
                    } label: {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(commentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? T3Color.surfaceMuted : accentColor, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(actionBusy || commentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.horizontal, T3Spacing.lg)
                .padding(.vertical, T3Spacing.sm)
                .background(T3Color.surfaceElevated)
            }
        }
    }

    private var reviewSubmissionSheet: some View {
        NavigationStack {
            Form {
                Section("评审结论") {
                    Picker("评审结论", selection: $reviewVerdict) {
                        Text("批准 (Approve)").tag("approve")
                        Text("请求修改 (Request Changes)").tag("request-changes")
                        Text("仅评论 (Comment)").tag("comment")
                    }
                    .pickerStyle(.inline)
                }
                Section("评审意见") {
                    TextEditor(text: $reviewBodyDraft)
                        .frame(minHeight: 110)
                }
            }
            .navigationTitle("提交代码评审")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showReviewSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("提交") {
                        Task { await submitReview() }
                    }
                    .disabled(actionBusy)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - Actions

    private func loadDetail() async {
        guard let client = env.client else { return }
        await MainActor.run {
            isLoading = true
            errorMessage = nil
        }
        do {
            let loaded = try await client.getPullRequestDetail(item: initialItem)
            await MainActor.run {
                detail = loaded
                isLoading = false
            }
            if !loaded.workspaceRoot.isEmpty {
                await MainActor.run { isLoadingDiff = true }
                let diffs = (try? await client.getReviewDiffPreview(cwd: loaded.workspaceRoot, sourceKind: .branchRange)) ?? []
                await MainActor.run {
                    diffFiles = diffs
                    if let first = diffs.first {
                        expandedFileIds = [first.id]
                    }
                    isLoadingDiff = false
                }
            }
        } catch {
            await MainActor.run {
                errorMessage = ChineseLocalization.errorDescription(error)
                isLoading = false
            }
        }
    }

    private func toggleFileViewed(path: String, currentlyViewed: Bool) async {
        guard let client = env.client else { return }
        let target = !currentlyViewed
        await MainActor.run {
            if target {
                detail?.viewedFilePaths.insert(path)
            } else {
                detail?.viewedFilePaths.remove(path)
            }
        }
        do {
            try await client.setPullRequestFileViewed(item: initialItem, path: path, viewed: target)
        } catch {
            await MainActor.run {
                errorMessage = ChineseLocalization.errorDescription(error)
            }
        }
    }

    private func sendComment() async {
        guard let client = env.client else { return }
        let body = commentDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        await MainActor.run { actionBusy = true }
        do {
            try await client.commentOnPullRequest(item: initialItem, body: body)
            await MainActor.run {
                commentDraft = ""
                actionBusy = false
            }
            await loadDetail()
            onMutated()
        } catch {
            await MainActor.run {
                errorMessage = ChineseLocalization.errorDescription(error)
                actionBusy = false
            }
        }
    }

    private func submitReview() async {
        guard let client = env.client else { return }
        await MainActor.run { actionBusy = true }
        do {
            try await client.submitPullRequestReview(
                item: initialItem,
                verdict: reviewVerdict,
                body: reviewBodyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            await MainActor.run {
                reviewBodyDraft = ""
                showReviewSheet = false
                actionBusy = false
            }
            await loadDetail()
            onMutated()
        } catch {
            await MainActor.run {
                errorMessage = ChineseLocalization.errorDescription(error)
                actionBusy = false
            }
        }
    }

    private func performAction(_ action: String, mergeMethod: String?) async {
        guard let client = env.client else { return }
        await MainActor.run { actionBusy = true }
        do {
            try await client.runPullRequestAction(item: initialItem, action: action, mergeMethod: mergeMethod)
            await MainActor.run { actionBusy = false }
            onMutated()
            dismiss()
        } catch {
            await MainActor.run {
                errorMessage = ChineseLocalization.errorDescription(error)
                actionBusy = false
            }
        }
    }

    private func checkIcon(_ status: String) -> String {
        switch status.lowercased() {
        case "success", "passed": return "checkmark.circle.fill"
        case "failure", "failed", "error": return "xmark.circle.fill"
        default: return "clock.fill"
        }
    }

    private func checkColor(_ status: String) -> Color {
        switch status.lowercased() {
        case "success", "passed": return T3Color.success
        case "failure", "failed", "error": return T3Color.danger
        default: return T3Color.warning
        }
    }
}
