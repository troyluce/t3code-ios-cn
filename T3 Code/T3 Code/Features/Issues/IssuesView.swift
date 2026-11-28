import Foundation
import SwiftUI
import UIKit

struct IssuesView: View {
    @Environment(AppEnvironment.self) private var env
    @AppStorage("accent") private var accentRaw: String = AppAccent.blue.rawValue

    @State private var stateFilter: String = "open"
    @State private var involvementFilter: String = "all"
    @State private var selectedProjectId: ProjectID?
    @State private var searchQuery: String = ""
    @State private var items: [IssueListItem] = []
    @State private var scopes: [IssueScopeOption] = []
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    @State private var selectedIssue: IssueListItem?
    @State private var showCreateSheet: Bool = false

    private let stateOptions: [(id: String, label: String)] = [
        ("open", "开启"),
        ("closed", "已关闭"),
        ("all", "全部")
    ]

    private let involvementOptions: [(id: String, label: String)] = [
        ("all", "全部"),
        ("assigned", "指派给我"),
        ("authored", "我创建的")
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
            .task(id: reloadKey) {
                await reload()
            }
            .sheet(item: $selectedIssue) { issue in
                IssueDetailSheet(initialItem: issue) {
                    Task { await reload() }
                }
                .environment(env)
            }
            .sheet(isPresented: $showCreateSheet) {
                CreateIssueSheet(scopes: availableScopes) {
                    Task { await reload() }
                }
                .environment(env)
            }
        }
    }

    private var reloadKey: String {
        "\(env.activeProfileID ?? "none")|\(stateFilter)|\(involvementFilter)|\(selectedProjectId?.rawValue ?? "all")|\(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    private var availableScopes: [IssueScopeOption] {
        if !scopes.isEmpty { return scopes }
        return env.threadList.projects.map { proj in
            IssueScopeOption(
                projectId: proj.id,
                projectTitle: proj.title,
                tracker: "github",
                host: nil,
                scope: proj.title
            )
        }
    }

    // MARK: - Header & Filters

    private var headerBar: some View {
        HStack(spacing: T3Spacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text("议题")
                    .font(T3Typography.title)
                    .foregroundStyle(T3Color.textPrimary)
                Text(env.activeServerDisplayName)
                    .font(T3Typography.caption)
                    .foregroundStyle(T3Color.textTertiary)
            }
            Spacer()
            ConnectionPill(state: env.connectionStatus)
            if !availableScopes.isEmpty {
                T3Style.ToolbarChip(action: { showCreateSheet = true }) {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(accentColor)
                }
            }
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
                TextField("搜索议题标题、编号或关键词…", text: $searchQuery)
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
                        filterChip(title: opt.label, isSelected: stateFilter == opt.id) {
                            stateFilter = opt.id
                        }
                    }

                    Divider()
                        .frame(height: 18)
                        .padding(.horizontal, 2)

                    ForEach(involvementOptions, id: \.id) { opt in
                        filterChip(title: opt.label, isSelected: involvementFilter == opt.id) {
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
                                Text(selectedProjectId.flatMap { env.threadList.project(id: $0)?.title } ?? "全部项目")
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

    private func filterChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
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

    // MARK: - Body

    @ViewBuilder
    private var contentBody: some View {
        if let errorMessage, items.isEmpty {
            VStack(spacing: T3Spacing.md) {
                Spacer()
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 28))
                    .foregroundStyle(T3Color.warning)
                Text("无法加载议题")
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
                Text("正在同步议题列表…")
                    .font(T3Typography.footnote)
                    .foregroundStyle(T3Color.textSecondary)
                Spacer()
            }
            .padding(.bottom, 84)
        } else if items.isEmpty {
            VStack(spacing: T3Spacing.md) {
                Spacer()
                Image(systemName: "circle.dotted.circle")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(T3Color.textTertiary)
                    .frame(width: 56, height: 56)
                    .background(T3Color.surfaceElevated)
                    .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                            .stroke(T3Color.separator, lineWidth: 0.5)
                    )
                Text("暂无匹配的议题")
                    .font(T3Typography.headline)
                Text("当前筛选条件下没有议题。可点击右上角“+”创建新议题，或在桌面端连接 GitHub / Linear。")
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
                    ForEach(items) { issue in
                        Button {
                            selectedIssue = issue
                        } label: {
                            issueCard(issue)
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

    private func issueCard(_ issue: IssueListItem) -> some View {
        T3Style.Card(padding: T3Spacing.md) {
            VStack(alignment: .leading, spacing: T3Spacing.sm) {
                HStack(spacing: T3Spacing.xs) {
                    Text("\(issue.scope) · \(issue.displayKey)")
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(T3Color.textSecondary)
                        .lineLimit(1)
                    Spacer()
                    T3Style.Pill(
                        text: issue.stateName,
                        systemImage: issue.stateCategory == "closed" ? "checkmark.circle.fill" : "smallcircle.filled.circle",
                        tint: issue.stateCategory == "closed" ? Color(hex: "#9d7df2") : T3Color.success,
                        emphasized: true
                    )
                }

                Text(issue.title)
                    .font(T3Typography.bodyEmphasis)
                    .foregroundStyle(T3Color.textPrimary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)

                if !issue.labels.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(issue.labels) { label in
                                T3Style.Pill(
                                    text: label.name,
                                    tint: label.colorHex.map { Color(hex: $0) } ?? accentColor,
                                    emphasized: true
                                )
                            }
                        }
                    }
                }

                HStack(spacing: T3Spacing.sm) {
                    if !issue.assignees.isEmpty {
                        Label(issue.assignees.joined(separator: ", "), systemImage: "person")
                            .font(T3Typography.caption)
                            .foregroundStyle(T3Color.textTertiary)
                            .lineLimit(1)
                    } else if let author = issue.authorLogin {
                        Text("@\(author)")
                            .font(T3Typography.caption)
                            .foregroundStyle(T3Color.textTertiary)
                    }
                    if issue.commentCount > 0 {
                        Label("\(issue.commentCount)", systemImage: "bubble.right")
                            .font(T3Typography.caption)
                            .foregroundStyle(T3Color.textTertiary)
                    }
                    Spacer()
                    Text(relativeTime(issue.updatedAt))
                        .font(T3Typography.caption)
                        .foregroundStyle(T3Color.textTertiary)
                }
            }
        }
    }

    private func reload() async {
        guard let client = env.client else { return }
        await MainActor.run {
            isLoading = true
            errorMessage = nil
        }
        do {
            let result = try await client.listIssues(
                state: stateFilter,
                involvement: involvementFilter,
                projectId: selectedProjectId,
                query: searchQuery
            )
            await MainActor.run {
                items = result.items
                if !result.scopes.isEmpty {
                    scopes = result.scopes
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

    private func relativeTime(_ date: Date) -> String {
        let fmt = RelativeDateTimeFormatter()
        fmt.locale = Locale(identifier: "zh_Hans_CN")
        fmt.unitsStyle = .abbreviated
        return fmt.localizedString(for: date, relativeTo: Date())
    }
}

// MARK: - Create Issue Sheet

struct CreateIssueSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let scopes: [IssueScopeOption]
    var onCreated: () -> Void

    @State private var selectedScopeID: String = ""
    @State private var title: String = ""
    @State private var bodyText: String = ""
    @State private var isSubmitting: Bool = false
    @State private var errorMessage: String?

    private var selectedScope: IssueScopeOption? {
        scopes.first { $0.id == selectedScopeID } ?? scopes.first
    }

    var body: some View {
        NavigationStack {
            Form {
                if !scopes.isEmpty {
                    Section("目标仓库 / 追踪器") {
                        Picker("范围", selection: $selectedScopeID) {
                            ForEach(scopes) { s in
                                Text("\(s.scope) (\(s.tracker))").tag(s.id)
                            }
                        }
                    }
                }

                Section("标题") {
                    TextField("简要描述问题或需求…", text: $title)
                }

                Section("详细说明 (支持 Markdown)") {
                    TextEditor(text: $bodyText)
                        .frame(minHeight: 140)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(T3Color.danger)
                            .font(T3Typography.footnote)
                    }
                }
            }
            .navigationTitle("新建议题")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if selectedScopeID.isEmpty, let first = scopes.first {
                    selectedScopeID = first.id
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") {
                        Task { await submit() }
                    }
                    .disabled(isSubmitting || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedScope == nil)
                }
            }
        }
    }

    private func submit() async {
        guard let client = env.client, let scope = selectedScope else { return }
        await MainActor.run {
            isSubmitting = true
            errorMessage = nil
        }
        do {
            try await client.createIssue(scope: scope, title: title, body: bodyText)
            await MainActor.run {
                isSubmitting = false
                onCreated()
                dismiss()
            }
        } catch {
            await MainActor.run {
                errorMessage = ChineseLocalization.errorDescription(error)
                isSubmitting = false
            }
        }
    }
}

// MARK: - Issue Detail Sheet

struct IssueDetailSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @AppStorage("accent") private var accentRaw: String = AppAccent.blue.rawValue

    let initialItem: IssueListItem
    var onMutated: () -> Void

    @State private var detail: IssueDetailModel?
    @State private var currentStateName: String = ""
    @State private var isLoading: Bool = true
    @State private var isBusy: Bool = false
    @State private var commentDraft: String = ""
    @State private var errorMessage: String?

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

                    if let errorMessage {
                        Text(errorMessage)
                            .font(T3Typography.footnote)
                            .foregroundStyle(T3Color.danger)
                            .padding(.horizontal, T3Spacing.lg)
                            .padding(.bottom, T3Spacing.xs)
                    }

                    ScrollView {
                        VStack(alignment: .leading, spacing: T3Spacing.lg) {
                            T3Style.Card(padding: T3Spacing.md) {
                                VStack(alignment: .leading, spacing: T3Spacing.sm) {
                                    HStack {
                                        stateMenuOrBadge
                                        Spacer()
                                        Button {
                                            let desc = detail?.body ?? ""
                                            let prompt = "请处理议题 \(initialItem.displayKey)：\(initialItem.title)\n链接：\(initialItem.url)\n\n\(String(desc.prefix(2500)))"
                                            dismiss()
                                            Task {
                                                try? await Task.sleep(nanoseconds: 250_000_000)
                                                await MainActor.run {
                                                    env.openNewThread(prompt: prompt, projectId: initialItem.projectId)
                                                }
                                            }
                                        } label: {
                                            Label("以此议题新建会话", systemImage: "sparkles")
                                                .font(.system(size: 12, weight: .semibold))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(accentColor.opacity(0.15), in: Capsule())
                                                .foregroundStyle(accentColor)
                                        }
                                        .buttonStyle(.plain)
                                    }

                                    Text(initialItem.title)
                                        .font(T3Typography.headline)
                                        .foregroundStyle(T3Color.textPrimary)
                                }
                            }

                            T3Style.Card(padding: T3Spacing.md) {
                                VStack(alignment: .leading, spacing: T3Spacing.sm) {
                                    T3Style.SectionHeader(title: "正文描述")
                                    if isLoading && detail == nil {
                                        ProgressView().frame(maxWidth: .infinity, alignment: .center)
                                    } else if let bodyText = detail?.body, !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        MarkdownText(source: bodyText, baseFont: T3Typography.callout)
                                    } else {
                                        Text("暂无描述内容。")
                                            .font(T3Typography.callout)
                                            .foregroundStyle(T3Color.textTertiary)
                                    }
                                }
                            }

                            VStack(alignment: .leading, spacing: T3Spacing.xs) {
                                T3Style.SectionHeader(title: "评论 (\(detail?.comments.count ?? 0))")
                                if let comments = detail?.comments, !comments.isEmpty {
                                    ForEach(comments) { c in
                                        T3Style.Card(padding: T3Spacing.md) {
                                            VStack(alignment: .leading, spacing: T3Spacing.xs) {
                                                Text("@\(c.authorLogin)")
                                                    .font(T3Typography.footnote.weight(.semibold))
                                                    .foregroundStyle(T3Color.textPrimary)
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

                    if detail?.writable != false {
                        HStack(spacing: T3Spacing.sm) {
                            TextField("添加议题评论…", text: $commentDraft, axis: .vertical)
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
                                Task { await submitComment() }
                            } label: {
                                Image(systemName: "paperplane.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 38, height: 38)
                                    .background(commentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? T3Color.surfaceMuted : accentColor, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .disabled(isBusy || commentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        .padding(.horizontal, T3Spacing.lg)
                        .padding(.vertical, T3Spacing.sm)
                        .background(T3Color.surfaceElevated)
                    }
                }
            }
            .navigationBarHidden(true)
            .onAppear {
                currentStateName = initialItem.stateName
            }
            .task {
                await loadDetail()
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: T3Spacing.sm) {
            T3Style.ToolbarChip(action: { dismiss() }) {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(T3Color.textPrimary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("\(initialItem.scope) · \(initialItem.displayKey)")
                    .font(.system(.subheadline, design: .monospaced).weight(.bold))
                    .foregroundStyle(T3Color.textPrimary)
                    .lineLimit(1)
                Text(initialItem.tracker.uppercased())
                    .font(T3Typography.caption)
                    .foregroundStyle(T3Color.textTertiary)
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

    @ViewBuilder
    private var stateMenuOrBadge: some View {
        if let states = detail?.states, !states.isEmpty, detail?.writable != false {
            Menu {
                ForEach(states) { opt in
                    Button {
                        Task { await updateState(opt.name) }
                    } label: {
                        if opt.name == currentStateName {
                            Label(opt.name, systemImage: "checkmark")
                        } else {
                            Text(opt.name)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(currentStateName.isEmpty ? initialItem.stateName : currentStateName)
                        .font(.system(size: 12, weight: .semibold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(T3Color.success.opacity(0.16), in: Capsule())
                .foregroundStyle(T3Color.success)
            }
        } else {
            T3Style.Pill(
                text: currentStateName.isEmpty ? initialItem.stateName : currentStateName,
                tint: initialItem.stateCategory == "closed" ? Color(hex: "#9d7df2") : T3Color.success,
                emphasized: true
            )
        }
    }

    private func loadDetail() async {
        guard let client = env.client else { return }
        await MainActor.run {
            isLoading = true
            errorMessage = nil
        }
        do {
            let loaded = try await client.getIssueDetail(item: initialItem)
            await MainActor.run {
                detail = loaded
                isLoading = false
            }
        } catch {
            await MainActor.run {
                errorMessage = ChineseLocalization.errorDescription(error)
                isLoading = false
            }
        }
    }

    private func updateState(_ newState: String) async {
        guard let client = env.client else { return }
        await MainActor.run { isBusy = true }
        do {
            try await client.setIssueState(item: initialItem, stateName: newState)
            await MainActor.run {
                currentStateName = newState
                isBusy = false
            }
            onMutated()
        } catch {
            await MainActor.run {
                errorMessage = ChineseLocalization.errorDescription(error)
                isBusy = false
            }
        }
    }

    private func submitComment() async {
        guard let client = env.client else { return }
        let body = commentDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        await MainActor.run { isBusy = true }
        do {
            try await client.commentOnIssue(item: initialItem, body: body)
            await MainActor.run {
                commentDraft = ""
                isBusy = false
            }
            await loadDetail()
            onMutated()
        } catch {
            await MainActor.run {
                errorMessage = ChineseLocalization.errorDescription(error)
                isBusy = false
            }
        }
    }
}
