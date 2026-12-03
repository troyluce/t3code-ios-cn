import Foundation
import SwiftUI

enum ThreadGroupingMode: String, CaseIterable {
    case shelves = "按状态分组"
    case projects = "按项目分组"
}

enum ThreadSortOrder: String, CaseIterable {
    case recent = "最近更新"
    case name   = "名称"
}

struct ThreadsListView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var searchQuery: String = ""
    @State private var selectedProjectFilter: ProjectID?
    @State private var groupingMode: ThreadGroupingMode = .shelves
    @State private var sortOrder: ThreadSortOrder = .recent
    @State private var collapsedShelves: Set<String> = ["settled"]
    @State private var settledVisibleLimit: Int = 10
    @State private var pendingDeleteThread: ThreadShell?
    @State private var snoozingThread: ThreadShell?
    @State private var renamingThread: ThreadShell?
    @State private var renameDraft: String = ""
    @State private var showArchivedView: Bool = false
    @State private var showAddProjectSheet: Bool = false
    @State private var showServerSwitcher: Bool = false
    @State private var actionError: String?
    @State private var undoBanner: UndoableThreadAction?
    @State private var undoDismissTask: Task<Void, Never>?

    @AppStorage("accent") private var accentRaw: String = AppAccent.blue.rawValue

    var body: some View {
        @Bindable var bindableEnv = env
        NavigationStack(path: $bindableEnv.threadNavigationPath) {
            ZStack(alignment: .bottom) {
                T3Color.surfaceGrouped.ignoresSafeArea()

                VStack(spacing: 0) {
                    headerBar
                        .padding(.horizontal, T3Spacing.lg)
                        .padding(.top, T3Spacing.sm)
                        .padding(.bottom, T3Spacing.sm)

                    if let pressure = env.hostPressure, pressure.isWarningVisible {
                        hostPressureBanner(pressure)
                            .padding(.horizontal, T3Spacing.lg)
                            .padding(.bottom, T3Spacing.sm)
                    }

                    searchAndFilterStrip
                        .padding(.bottom, T3Spacing.sm)

                    mainContent
                }

                if let undoBanner {
                    undoToastView(undoBanner)
                        .padding(.horizontal, T3Spacing.lg)
                        .padding(.bottom, 76) // Positioned cleanly above floating tab bar (#44687)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.28, dampingFraction: 0.86), value: undoBanner)
            .navigationDestination(for: ThreadShell.self) { thread in
                ThreadView(threadShell: thread)
                    .environment(env)
            }
            .navigationDestination(isPresented: $showArchivedView) {
                ArchivedThreadsView()
                    .environment(env)
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $snoozingThread) { thread in
                SnoozePickerSheet(thread: thread) { untilISO, label in
                    snoozingThread = nil
                    performSnooze(thread: thread, until: untilISO, label: label)
                }
                .presentationDetents([.medium, .large])
            }
            .sheet(item: $renamingThread) { thread in
                ThreadRenameSheet(initial: thread.title) { newTitle in
                    renamingThread = nil
                    Task {
                        try? await env.client?.renameThread(threadId: thread.id, title: newTitle)
                    }
                } onCancel: {
                    renamingThread = nil
                }
                .presentationDetents([.height(220), .medium])
            }
            .sheet(isPresented: $showAddProjectSheet) {
                AddProjectSheet()
                    .environment(env)
                    .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showServerSwitcher) {
                ServerSwitcherSheet()
                    .environment(env)
                    .presentationDetents([.medium, .large])
            }
            .alert("操作失败",
                   isPresented: Binding(get: { actionError != nil },
                                        set: { if !$0 { actionError = nil } })) {
                Button("好", role: .cancel) { actionError = nil }
            } message: {
                Text(actionError ?? "")
            }
            .confirmationDialog("永久删除此会话？",
                                isPresented: Binding(get: { pendingDeleteThread != nil },
                                                     set: { if !$0 { pendingDeleteThread = nil } }),
                                titleVisibility: .visible,
                                presenting: pendingDeleteThread) { thread in
                Button("删除", role: .destructive) {
                    let target = thread
                    pendingDeleteThread = nil
                    delete(thread: target)
                }
                Button("取消", role: .cancel) { pendingDeleteThread = nil }
            } message: { _ in
                Text("此会话将从服务器永久移除且不可恢复。")
            }
            .onChange(of: searchQuery) { _, query in
                triggerRemoteSearch(query)
            }
        }
    }

    // MARK: - Header Bar (matches Android 2.4.0 HomeScreen)

    private var headerBar: some View {
        HStack(spacing: T3Spacing.sm) {
            Button {
                showServerSwitcher = true
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(env.connectionStatus.tint)
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(env.activeServerDisplayName)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(T3Color.textPrimary)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(T3Color.textTertiary)
                        }
                        Text(env.connectionStatus.label)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(T3Color.textTertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: T3Spacing.sm)

            T3Style.ToolbarChip(action: { showAddProjectSheet = true }) {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(T3Color.textPrimary)
            }
            .disabled(env.connectionStatus != .connected)

            Menu {
                Section("视图模式") {
                    ForEach(ThreadGroupingMode.allCases, id: \.self) { mode in
                        Button {
                            groupingMode = mode
                        } label: {
                            if groupingMode == mode {
                                Label(mode.rawValue, systemImage: "checkmark")
                            } else {
                                Text(mode.rawValue)
                            }
                        }
                    }
                }
                Section("排序") {
                    ForEach(ThreadSortOrder.allCases, id: \.self) { order in
                        Button {
                            sortOrder = order
                        } label: {
                            if sortOrder == order {
                                Label(order.rawValue, systemImage: "checkmark")
                            } else {
                                Text(order.rawValue)
                            }
                        }
                    }
                }
                Section {
                    Button {
                        showArchivedView = true
                    } label: {
                        Label("已归档会话", systemImage: "archivebox")
                    }
                    Button {
                        Task {
                            await env.refreshServerConfig()
                            await env.refreshHostResources()
                        }
                    } label: {
                        Label("刷新服务器状态", systemImage: "arrow.clockwise")
                    }
                }
            } label: {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 34, height: 34)
                    .foregroundStyle(T3Color.textPrimary)
                    .background(T3Color.surfaceElevated)
                    .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                            .stroke(T3Color.separator, lineWidth: 0.5)
                    )
            }
            .buttonStyle(.plain)
        }
    }

    private func hostPressureBanner(_ pressure: HostPressureModel) -> some View {
        let isSevere = pressure.worstLevel == "severe"
        let tint = isSevere ? T3Color.danger : T3Color.warning
        return HStack(spacing: T3Spacing.sm) {
            Image(systemName: isSevere ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
            Text(pressure.summaryText)
                .font(T3Typography.caption)
                .foregroundStyle(T3Color.textPrimary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, T3Spacing.md)
        .padding(.vertical, 8)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                .stroke(tint.opacity(0.35), lineWidth: 0.6)
        )
    }

    private var searchAndFilterStrip: some View {
        VStack(spacing: T3Spacing.sm) {
            HStack(spacing: T3Spacing.sm) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14))
                    .foregroundStyle(T3Color.textTertiary)
                TextField("搜索会话标题、分支或消息内容…", text: $searchQuery)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(T3Typography.callout)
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
            .background(T3Color.surfaceElevated, in: RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                    .stroke(T3Color.separator, lineWidth: 0.5)
            )
            .padding(.horizontal, T3Spacing.lg)

            if !env.threadList.projects.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        projectFilterChip(title: "全部项目", id: nil)
                        ForEach(env.threadList.projects) { project in
                            projectFilterChip(title: project.title, id: project.id)
                        }
                    }
                    .padding(.horizontal, T3Spacing.lg)
                }
            }
        }
    }

    private func projectFilterChip(title: String, id: ProjectID?) -> some View {
        let isSelected = selectedProjectFilter == id
        let accent = AppAccent.color(for: accentRaw)
        return Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                selectedProjectFilter = id
            }
        } label: {
            Text(title)
                .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? accent : T3Color.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule().fill(isSelected ? accent.opacity(0.14) : T3Color.surfaceElevated)
                )
                .overlay(
                    Capsule().stroke(isSelected ? accent.opacity(0.4) : T3Color.separator, lineWidth: 0.5)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Main Content

    @ViewBuilder
    private var mainContent: some View {
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQuery.isEmpty {
            searchResultsList(query: trimmedQuery)
        } else if nonArchivedThreads.isEmpty && env.threadList.projects.isEmpty {
            if !env.threadList.hasReceivedSnapshot && env.connectionStatus != .offline {
                threadListLoadingView
            } else {
                emptyState
            }
        } else if groupingMode == .shelves {
            shelvesListView
        } else {
            projectsListView
        }
    }

    private var threadListLoadingView: some View {
        VStack(spacing: T3Spacing.md) {
            ProgressView()
                .controlSize(.regular)
                .tint(AppAccent.color(for: accentRaw))
            Text("正在加载远程会话列表…")
                .font(T3Typography.callout.weight(.medium))
                .foregroundStyle(T3Color.textSecondary)
            Text(env.activeServerDisplayName)
                .font(T3Typography.caption)
                .foregroundStyle(T3Color.textTertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var shelvesListView: some View {
        List {
            ForEach(ThreadShelfCategory.allCases) { shelf in
                let rawItems = env.threadList.shelfThreads(shelf, projectFilter: selectedProjectFilter)
                let items = sortThreads(rawItems)
                if !items.isEmpty {
                    Section {
                        if !collapsedShelves.contains(shelf.id) {
                            let visible = shelf == .settled ? Array(items.prefix(settledVisibleLimit)) : items
                            ForEach(visible) { thread in
                                interactiveThreadRow(thread, showProject: selectedProjectFilter == nil)
                            }
                            if shelf == .settled && items.count > settledVisibleLimit {
                                Button {
                                    settledVisibleLimit += 15
                                } label: {
                                    Text("显示更多已结项会话（剩余 \(items.count - settledVisibleLimit) 个）")
                                        .font(T3Typography.footnote.weight(.medium))
                                        .foregroundStyle(AppAccent.color(for: accentRaw))
                                }
                            }
                        }
                    } header: {
                        shelfSectionHeader(shelf: shelf, count: items.count)
                    }
                }
            }

            if nonArchivedThreads.isEmpty {
                Section("可用项目") {
                    ForEach(env.threadList.projects) { proj in
                        Button {
                            env.showNewThreadSheet = true
                        } label: {
                            HStack {
                                Label(proj.title, systemImage: "folder")
                                    .foregroundStyle(T3Color.textPrimary)
                                Spacer()
                                Image(systemName: "plus.circle.fill")
                                    .foregroundStyle(AppAccent.color(for: accentRaw))
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) {
            Color.clear.frame(height: 82)
        }
    }

    private func shelfSectionHeader(shelf: ThreadShelfCategory, count: Int) -> some View {
        let isCollapsed = collapsedShelves.contains(shelf.id)
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                if isCollapsed {
                    collapsedShelves.remove(shelf.id)
                } else {
                    collapsedShelves.insert(shelf.id)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                Image(systemName: shelf.systemImage)
                    .font(.system(size: 11, weight: .semibold))
                Text(shelf.title)
                    .font(.system(size: 12, weight: .semibold))
                Text("\(count)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(T3Color.surfaceMuted, in: Capsule())
                Spacer()
            }
            .foregroundStyle(T3Color.textSecondary)
            .textCase(nil)
        }
        .buttonStyle(.plain)
    }

    private var projectsListView: some View {
        List {
            ForEach(env.threadList.projects.filter { selectedProjectFilter == nil || $0.id == selectedProjectFilter }) { project in
                let pThreads = sortThreads(nonArchivedThreads.filter { $0.projectId == project.id })
                Section(project.title) {
                    if pThreads.isEmpty {
                        Button {
                            env.showNewThreadSheet = true
                        } label: {
                            Label("在此项目新建会话", systemImage: "plus")
                                .font(T3Typography.footnote)
                                .foregroundStyle(AppAccent.color(for: accentRaw))
                        }
                    } else {
                        ForEach(pThreads) { thread in
                            interactiveThreadRow(thread, showProject: false)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) {
            Color.clear.frame(height: 82)
        }
    }

    private func searchResultsList(query: String) -> some View {
        let localMatches = nonArchivedThreads.filter { t in
            if let pf = selectedProjectFilter, t.projectId != pf { return false }
            let projTitle = env.threadList.project(id: t.projectId)?.title ?? ""
            return t.title.localizedCaseInsensitiveContains(query)
                || (t.branch?.localizedCaseInsensitiveContains(query) == true)
                || projTitle.localizedCaseInsensitiveContains(query)
        }
        let localIDs = Set(localMatches.map(\.id))
        let remoteExtras = env.threadList.searchResults.filter { !localIDs.contains($0.threadId) }

        return List {
            if !localMatches.isEmpty {
                Section("本地会话匹配") {
                    ForEach(localMatches) { thread in
                        interactiveThreadRow(thread, showProject: true)
                    }
                }
            }
            if !remoteExtras.isEmpty {
                Section("全文检索结果") {
                    ForEach(remoteExtras) { hit in
                        Button {
                            env.navigateToThreadID(hit.threadId)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(hit.title)
                                    .font(T3Typography.body.weight(.medium))
                                    .foregroundStyle(T3Color.textPrimary)
                                if let snippet = hit.snippet, !snippet.isEmpty {
                                    Text(snippet)
                                        .font(T3Typography.caption)
                                        .foregroundStyle(T3Color.textSecondary)
                                        .lineLimit(2)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            if localMatches.isEmpty && remoteExtras.isEmpty && !env.threadList.isSearching {
                Text("未找到与“\(query)”匹配的会话")
                    .font(T3Typography.callout)
                    .foregroundStyle(T3Color.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, T3Spacing.xl)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) {
            Color.clear.frame(height: 82)
        }
    }

    private func interactiveThreadRow(_ thread: ThreadShell, showProject: Bool) -> some View {
        NavigationLink(value: thread) {
            ThreadRow(thread: thread, showProjectName: showProject)
        }
        .listRowBackground(T3Color.surfaceElevated)
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                togglePin(thread: thread)
            } label: {
                Label(thread.isPinned ? "取消置顶" : "置顶",
                      systemImage: thread.isPinned ? "pin.slash" : "pin.fill")
            }
            .tint(T3Color.primary)

            Button {
                if thread.isSnoozed {
                    wakeThread(thread)
                } else {
                    snoozingThread = thread
                }
            } label: {
                Label(thread.isSnoozed ? "唤醒" : "暂缓",
                      systemImage: thread.isSnoozed ? "sun.max.fill" : "moon.zzz.fill")
            }
            .tint(T3Color.warning)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button {
                toggleSettle(thread: thread)
            } label: {
                Label(thread.isSettled ? "激活" : "结项",
                      systemImage: thread.isSettled ? "arrow.uturn.backward" : "checkmark.circle")
            }
            .tint(T3Color.success)

            Button {
                archive(thread: thread)
            } label: {
                Label("归档", systemImage: "archivebox")
            }
            .tint(.gray)
        }
        .contextMenu {
            Button {
                togglePin(thread: thread)
            } label: {
                Label(thread.isPinned ? "取消置顶" : "置顶会话",
                      systemImage: thread.isPinned ? "pin.slash" : "pin")
            }

            Button {
                toggleSettle(thread: thread)
            } label: {
                Label(thread.isSettled ? "重新设为进行中" : "标记为已结项",
                      systemImage: thread.isSettled ? "arrow.uturn.backward.circle" : "checkmark.circle")
            }

            if thread.isSnoozed {
                Button {
                    wakeThread(thread)
                } label: {
                    Label("立即唤醒", systemImage: "sun.max")
                }
            } else {
                Button {
                    snoozingThread = thread
                } label: {
                    Label("暂缓会话…", systemImage: "moon.zzz")
                }
            }

            Divider()

            Button {
                renameDraft = thread.title
                renamingThread = thread
            } label: {
                Label("重命名会话", systemImage: "pencil")
            }

            Button {
                regenerateTitle(thread: thread)
            } label: {
                Label("智能重生成标题", systemImage: "sparkles")
            }

            Divider()

            Button {
                archive(thread: thread)
            } label: {
                Label("归档", systemImage: "archivebox")
            }

            Button(role: .destructive) {
                pendingDeleteThread = thread
            } label: {
                Label("永久删除", systemImage: "trash")
            }
        }
    }

    // MARK: - Empty State & Undo Toast

    private var emptyState: some View {
        VStack(spacing: T3Spacing.md) {
            Spacer()
            Image(systemName: "terminal")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(AppAccent.color(for: accentRaw))
                .frame(width: 58, height: 58)
                .background(T3Color.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                        .stroke(T3Color.separator, lineWidth: 0.5)
                )
            Text("暂无会话")
                .font(T3Typography.title)
            Text(env.connectionStatus == .connected
                 ? (env.threadList.projects.isEmpty ? "服务器暂未添加项目，点击右上角文件夹图标添加。" : "点击右下角 + 按钮开始新的编码会话。")
                 : "正在连接 T3 Code 服务器…")
                .font(T3Typography.callout)
                .foregroundStyle(T3Color.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, T3Spacing.xl)

            if let detail = env.connectionStatus.detail {
                Text(detail)
                    .font(T3Typography.footnote)
                    .foregroundStyle(T3Color.danger)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, T3Spacing.xl)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func undoToastView(_ action: UndoableThreadAction) -> some View {
        HStack(spacing: T3Spacing.md) {
            Text(action.message)
                .font(T3Typography.callout)
                .foregroundStyle(T3Color.textPrimary)
                .lineLimit(1)
            Spacer(minLength: T3Spacing.sm)
            Button {
                let current = action
                undoBanner = nil
                Task { await current.performUndo() }
            } label: {
                Text(action.undoTitle)
                    .font(T3Typography.callout.weight(.semibold))
                    .foregroundStyle(AppAccent.color(for: accentRaw))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, T3Spacing.lg)
        .padding(.vertical, 12)
        .background(
            Capsule().fill(T3Color.surfaceElevated)
        )
        .overlay(
            Capsule().stroke(T3Color.separator, lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
    }

    private func presentUndo(_ item: UndoableThreadAction) {
        undoDismissTask?.cancel()
        undoBanner = item
        undoDismissTask = Task { [id = item.id] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if undoBanner?.id == id {
                    undoBanner = nil
                }
            }
        }
    }

    // MARK: - Actions

    private var nonArchivedThreads: [ThreadShell] {
        env.threadList.threads.filter { $0.archivedAt == nil }
    }

    private func sortThreads(_ list: [ThreadShell]) -> [ThreadShell] {
        switch sortOrder {
        case .recent:
            return list.sorted {
                let l = $0.latestUserMessageAt ?? $0.updatedAt
                let r = $1.latestUserMessageAt ?? $1.updatedAt
                return l > r
            }
        case .name:
            return list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    private func togglePin(thread: ThreadShell) {
        guard let client = env.client else { return }
        let wasPinned = thread.isPinned
        Task {
            do {
                if wasPinned {
                    try await client.unpinThread(threadId: thread.id)
                } else {
                    try await client.pinThread(threadId: thread.id)
                }
            } catch {
                await MainActor.run { actionError = ChineseLocalization.errorDescription(error) }
            }
        }
    }

    private func toggleSettle(thread: ThreadShell) {
        guard let client = env.client else { return }
        let wasSettled = thread.isSettled
        let tid = thread.id
        Task {
            do {
                if wasSettled {
                    try await client.unsettleThread(threadId: tid)
                } else {
                    try await client.settleThread(threadId: tid)
                    await MainActor.run {
                        presentUndo(UndoableThreadAction(message: "已将“\(thread.title)”标记为结项") {
                            try? await client.unsettleThread(threadId: tid)
                        })
                    }
                }
            } catch {
                await MainActor.run { actionError = ChineseLocalization.errorDescription(error) }
            }
        }
    }

    private func performSnooze(thread: ThreadShell, until: String, label: String) {
        guard let client = env.client else { return }
        let tid = thread.id
        Task {
            do {
                try await client.snoozeThread(threadId: tid, snoozedUntil: until)
                await MainActor.run {
                    presentUndo(UndoableThreadAction(message: "已暂缓（\(label)）") {
                        try? await client.unsnoozeThread(threadId: tid)
                    })
                }
            } catch {
                await MainActor.run { actionError = ChineseLocalization.errorDescription(error) }
            }
        }
    }

    private func wakeThread(_ thread: ThreadShell) {
        guard let client = env.client else { return }
        Task {
            do {
                try await client.unsnoozeThread(threadId: thread.id)
            } catch {
                await MainActor.run { actionError = ChineseLocalization.errorDescription(error) }
            }
        }
    }

    private func regenerateTitle(thread: ThreadShell) {
        guard let client = env.client else { return }
        Task {
            do {
                try await client.regenerateThreadTitle(threadId: thread.id)
            } catch {
                await MainActor.run { actionError = ChineseLocalization.errorDescription(error) }
            }
        }
    }

    private func archive(thread: ThreadShell) {
        guard let client = env.client else { return }
        let tid = thread.id
        Task {
            do {
                try await client.archiveThread(threadId: tid)
                await MainActor.run {
                    presentUndo(UndoableThreadAction(message: "已归档会话") {
                        try? await client.unarchiveThread(threadId: tid)
                    })
                }
            } catch {
                await MainActor.run { actionError = ChineseLocalization.errorDescription(error) }
            }
        }
    }

    private func delete(thread: ThreadShell) {
        guard let client = env.client else { return }
        Task {
            do {
                try await client.deleteThread(threadId: thread.id)
            } catch {
                await MainActor.run { actionError = ChineseLocalization.errorDescription(error) }
            }
        }
    }

    private func triggerRemoteSearch(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let client = env.client else {
            env.threadList.searchResults = []
            env.threadList.isSearching = false
            return
        }
        env.threadList.isSearching = true
        Task {
            let hits = (try? await client.searchThreads(query: trimmed)) ?? []
            await MainActor.run {
                if self.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed {
                    env.threadList.searchResults = hits
                    env.threadList.isSearching = false
                }
            }
        }
    }
}

// MARK: - Snooze Picker Sheet (with Indefinite Snooze #39122)

struct SnoozePickerSheet: View {
    let thread: ThreadShell
    let onSelect: (String, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var customDate: Date = Date().addingTimeInterval(2 * 3600)

    private var presets: [SnoozePresetItem] {
        SnoozePresetItem.defaultPresets()
    }

    var body: some View {
        NavigationStack {
            List {
                Section("快捷暂缓") {
                    ForEach(presets) { preset in
                        Button {
                            onSelect(preset.snoozedUntil, preset.label)
                        } label: {
                            HStack {
                                Label(
                                    preset.label,
                                    systemImage: preset.id == "indefinite" ? "infinity" : "moon.zzz"
                                )
                                .foregroundStyle(T3Color.textPrimary)
                                Spacer()
                                Text(preset.subtitle)
                                    .font(T3Typography.caption)
                                    .foregroundStyle(T3Color.textSecondary)
                            }
                        }
                    }
                }

                Section("自定义唤醒时间") {
                    DatePicker(
                        "唤醒时间",
                        selection: $customDate,
                        in: Date()...,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                    .environment(\.locale, Locale(identifier: "zh_Hans_CN"))

                    Button {
                        let iso = ISO8601Decoder.formatter.string(from: customDate)
                        let f = DateFormatter()
                        f.locale = Locale(identifier: "zh_Hans_CN")
                        f.dateFormat = "MM月dd日 HH:mm"
                        onSelect(iso, f.string(from: customDate))
                    } label: {
                        Text("按所选时间暂缓")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
            }
            .navigationTitle("暂缓会话")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Add Project Sheet

struct AddProjectSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    enum Mode: String, CaseIterable {
        case existingFolder = "现有目录"
        case newRepository = "新建仓库"
    }

    @State private var mode: Mode = .existingFolder
    @State private var folderPath: String = ""
    @State private var projectTitle: String = ""
    @State private var newRepoName: String = ""
    @State private var createIfMissing: Bool = false
    @State private var browserEntries: [FilesystemEntry] = []
    @State private var browserParent: String?
    @State private var isBrowsing: Bool = false
    @State private var isSubmitting: Bool = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("方式", selection: $mode) {
                        ForEach(Mode.allCases, id: \.self) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if mode == .existingFolder {
                    Section("服务器工作区路径") {
                        TextField("例如 /Users/dev/my-app", text: $folderPath)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("项目显示名称", text: $projectTitle)
                        Toggle("路径不存在时自动创建目录", isOn: $createIfMissing)
                    }

                    Section("浏览远程目录") {
                        if let parent = browserParent {
                            Button {
                                Task { await loadDirectory(parent) }
                            } label: {
                                Label("返回上级目录 (\(parent))", systemImage: "arrow.up.left")
                                    .font(T3Typography.footnote)
                            }
                        }
                        if isBrowsing {
                            ProgressView("正在读取目录…")
                        } else {
                            ForEach(browserEntries.filter(\.isDirectory)) { entry in
                                HStack {
                                    Button {
                                        Task { await loadDirectory(entry.path) }
                                    } label: {
                                        HStack {
                                            Image(systemName: entry.isGitRepo ? "externaldrive.badge.checkmark" : "folder")
                                                .foregroundStyle(entry.isGitRepo ? T3Color.success : T3Color.primary)
                                            Text(entry.name)
                                                .foregroundStyle(T3Color.textPrimary)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    Spacer()
                                    Button("选用") {
                                        folderPath = entry.path
                                        if projectTitle.isEmpty { projectTitle = entry.name }
                                    }
                                    .font(T3Typography.caption.weight(.semibold))
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                } else {
                    Section("初始化新 Git 项目") {
                        TextField("新仓库名称（如 demo-service）", text: $newRepoName)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(T3Color.danger)
                            .font(T3Typography.footnote)
                    }
                }
            }
            .navigationTitle("添加项目")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") {
                        Task { await submit() }
                    }
                    .disabled(isSubmitting || !canSubmit)
                }
            }
            .task {
                await loadDirectory(nil)
            }
        }
    }

    private var canSubmit: Bool {
        if mode == .existingFolder {
            return !folderPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !projectTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return !newRepoName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func loadDirectory(_ path: String?) async {
        guard let client = env.client else { return }
        await MainActor.run { isBrowsing = true }
        defer { Task { @MainActor in isBrowsing = false } }
        if let res = try? await client.browseFilesystem(path: path) {
            await MainActor.run {
                if folderPath.isEmpty { folderPath = res.currentPath }
                browserParent = res.parentPath
                browserEntries = res.entries
            }
        }
    }

    private func submit() async {
        guard let client = env.client else { return }
        await MainActor.run {
            isSubmitting = true
            errorMessage = nil
        }
        defer { Task { @MainActor in isSubmitting = false } }
        do {
            if mode == .existingFolder {
                try await client.addExistingProject(
                    title: projectTitle,
                    workspaceRoot: folderPath,
                    createIfMissing: createIfMissing
                )
            } else {
                try await client.createNewRepositoryProject(name: newRepoName)
            }
            await MainActor.run { dismiss() }
        } catch {
            await MainActor.run { errorMessage = ChineseLocalization.errorDescription(error) }
        }
    }
}

// MARK: - Server Switcher Sheet (#31948 Rename saved environments)

struct ServerSwitcherSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var showPairNew: Bool = false
    @State private var renamingProfile: SavedServerProfile?
    @State private var renameText: String = ""

    var body: some View {
        NavigationStack {
            List {
                Section("已保存的服务器环境") {
                    ForEach(env.savedProfiles.sorted(by: { $0.lastUsedAt > $1.lastUsedAt })) { profile in
                        HStack {
                            Button {
                                Task {
                                    await env.switchToProfile(id: profile.id)
                                    await MainActor.run { dismiss() }
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(profile.name)
                                            .font(T3Typography.body.weight(.semibold))
                                            .foregroundStyle(T3Color.textPrimary)
                                        if env.activeProfileID == profile.id {
                                            T3Style.Pill(text: "当前", tint: T3Color.success, emphasized: true)
                                        }
                                    }
                                    Text(profile.serverURL.absoluteString)
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(T3Color.textTertiary)
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)

                            Spacer()

                            Button {
                                renameText = profile.name
                                renamingProfile = profile
                            } label: {
                                Image(systemName: "pencil")
                                    .foregroundStyle(T3Color.textSecondary)
                            }
                            .buttonStyle(.borderless)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                Task { await env.removeProfile(id: profile.id) }
                            } label: {
                                Label("移除", systemImage: "trash")
                            }
                        }
                    }
                }

                Section {
                    Button {
                        showPairNew = true
                    } label: {
                        Label("配对新的 T3 Code 服务器…", systemImage: "qrcode.viewfinder")
                    }
                }
            }
            .navigationTitle("服务器连接")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $showPairNew) {
                ConnectionSetupView(isSheetModal: true)
                    .environment(env)
            }
            .alert("重命名服务器环境",
                   isPresented: Binding(get: { renamingProfile != nil },
                                        set: { if !$0 { renamingProfile = nil } })) {
                TextField("环境名称", text: $renameText)
                Button("取消", role: .cancel) { renamingProfile = nil }
                Button("保存") {
                    if let p = renamingProfile {
                        env.renameProfile(id: p.id, name: renameText)
                    }
                    renamingProfile = nil
                }
            }
        }
    }
}
