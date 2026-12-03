import Foundation
import SwiftUI

struct ThreadView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var store: ThreadStore
    @State private var isImplementingPlan: Bool = false

    @State private var showRenameSheet: Bool = false
    @State private var showDiffSheet: Bool = false
    @State private var showFilesSheet: Bool = false
    @State private var fileJumpTarget: (path: String, line: Int?)?
    @State private var directPreviewFileTarget: DetectedFileReference?
    @State private var showWebBrowserSheet: Bool = false
    @State private var showTerminalSheet: Bool = false
    @State private var showGitSheet: Bool = false
    @State private var showSubagentsSheet: Bool = false
    @State private var showHostResourcesSheet: Bool = false
    @State private var showSnoozeSheet: Bool = false

    @State private var gitStatus: VcsStatusSummary?
    @State private var gitRefs: [VcsRefItem] = []
    @State private var newBranchName: String = ""
    @State private var gitStatusError: String?
    @State private var isRefreshingGitStatus: Bool = false
    @State private var isRunningGitAction: Bool = false
    @State private var commitMessageDraft: String = ""
    @State private var commitInlineExpanded: Bool = false
    @State private var confirmPullPresented: Bool = false
    @State private var confirmPushPresented: Bool = false
    @State private var gitToast: GitToastInfo?
    @State private var gitToastDismissTask: Task<Void, Never>?

    @AppStorage("accent") private var accentRaw: String = AppAccent.blue.rawValue
    let threadShell: ThreadShell

    init(threadShell: ThreadShell) {
        self.threadShell = threadShell
        _store = State(initialValue: ThreadStore(threadId: threadShell.id))
    }

    var body: some View {
        VStack(spacing: 0) {
            ThreadHeaderView(
                thread: resolvedThread,
                project: env.threadList.project(id: threadShell.projectId),
                branch: store.detail?.branch ?? gitStatus?.refName ?? threadShell.branch,
                session: store.session,
                subagentCount: store.subagents.count,
                isPinned: (store.detail?.pinnedAt ?? threadShell.pinnedAt) != nil,
                isSettled: (store.detail?.settledAt ?? threadShell.settledAt) != nil,
                isSnoozed: IndefiniteSnooze.isEffectivelySnoozed(snoozedUntil: store.detail?.snoozedUntil ?? threadShell.snoozedUntil),
                onBack: { dismiss() },
                onOpenBrowser: { showWebBrowserSheet = true },
                onOpenFiles: gitCwd == nil ? nil : {
                    fileJumpTarget = nil
                    showFilesSheet = true
                },
                onOpenTerminal: gitCwd == nil ? nil : { showTerminalSheet = true },
                onViewDiffs: { showDiffSheet = true },
                onOpenGit: gitCwd == nil ? nil : { openGitSheet() },
                gitIndicatorTint: gitIndicatorTint,
                onOpenSubagents: store.subagents.isEmpty ? nil : { showSubagentsSheet = true },
                onOpenHostLoad: { showHostResourcesSheet = true },
                onRename: { showRenameSheet = true },
                onRegenerateTitle: {
                    Task { try? await env.client?.regenerateThreadTitle(threadId: threadShell.id) }
                },
                onTogglePin: togglePin,
                onToggleSettle: toggleSettle,
                onSnoozeOrWake: snoozeOrWake,
                onSetInteractionMode: { mode in
                    Task { await store.setInteractionMode(mode) }
                },
                onSetRuntimeMode: { mode in
                    Task { await store.setRuntimeMode(mode) }
                },
                onArchive: archiveThread,
                onUnarchive: unarchiveThread,
                onDelete: deleteThread,
                isArchived: threadShell.archivedAt != nil
            )

            lifecycleStatusBanner

            MessageTimelineView(
                store: store,
                threadShell: threadShell,
                onOpenFileReference: { path, line in
                    directPreviewFileTarget = DetectedFileReference(path: path, line: line)
                },
                onRetryLoad: {
                    Task {
                        if let client = env.client {
                            await store.retry(client: client)
                        }
                    }
                }
            )
            .id(threadShell.id)

            actionablePanels

            ComposerView(store: store, workspaceCwd: gitCwd)
        }
        .background(T3Color.surfaceGrouped)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: threadShell.id) {
            guard let client = env.client else { return }
            await store.start(client: client)
            // Defer secondary metadata RPCs until the thread snapshot arrives (or 650ms cap)
            // so `orchestration.subscribeThread` gets full remote WebSocket priority first.
            for _ in 0..<13 {
                if store.hasReceivedLiveSnapshot || Task.isCancelled { break }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            guard !Task.isCancelled else { return }
            async let gitRefresh: Void = refreshGitStatus()
            async let hostRefresh: Void = env.refreshHostResources()
            _ = await (gitRefresh, hostRefresh)
        }
        .onDisappear {
            Task { await store.stop() }
        }
        .sheet(isPresented: $showRenameSheet) {
            ThreadRenameSheet(initial: store.detail?.title ?? threadShell.title) { newTitle in
                showRenameSheet = false
                Task { await renameThread(newTitle) }
            } onCancel: {
                showRenameSheet = false
            }
            .presentationDetents([.height(220), .medium])
        }
        .sheet(isPresented: $showFilesSheet) {
            if let cwd = gitCwd {
                ThreadFilesView(
                    threadId: threadShell.id,
                    cwd: cwd,
                    initialFilePath: fileJumpTarget?.path,
                    initialLine: fileJumpTarget?.line
                )
                .environment(env)
            }
        }
        .sheet(item: $directPreviewFileTarget) { target in
            T3DirectFilePreviewSheet(
                threadId: threadShell.id,
                cwd: gitCwd ?? "",
                filePath: target.path,
                targetLine: target.line,
                onBrowseFolder: gitCwd == nil ? nil : {
                    fileJumpTarget = nil
                    showFilesSheet = true
                }
            )
            .environment(env)
        }
        .sheet(isPresented: $showWebBrowserSheet) {
            let defaultWebURL = defaultBrowserPreviewURL
            T3WebBrowserSheet(initialURL: defaultWebURL, initialTitle: "网页预览")
                .environment(env)
        }
        .sheet(isPresented: $showTerminalSheet) {
            if let cwd = gitCwd {
                ThreadTerminalView(threadId: threadShell.id, cwd: cwd)
                    .environment(env)
            }
        }
        .sheet(isPresented: $showDiffSheet) {
            ThreadReviewDiffSheet(
                threadId: threadShell.id,
                cwd: gitCwd,
                completedTurnCount: store.detail?.completedTurnCount ?? 1,
                fallbackActivityChanges: store.diffChanges,
                onSendInlineComment: { comment in
                    Task {
                        await store.sendMessage(
                            text: comment,
                            attachments: [],
                            fallbackModelSelection: threadShell.modelSelection
                        )
                    }
                }
            )
            .environment(env)
        }
        .sheet(isPresented: $showGitSheet) {
            gitSheet
        }
        .sheet(isPresented: $showSubagentsSheet) {
            SubagentsInspectorSheet(store: store)
                .environment(env)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showHostResourcesSheet) {
            HostResourcesSheet()
                .environment(env)
                .presentationDetents([.height(340), .medium])
        }
        .sheet(isPresented: $showSnoozeSheet) {
            SnoozePickerSheet(thread: threadShell) { untilISO, _ in
                showSnoozeSheet = false
                Task { try? await env.client?.snoozeThread(threadId: threadShell.id, snoozedUntil: untilISO) }
            }
            .presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder
    private var lifecycleStatusBanner: some View {
        let snoozedUntil = store.detail?.snoozedUntil ?? threadShell.snoozedUntil
        if IndefiniteSnooze.isEffectivelySnoozed(snoozedUntil: snoozedUntil) {
            HStack(spacing: T3Spacing.sm) {
                Image(systemName: "moon.zzz.fill")
                    .foregroundStyle(T3Color.warning)
                Text("已暂缓（\(IndefiniteSnooze.wakeBadgeLabel(snoozedUntil: snoozedUntil))）")
                    .font(T3Typography.footnote.weight(.medium))
                Spacer()
                Button("立即唤醒") {
                    Task { try? await env.client?.unsnoozeThread(threadId: threadShell.id) }
                }
                .font(T3Typography.footnote.weight(.semibold))
                .foregroundStyle(AppAccent.color(for: accentRaw))
            }
            .padding(.horizontal, T3Spacing.lg)
            .padding(.vertical, 8)
            .background(T3Color.warning.opacity(0.10))
        }
    }

    @ViewBuilder
    private var actionablePanels: some View {
        VStack(spacing: T3Spacing.md) {
            if let plan = store.latestProposedPlan {
                ProposedPlanCard(plan: plan,
                                 isImplementing: isImplementingPlan) {
                    Task { await implementPlan(plan) }
                }
            }

            ForEach(store.pendingSecretRequests) { req in
                SecretRequestCard(request: req) { single, multi, decline in
                    Task {
                        await store.respondSecretRequest(
                            req,
                            singleSecret: single,
                            fieldValues: multi,
                            decline: decline
                        )
                    }
                }
            }

            ForEach(store.pendingApprovals) { approval in
                PendingApprovalCard(approval: approval) { decision in
                    Task { await store.respondApproval(approval, decision: decision) }
                }
            }

            ForEach(store.pendingUserInputs) { input in
                PendingUserInputCard(pendingInput: input) { answers in
                    Task { await store.respondUserInput(input, answers: answers) }
                }
            }

            if let lastError = store.lastError {
                HStack {
                    Text(lastError)
                        .font(T3Typography.footnote)
                        .foregroundStyle(T3Color.danger)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        store.lastError = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(T3Color.textTertiary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(T3Spacing.md)
                .background(T3Color.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
            }
        }
        .padding(.horizontal, T3Spacing.lg)
        .padding(.bottom, store.pendingApprovals.isEmpty
                          && store.pendingUserInputs.isEmpty
                          && store.pendingSecretRequests.isEmpty
                          && store.latestProposedPlan == nil
                          && store.lastError == nil ? 0 : T3Spacing.sm)
    }

    // MARK: - Git Overview & Branch / PR Sheet

    private func openGitSheet() {
        commitInlineExpanded = false
        commitMessageDraft = ""
        showGitSheet = true
        Task { await refreshGitStatus() }
    }

    private var gitIndicatorTint: Color? {
        guard let status = gitStatus, status.isRepo else { return nil }
        if status.behindCount > 0 { return T3Color.warning }
        if status.hasWorkingTreeChanges || status.aheadCount > 0 || status.hasUpstream == false {
            return AppAccent.color(for: accentRaw)
        }
        return nil
    }

    private var defaultBrowserPreviewURL: URL {
        // Prefer the latest HTTP(S) URL mentioned in assistant messages (e.g., dev server port 5173/3000)
        for msg in store.messages.reversed() where msg.role == .assistant {
            if let range = msg.text.range(of: #"https?://[^\s\)\]>\"'`]+"#, options: .regularExpression) {
                let candidate = String(msg.text[range])
                if let url = URL(string: candidate), url.host != nil {
                    return url
                }
            }
        }
        if let host = env.serverURL?.host, !host.isEmpty {
            let scheme = env.serverURL?.scheme ?? "http"
            if let url = URL(string: "\(scheme)://\(host):5173") {
                return url
            }
        }
        return env.serverURL ?? URL(string: "https://example.com")!
    }

    private var gitSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: T3Spacing.lg) {
                    if let status = gitStatus, let cwd = gitCwd {
                        if !status.isRepo {
                            Text("当前目录不是 Git 仓库。")
                                .font(T3Typography.footnote)
                                .foregroundStyle(T3Color.textSecondary)
                        } else {
                            gitStatusBlock(status: status, cwd: cwd)
                            gitBranchSwitcherBlock(cwd: cwd)
                            if let pr = status.pr {
                                gitLinkedPRCard(pr)
                            }
                            if status.hasWorkingTreeChanges {
                                gitFilesList(status: status)
                            }
                            if commitInlineExpanded {
                                commitInlineEditor(status: status)
                            } else {
                                gitActionRow(status: status)
                            }
                            if let gitToast {
                                gitToastView(gitToast)
                            }
                        }
                    } else if let gitStatusError {
                        Text(gitStatusError)
                            .font(T3Typography.footnote)
                            .foregroundStyle(T3Color.danger)
                    } else {
                        ProgressView("正在加载 Git 状态…")
                    }
                }
                .padding(T3Spacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(T3Color.surfaceGrouped)
            .navigationTitle("Git 与分支")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task { await refreshGitStatus() }
                    } label: {
                        if isRefreshingGitStatus {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(isRefreshingGitStatus)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showGitSheet = false }
                }
            }
            .confirmationDialog("从上游拉取更新？", isPresented: $confirmPullPresented, titleVisibility: .visible) {
                Button("拉取") { Task { await runPull() } }
                Button("取消", role: .cancel) {}
            }
            .confirmationDialog("推送到远程分支？", isPresented: $confirmPushPresented, titleVisibility: .visible) {
                Button("推送") { Task { await runGitAction(.push) } }
                Button("推送并创建 PR") { Task { await runGitAction(.createPr) } }
                Button("取消", role: .cancel) {}
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func gitBranchSwitcherBlock(cwd: String) -> some View {
        T3Style.Card(padding: T3Spacing.md) {
            VStack(alignment: .leading, spacing: T3Spacing.sm) {
                HStack {
                    Text("切换或新建分支")
                        .font(T3Typography.caption)
                        .foregroundStyle(T3Color.textSecondary)
                    Spacer()
                    if !gitRefs.isEmpty {
                        Menu {
                            ForEach(gitRefs.filter { !$0.isRemote }) { ref in
                                Button {
                                    Task {
                                        try? await env.client?.switchVcsRef(cwd: cwd, refName: ref.name)
                                        await refreshGitStatus()
                                    }
                                } label: {
                                    if ref.isCurrent {
                                        Label(ref.name, systemImage: "checkmark")
                                    } else {
                                        Text(ref.name)
                                    }
                                }
                            }
                        } label: {
                            Label("选择本地分支", systemImage: "arrow.triangle.branch")
                                .font(T3Typography.caption.weight(.semibold))
                        }
                    }
                }

                HStack(spacing: T3Spacing.sm) {
                    TextField("新分支名称（如 feat/mobile-ui）", text: $newBranchName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.footnote, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(T3Color.surfaceMuted, in: RoundedRectangle(cornerRadius: 8))

                    Button("新建并切换") {
                        let name = newBranchName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !name.isEmpty else { return }
                        newBranchName = ""
                        Task {
                            try? await env.client?.createVcsRef(cwd: cwd, refName: name, switchRef: true)
                            await refreshGitStatus()
                        }
                    }
                    .font(T3Typography.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .disabled(newBranchName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func gitLinkedPRCard(_ pr: VcsPullRequestStatus) -> some View {
        T3Style.Card(padding: T3Spacing.md) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("PR #\(pr.number)")
                            .font(.system(.caption, design: .monospaced).weight(.bold))
                            .foregroundStyle(T3Color.primary)
                        T3Style.Pill(text: pr.state, tint: pr.state == "merged" ? T3Color.primary : T3Color.success, emphasized: true)
                    }
                    Text(pr.title)
                        .font(T3Typography.callout)
                        .foregroundStyle(T3Color.textPrimary)
                        .lineLimit(2)
                }
                Spacer()
                if let url = URL(string: pr.url) {
                    Link(destination: url) {
                        Image(systemName: "arrow.up.right.square")
                            .font(.title3)
                            .foregroundStyle(T3Color.primary)
                    }
                }
            }
        }
    }

    private func gitStatusBlock(status: VcsStatusSummary, cwd: String) -> some View {
        VStack(alignment: .leading, spacing: T3Spacing.sm) {
            HStack(spacing: T3Spacing.sm) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(T3Color.textTertiary)
                Text(status.refName ?? "无分支")
                    .font(T3Typography.bodyEmphasis)
                    .foregroundStyle(T3Color.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: T3Spacing.sm)
                if status.aheadCount > 0 {
                    Label("\(status.aheadCount)", systemImage: "arrow.up")
                        .font(T3Typography.footnote.weight(.semibold))
                        .foregroundStyle(AppAccent.color(for: accentRaw))
                }
                if status.behindCount > 0 {
                    Label("\(status.behindCount)", systemImage: "arrow.down")
                        .font(T3Typography.footnote.weight(.semibold))
                        .foregroundStyle(T3Color.warning)
                }
            }
            Text(cwd)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(T3Color.textTertiary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(T3Spacing.md)
        .background(T3Color.surfaceElevated, in: RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous).stroke(T3Color.separator, lineWidth: 0.5))
    }

    private func gitFilesList(status: VcsStatusSummary) -> some View {
        VStack(alignment: .leading, spacing: T3Spacing.sm) {
            HStack {
                Text("未提交文件变更")
                    .font(T3Typography.caption)
                    .foregroundStyle(T3Color.textTertiary)
                Spacer()
                Text("\(status.workingTree.files.count)")
                    .font(T3Typography.caption)
                    .foregroundStyle(T3Color.textTertiary)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(status.workingTree.files.prefix(40).enumerated()), id: \.offset) { index, file in
                    HStack(spacing: T3Spacing.sm) {
                        Text(file.path)
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(T3Color.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if file.insertions > 0 {
                            Text("+\(file.insertions)")
                                .font(.system(.footnote, design: .monospaced))
                                .foregroundStyle(T3Color.success)
                        }
                        if file.deletions > 0 {
                            Text("−\(file.deletions)")
                                .font(.system(.footnote, design: .monospaced))
                                .foregroundStyle(T3Color.danger)
                        }
                    }
                    .padding(.horizontal, T3Spacing.md)
                    .padding(.vertical, 8)
                    if index < min(status.workingTree.files.count, 40) - 1 {
                        Divider().foregroundStyle(T3Color.separator)
                    }
                }
            }
            .background(T3Color.surfaceElevated, in: RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous).stroke(T3Color.separator, lineWidth: 0.5))
        }
    }

    private func gitActionRow(status: VcsStatusSummary) -> some View {
        VStack(spacing: T3Spacing.sm) {
            HStack(spacing: T3Spacing.sm) {
                Button {
                    confirmPullPresented = true
                } label: {
                    Label("拉取", systemImage: "arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(isRunningGitAction || !status.isRepo)

                Button {
                    commitMessageDraft = ""
                    commitInlineExpanded = true
                } label: {
                    Label("提交", systemImage: "checkmark.seal")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(isRunningGitAction || !status.hasWorkingTreeChanges)

                Button {
                    confirmPushPresented = true
                } label: {
                    Label("推送 / PR", systemImage: "arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(AppAccent.color(for: accentRaw))
                .disabled(isRunningGitAction || !status.isRepo)
            }
        }
    }

    private func commitInlineEditor(status: VcsStatusSummary) -> some View {
        VStack(alignment: .leading, spacing: T3Spacing.sm) {
            TextField("提交说明…", text: $commitMessageDraft, axis: .vertical)
                .lineLimit(3...5)
                .padding(T3Spacing.md)
                .background(T3Color.surfaceElevated, in: RoundedRectangle(cornerRadius: T3Radius.md))
                .overlay(RoundedRectangle(cornerRadius: T3Radius.md).stroke(T3Color.separator, lineWidth: 0.5))

            HStack(spacing: T3Spacing.sm) {
                Button("取消") {
                    commitInlineExpanded = false
                }
                .buttonStyle(.bordered)

                Button("仅提交") {
                    let msg = commitMessageDraft
                    commitInlineExpanded = false
                    Task { await runGitAction(.commit, commitMessage: msg) }
                }
                .buttonStyle(.bordered)
                .disabled(commitMessageDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button("提交并推送 PR") {
                    let msg = commitMessageDraft
                    commitInlineExpanded = false
                    Task { await runGitAction(.commitPushPr, commitMessage: msg) }
                }
                .buttonStyle(.borderedProminent)
                .tint(AppAccent.color(for: accentRaw))
                .disabled(commitMessageDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func gitToastView(_ toast: GitToastInfo) -> some View {
        let tint = toast.isSuccess ? T3Color.success : T3Color.danger
        return HStack(spacing: T3Spacing.sm) {
            Image(systemName: toast.isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(toast.title).font(T3Typography.footnote.weight(.semibold))
                if let detail = toast.detail {
                    Text(detail).font(T3Typography.caption).foregroundStyle(T3Color.textSecondary)
                }
            }
            Spacer()
        }
        .padding(T3Spacing.sm)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: T3Radius.sm))
    }

    // MARK: - Helpers & Mutations

    private var resolvedThread: ThreadHeaderView.ThreadDescriptor {
        let title = store.detail?.title ?? threadShell.title
        let selection = store.detail?.modelSelection ?? threadShell.modelSelection
        let model = env.serverConfig?.modelDisplayLabel(selection: selection) ?? selection.model
        let interaction = store.detail?.interactionMode ?? threadShell.interactionMode
        let runtime = store.detail?.runtimeMode ?? threadShell.runtimeMode
        let updated = store.detail?.updatedAt ?? threadShell.updatedAt
        return .init(title: title,
                     model: model,
                     interactionMode: interaction,
                     runtimeMode: runtime,
                     updatedAt: updated)
    }

    private var gitCwd: String? {
        if let path = store.detail?.worktreePath, !path.isEmpty { return path }
        if let path = threadShell.worktreePath, !path.isEmpty { return path }
        return env.threadList.project(id: threadShell.projectId)?.workspaceRoot
    }

    private func togglePin() {
        guard let client = env.client else { return }
        let isPinned = (store.detail?.pinnedAt ?? threadShell.pinnedAt) != nil
        Task {
            if isPinned {
                try? await client.unpinThread(threadId: threadShell.id)
            } else {
                try? await client.pinThread(threadId: threadShell.id)
            }
        }
    }

    private func toggleSettle() {
        guard let client = env.client else { return }
        let isSettled = (store.detail?.settledAt ?? threadShell.settledAt) != nil
        Task {
            if isSettled {
                try? await client.unsettleThread(threadId: threadShell.id)
            } else {
                try? await client.settleThread(threadId: threadShell.id)
            }
        }
    }

    private func snoozeOrWake() {
        let snoozedUntil = store.detail?.snoozedUntil ?? threadShell.snoozedUntil
        if IndefiniteSnooze.isEffectivelySnoozed(snoozedUntil: snoozedUntil) {
            Task { try? await env.client?.unsnoozeThread(threadId: threadShell.id) }
        } else {
            showSnoozeSheet = true
        }
    }

    private func renameThread(_ newTitle: String) async {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let client = env.client else { return }
        do {
            try await client.renameThread(threadId: threadShell.id, title: trimmed)
        } catch {
            await MainActor.run { store.lastError = ChineseLocalization.errorDescription(error) }
        }
    }

    private func archiveThread() {
        guard let client = env.client else { return }
        Task {
            do {
                try await client.archiveThread(threadId: threadShell.id)
                await MainActor.run { dismiss() }
            } catch {
                await MainActor.run { store.lastError = ChineseLocalization.errorDescription(error) }
            }
        }
    }

    private func unarchiveThread() {
        guard let client = env.client else { return }
        Task { try? await client.unarchiveThread(threadId: threadShell.id) }
    }

    private func deleteThread() {
        guard let client = env.client else { return }
        Task {
            do {
                try await client.deleteThread(threadId: threadShell.id)
                await MainActor.run { dismiss() }
            } catch {
                await MainActor.run { store.lastError = ChineseLocalization.errorDescription(error) }
            }
        }
    }

    private func refreshGitStatus() async {
        guard let client = env.client, let cwd = gitCwd else { return }
        await MainActor.run {
            isRefreshingGitStatus = true
            gitStatusError = nil
        }
        defer { Task { @MainActor in isRefreshingGitStatus = false } }
        do {
            async let statusReq = client.refreshVcsStatus(cwd: cwd)
            async let refsReq = client.listVcsRefs(cwd: cwd, limit: 60)
            let status = try await statusReq
            let refs = (try? await refsReq) ?? []
            await MainActor.run {
                gitStatus = status
                gitRefs = refs
            }
        } catch {
            await MainActor.run { gitStatusError = ChineseLocalization.errorDescription(error) }
        }
    }

    private func runPull() async {
        guard let client = env.client, let cwd = gitCwd else { return }
        await MainActor.run { isRunningGitAction = true }
        defer { Task { @MainActor in isRunningGitAction = false } }
        do {
            let summary = try await client.vcsPull(cwd: cwd)
            await refreshGitStatus()
            await MainActor.run {
                presentGitToast(.init(title: "拉取完成 (\(summary.refName))", detail: summary.upstreamRef, isSuccess: true))
            }
        } catch {
            await MainActor.run {
                presentGitToast(.init(title: "拉取失败", detail: ChineseLocalization.errorDescription(error), isSuccess: false))
            }
        }
    }

    private func runGitAction(_ action: GitStackedAction, commitMessage: String? = nil) async {
        guard let client = env.client, let cwd = gitCwd else { return }
        await MainActor.run { isRunningGitAction = true }
        defer { Task { @MainActor in isRunningGitAction = false } }
        do {
            let summary = try await client.runGitStackedAction(
                cwd: cwd,
                action: action,
                commitMessage: commitMessage,
                threadId: threadShell.id,
                projectId: threadShell.projectId
            )
            await refreshGitStatus()
            await MainActor.run {
                presentGitToast(.init(title: summary.toastTitle, detail: summary.toastDescription, isSuccess: true))
            }
        } catch {
            await MainActor.run {
                presentGitToast(.init(title: "Git 操作失败", detail: ChineseLocalization.errorDescription(error), isSuccess: false))
            }
        }
    }

    private func presentGitToast(_ toast: GitToastInfo) {
        gitToastDismissTask?.cancel()
        gitToast = toast
        gitToastDismissTask = Task { [toastID = toast.id] in
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if gitToast?.id == toastID { gitToast = nil }
            }
        }
    }

    private func implementPlan(_ plan: ProposedPlan) async {
        guard !isImplementingPlan else { return }
        await MainActor.run { isImplementingPlan = true }
        defer { Task { @MainActor in isImplementingPlan = false } }
        await store.implementProposedPlan(plan)
    }
}

private struct GitToastInfo: Equatable, Identifiable {
    let id: UUID = UUID()
    let title: String
    let detail: String?
    let isSuccess: Bool
}

// MARK: - Compact Mobile Thread Header (Matches Android ThreadHeader.tsx)

struct ThreadHeaderView: View {
    struct ThreadDescriptor {
        let title: String
        let model: String
        let interactionMode: ProviderInteractionMode
        let runtimeMode: RuntimeMode
        let updatedAt: Date
    }

    let thread: ThreadDescriptor
    let project: ProjectShell?
    let branch: String?
    let session: OrchestrationSession?
    let subagentCount: Int
    let isPinned: Bool
    let isSettled: Bool
    let isSnoozed: Bool

    let onBack: () -> Void
    var onOpenBrowser: (() -> Void)? = nil
    var onOpenFiles: (() -> Void)?
    var onOpenTerminal: (() -> Void)?
    let onViewDiffs: () -> Void
    var onOpenGit: (() -> Void)?
    var gitIndicatorTint: Color?
    var onOpenSubagents: (() -> Void)?
    let onOpenHostLoad: () -> Void
    let onRename: () -> Void
    let onRegenerateTitle: () -> Void
    let onTogglePin: () -> Void
    let onToggleSettle: () -> Void
    let onSnoozeOrWake: () -> Void
    let onSetInteractionMode: (ProviderInteractionMode) -> Void
    let onSetRuntimeMode: (RuntimeMode) -> Void
    let onArchive: () -> Void
    let onUnarchive: () -> Void
    let onDelete: () -> Void
    let isArchived: Bool

    @State private var confirmDelete: Bool = false

    var body: some View {
        HStack(spacing: 8) {
            T3Style.ToolbarChip(size: 34, action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(T3Color.textPrimary)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(thread.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(T3Color.textPrimary)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    if let project {
                        Text(project.title)
                            .lineLimit(1)
                    }
                    if let branch, !branch.isEmpty {
                        Text("·")
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 9))
                        Text(branch)
                            .lineLimit(1)
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(T3Color.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let onOpenBrowser {
                T3Style.ToolbarChip(size: 32, action: onOpenBrowser) {
                    Image(systemName: "globe")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(T3Color.textPrimary)
                }
                .accessibilityLabel("网页预览")
            }

            if let onOpenFiles {
                T3Style.ToolbarChip(size: 32, action: onOpenFiles) {
                    Image(systemName: "folder")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(T3Color.textPrimary)
                }
                .accessibilityLabel("工作区文件")
            }

            if let onOpenTerminal {
                T3Style.ToolbarChip(size: 32, action: onOpenTerminal) {
                    Image(systemName: "terminal")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(T3Color.textPrimary)
                }
                .accessibilityLabel("远程终端")
            }

            T3Style.ToolbarChip(size: 32, action: onViewDiffs) {
                Image(systemName: "plus.forwardslash.minus")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(T3Color.textPrimary)
            }
            .accessibilityLabel("代码差异")

            if let onOpenGit {
                T3Style.ToolbarChip(size: 32, action: onOpenGit) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(T3Color.textPrimary)
                }
                .overlay(alignment: .topTrailing) {
                    if let tint = gitIndicatorTint {
                        Circle()
                            .fill(tint)
                            .frame(width: 7, height: 7)
                            .offset(x: 2, y: -2)
                    }
                }
            }

            actionsMenu
        }
        .padding(.horizontal, T3Spacing.md)
        .padding(.vertical, 8)
        .background(T3Color.surfaceGrouped)
        .overlay(alignment: .bottom) {
            Rectangle().fill(T3Color.separator).frame(height: 0.5)
        }
        .confirmationDialog("永久删除此会话？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive, action: onDelete)
            Button("取消", role: .cancel) {}
        }
    }

    private var actionsMenu: some View {
        Menu {
            Section("会话管理") {
                Button(action: onTogglePin) {
                    Label(isPinned ? "取消置顶" : "置顶会话", systemImage: isPinned ? "pin.slash" : "pin")
                }
                Button(action: onToggleSettle) {
                    Label(isSettled ? "重新激活会话" : "标记为已结项", systemImage: isSettled ? "arrow.uturn.backward.circle" : "checkmark.circle")
                }
                Button(action: onSnoozeOrWake) {
                    Label(isSnoozed ? "立即唤醒" : "暂缓会话…", systemImage: isSnoozed ? "sun.max" : "moon.zzz")
                }
                Button(action: onRename) {
                    Label("重命名会话", systemImage: "pencil")
                }
                Button(action: onRegenerateTitle) {
                    Label("智能重生成标题", systemImage: "sparkles")
                }
            }

            Section("巡检面板") {
                if let onOpenSubagents {
                    Button(action: onOpenSubagents) {
                        Label("子智能体 (\(subagentCount))", systemImage: "person.2")
                    }
                }
                Button(action: onOpenHostLoad) {
                    Label("远程主机 CPU / 内存 / 磁盘", systemImage: "cpu")
                }
            }

            Section("会话模式") {
                ForEach(ProviderInteractionMode.allCases) { mode in
                    Button {
                        onSetInteractionMode(mode)
                    } label: {
                        if thread.interactionMode == mode {
                            Label(mode.label, systemImage: "checkmark")
                        } else {
                            Text(mode.label)
                        }
                    }
                }
            }

            Section("执行权限") {
                ForEach(RuntimeMode.allCases) { mode in
                    Button {
                        onSetRuntimeMode(mode)
                    } label: {
                        if thread.runtimeMode == mode {
                            Label(mode.label, systemImage: "checkmark")
                        } else {
                            Text(mode.label)
                        }
                    }
                }
            }

            Section {
                if isArchived {
                    Button(action: onUnarchive) {
                        Label("取消归档", systemImage: "tray.and.arrow.up")
                    }
                } else {
                    Button(action: onArchive) {
                        Label("归档会话", systemImage: "archivebox")
                    }
                }
                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Label("永久删除", systemImage: "trash")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 32, height: 32)
                .foregroundStyle(T3Color.textPrimary)
                .background(T3Color.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous).stroke(T3Color.separator, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Secret Request Card (#44810)

struct SecretRequestCard: View {
    let request: PendingSecretRequest
    let onSubmit: (String?, [String: String]?, Bool) -> Void

    @State private var singleValue: String = ""
    @State private var fieldValues: [String: String] = [:]

    var body: some View {
        T3Style.Card(padding: T3Spacing.md) {
            VStack(alignment: .leading, spacing: T3Spacing.md) {
                HStack(spacing: 8) {
                    Image(systemName: "key.fill")
                        .foregroundStyle(T3Color.warning)
                    Text(request.label)
                        .font(T3Typography.bodyEmphasis)
                        .foregroundStyle(T3Color.textPrimary)
                    Spacer()
                    T3Style.Pill(text: "隐私输入", tint: T3Color.warning, emphasized: true)
                }

                if !request.reason.isEmpty {
                    Text(request.reason)
                        .font(T3Typography.footnote)
                        .foregroundStyle(T3Color.textSecondary)
                }

                if let url = request.validPageURL {
                    Link(destination: url) {
                        Label("打开获取凭证页面", systemImage: "arrow.up.right.square")
                            .font(T3Typography.footnote.weight(.semibold))
                            .foregroundStyle(T3Color.primary)
                    }
                }

                if request.fields.isEmpty {
                    SecureField(request.placeholder ?? "输入密钥或令牌（不会进入对话记录）", text: $singleValue)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(10)
                        .background(T3Color.surfaceMuted, in: RoundedRectangle(cornerRadius: 8))
                } else {
                    ForEach(request.fields) { f in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(f.label)
                                .font(T3Typography.caption)
                                .foregroundStyle(T3Color.textSecondary)
                            if f.isSecret {
                                SecureField(f.placeholder ?? "", text: Binding(
                                    get: { fieldValues[f.name] ?? "" },
                                    set: { fieldValues[f.name] = $0 }
                                ))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(10)
                                .background(T3Color.surfaceMuted, in: RoundedRectangle(cornerRadius: 8))
                            } else {
                                TextField(f.placeholder ?? "", text: Binding(
                                    get: { fieldValues[f.name] ?? "" },
                                    set: { fieldValues[f.name] = $0 }
                                ))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(10)
                                .background(T3Color.surfaceMuted, in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                }

                HStack(spacing: T3Spacing.sm) {
                    Button("拒绝") {
                        onSubmit(nil, nil, true)
                    }
                    .buttonStyle(.bordered)

                    Button("安全提交") {
                        if request.fields.isEmpty {
                            onSubmit(singleValue, nil, false)
                        } else {
                            onSubmit(nil, fieldValues, false)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(request.fields.isEmpty
                              ? singleValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              : request.fields.contains { (fieldValues[$0.name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                }
            }
        }
    }
}

// MARK: - Subagents & Host Resources Sheets (#44714)

struct SubagentsInspectorSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Bindable var store: ThreadStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(store.subagents) { sub in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(sub.title)
                            .font(T3Typography.bodyEmphasis)
                        Spacer()
                        T3Style.Pill(
                            text: sub.statusLabel,
                            tint: sub.isActive ? T3Color.warning : T3Color.success,
                            emphasized: true
                        )
                    }
                    if let summary = sub.summary, !summary.isEmpty {
                        Text(summary)
                            .font(T3Typography.footnote)
                            .foregroundStyle(T3Color.textSecondary)
                            .lineLimit(3)
                    }
                    HStack {
                        if let childId = sub.childThreadId {
                            Button("打开子会话") {
                                dismiss()
                                env.navigateToThreadID(ThreadID(rawValue: childId))
                            }
                            .font(T3Typography.caption.weight(.semibold))
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        Spacer()
                        if sub.isActive {
                            Button(role: .destructive) {
                                Task { await store.stopSubagent(sub.id) }
                            } label: {
                                Label("停止", systemImage: "stop.fill")
                                    .font(T3Typography.caption)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .navigationTitle("子智能体")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

struct HostResourcesSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var isRefreshing: Bool = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: T3Spacing.md) {
                    if let res = env.hostResources {
                        metricCard(
                            title: "CPU 负载 (\(res.cpuCount) 核)",
                            percent: (res.cpuUtilization ?? 0) * 100.0,
                            detail: res.cpuUtilization.map { String(format: "%.0f%% 使用中", $0 * 100) } ?? "采样中"
                        )
                        metricCard(
                            title: "内存占用",
                            percent: res.memoryUsedPercent,
                            detail: "可用 \(HostResourcesModel.formatBytes(res.availableMemoryBytes)) / 总计 \(HostResourcesModel.formatBytes(res.totalMemoryBytes))"
                        )
                        if let diskPct = res.diskUsedPercent,
                           let free = res.diskFreeBytes,
                           let total = res.diskTotalBytes {
                            metricCard(
                                title: "磁盘空间",
                                percent: diskPct,
                                detail: "剩余 \(HostResourcesModel.formatBytes(free)) / 总计 \(HostResourcesModel.formatBytes(total))"
                            )
                        }
                    } else {
                        ProgressView("正在读取远程主机负载…")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, T3Spacing.xl)
                    }
                }
                .padding(T3Spacing.lg)
            }
            .background(T3Color.surfaceGrouped)
            .navigationTitle("远程主机资源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task {
                            isRefreshing = true
                            await env.refreshHostResources()
                            isRefreshing = false
                        }
                    } label: {
                        if isRefreshing {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                await env.refreshHostResources()
            }
        }
    }

    private func metricCard(title: String, percent: Double, detail: String) -> some View {
        let clamped = min(100, max(0, percent))
        let tint: Color = clamped >= 88 ? T3Color.danger : (clamped >= 70 ? T3Color.warning : T3Color.success)
        return T3Style.Card(padding: T3Spacing.md) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(title)
                        .font(T3Typography.bodyEmphasis)
                    Spacer()
                    Text(String(format: "%.0f%%", clamped))
                        .font(.system(.callout, design: .monospaced).weight(.bold))
                        .foregroundStyle(tint)
                }
                ProgressView(value: clamped, total: 100)
                    .tint(tint)
                Text(detail)
                    .font(T3Typography.caption)
                    .foregroundStyle(T3Color.textSecondary)
            }
        }
    }
}

struct ThreadRenameSheet: View {
    let initial: String
    let onSave: (String) -> Void
    let onCancel: () -> Void

    @State private var text: String

    init(initial: String, onSave: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.initial = initial
        self.onSave = onSave
        self.onCancel = onCancel
        _text = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("会话标题", text: $text)
            }
            .navigationTitle("重命名会话")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(text)
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
