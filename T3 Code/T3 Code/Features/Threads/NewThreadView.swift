import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct NewThreadView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var prompt: String = ""
    @State private var selectedProjectId: ProjectID?
    @State private var selectedSelection: ModelSelection?
    @State private var runtimeMode: RuntimeMode = .fullAccess
    @State private var interactionMode: ProviderInteractionMode = .default
    @State private var workspaceMode: WorkspaceLaunchMode = .root
    @State private var availableBranches: [VcsRefItem] = []
    @State private var selectedBaseBranch: String = ""
    @State private var isCreating = false
    @State private var errorMessage: String?

    @State private var attachments: [LocalAttachment] = []
    @State private var fileAttachments: [UploadLocalFile] = []
    @State private var workspaceChips: [WorkspaceContextChip] = []
    @State private var annotatingAttachment: LocalAttachment?
    @State private var showPhotoPickerSheet = false
    @State private var showCameraSheet = false
    @State private var showFileImporter = false
    @State private var showWorkspacePicker = false
    @State private var showModelPicker = false
    @State private var showAddProjectSheet = false
    @State private var dictation = VoiceDictationController()
    @FocusState private var promptFocused: Bool

    @AppStorage("accent") private var accentRaw: String = AppAccent.blue.rawValue

    private let maxChars = 120_000
    private let maxAttachments = 10

    var body: some View {
        NavigationStack {
            ZStack {
                T3Color.surfaceGrouped.ignoresSafeArea()

                VStack(spacing: 0) {
                    headerBar
                        .padding(.horizontal, T3Spacing.lg)
                        .padding(.top, T3Spacing.md)
                        .padding(.bottom, T3Spacing.md)

                    ScrollView {
                        VStack(alignment: .leading, spacing: T3Spacing.lg) {
                            projectAndWorkspaceSection
                            messageSection
                            modelAndModeSection
                            if let errorMessage {
                                Text(errorMessage)
                                    .font(T3Typography.footnote)
                                    .foregroundStyle(T3Color.danger)
                                    .textSelection(.enabled)
                                    .padding(.horizontal, T3Spacing.xs)
                            }
                        }
                        .padding(.horizontal, T3Spacing.lg)
                        .padding(.bottom, T3Spacing.xxxl)
                    }
                    .scrollIndicators(.hidden)
                }
            }
            .navigationBarHidden(true)
            .task {
                await env.refreshServerConfig()
                applyInitialSelections()
                await refreshBranches()
            }
            .onChange(of: env.threadList.projects) { _, _ in
                applyInitialSelections()
                Task { await refreshBranches() }
            }
            .onChange(of: selectedProjectId) { _, _ in
                Task { await refreshBranches() }
            }
            .onChange(of: env.serverConfig?.providers) { _, _ in applyInitialSelections() }
            .onDisappear {
                dictation.stop()
            }
            .sheet(isPresented: $showPhotoPickerSheet) {
                T3PhotoPickerSheet(maxSelectionCount: max(1, maxAttachments - attachments.count)) { picked in
                    for item in picked where attachments.count < maxAttachments {
                        attachments.append(item)
                    }
                }
            }
            .fullScreenCover(isPresented: $showCameraSheet) {
                T3CameraCaptureSheet { captured in
                    if attachments.count < maxAttachments {
                        attachments.append(captured)
                    }
                }
                .ignoresSafeArea()
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.item],
                allowsMultipleSelection: true
            ) { result in
                handleImportedFiles(result)
            }
            .sheet(item: $annotatingAttachment) { item in
                ImageAnnotationEditorView(originalData: item.preview, fileName: item.upload.name) { newData, newUpload in
                    if let idx = attachments.firstIndex(where: { $0.id == item.id }) {
                        attachments[idx] = LocalAttachment(upload: newUpload, preview: newData)
                    }
                }
            }
            .sheet(isPresented: $showWorkspacePicker) {
                if let cwd = selectedProject?.workspaceRoot {
                    WorkspaceContextPickerSheet(cwd: cwd, allowFolders: true) { chip in
                        if !workspaceChips.contains(chip) {
                            workspaceChips.append(chip)
                        }
                    }
                    .environment(env)
                }
            }
            .sheet(isPresented: $showAddProjectSheet) {
                AddProjectSheet()
                    .environment(env)
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: T3Spacing.sm) {
            T3Style.ToolbarChip(action: { dismiss() }) {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(T3Color.textPrimary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("新建任务会话")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(T3Color.textPrimary)
                Text(env.activeServerDisplayName)
                    .font(T3Typography.caption)
                    .foregroundStyle(T3Color.textTertiary)
            }
            Spacer()
            createButton
        }
    }

    private var createButton: some View {
        Button {
            Task { await createThread() }
        } label: {
            Group {
                if isCreating {
                    ProgressView().controlSize(.small).tint(.white)
                } else {
                    Text("启动")
                        .font(.system(size: 14, weight: .semibold))
                }
            }
            .frame(minWidth: 68, minHeight: 36)
            .padding(.horizontal, T3Spacing.md)
            .background(canCreate ? AppAccent.color(for: accentRaw) : T3Color.surfaceMuted)
            .foregroundStyle(canCreate ? .white : T3Color.textTertiary)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!canCreate)
    }

    // MARK: - Project & Workspace Mode (Root vs Worktree + Branch)

    private var projectAndWorkspaceSection: some View {
        VStack(alignment: .leading, spacing: T3Spacing.sm) {
            HStack {
                T3Style.SectionHeader(title: "项目与工作区")
                Spacer()
                Button {
                    showAddProjectSheet = true
                } label: {
                    Label("添加项目", systemImage: "plus")
                        .font(T3Typography.caption.weight(.semibold))
                        .foregroundStyle(AppAccent.color(for: accentRaw))
                }
                .buttonStyle(.plain)
            }

            T3Style.Card(padding: T3Spacing.md) {
                VStack(alignment: .leading, spacing: T3Spacing.md) {
                    if env.threadList.projects.isEmpty {
                        Text("服务器暂无项目，请先点击右上角“添加项目”。")
                            .font(T3Typography.callout)
                            .foregroundStyle(T3Color.textSecondary)
                    } else {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(selectedProject?.title ?? "选择项目")
                                    .font(T3Typography.body.weight(.medium))
                                    .foregroundStyle(T3Color.textPrimary)
                                if let project = selectedProject {
                                    Text(project.workspaceRoot)
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(T3Color.textTertiary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                            }
                            Spacer()
                            Menu {
                                ForEach(env.threadList.projects) { project in
                                    Button {
                                        selectedProjectId = project.id
                                    } label: {
                                        if selectedProjectId == project.id {
                                            Label(project.title, systemImage: "checkmark")
                                        } else {
                                            Text(project.title)
                                        }
                                    }
                                }
                            } label: {
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(T3Color.textSecondary)
                                    .frame(width: 32, height: 32)
                                    .background(T3Color.surfaceMuted, in: Circle())
                            }
                        }

                        Divider().overlay(T3Color.separator)

                        VStack(alignment: .leading, spacing: 6) {
                            Text("检出策略")
                                .font(T3Typography.caption)
                                .foregroundStyle(T3Color.textSecondary)
                            Picker("检出策略", selection: $workspaceMode) {
                                ForEach(WorkspaceLaunchMode.allCases) { mode in
                                    Text(mode.label).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                            Text(workspaceMode.subtitle)
                                .font(T3Typography.caption)
                                .foregroundStyle(T3Color.textTertiary)
                        }

                        if workspaceMode == .worktree && !availableBranches.isEmpty {
                            HStack {
                                Label("基准分支", systemImage: "arrow.triangle.branch")
                                    .font(T3Typography.callout)
                                    .foregroundStyle(T3Color.textSecondary)
                                Spacer()
                                Menu {
                                    ForEach(availableBranches) { ref in
                                        Button {
                                            selectedBaseBranch = ref.name
                                        } label: {
                                            if selectedBaseBranch == ref.name {
                                                Label(ref.name, systemImage: "checkmark")
                                            } else {
                                                Text(ref.name)
                                            }
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(selectedBaseBranch.isEmpty ? "默认分支" : selectedBaseBranch)
                                            .font(.system(.footnote, design: .monospaced).weight(.semibold))
                                        Image(systemName: "chevron.up.chevron.down")
                                            .font(.system(size: 10))
                                    }
                                    .foregroundStyle(T3Color.textPrimary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(T3Color.surfaceMuted, in: Capsule())
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Message & Attachments

    private var messageSection: some View {
        VStack(alignment: .leading, spacing: T3Spacing.sm) {
            T3Style.SectionHeader(title: "任务描述与附件")
            T3Style.Card(padding: T3Spacing.md) {
                VStack(alignment: .leading, spacing: T3Spacing.sm) {
                    if !attachments.isEmpty || !fileAttachments.isEmpty || !workspaceChips.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: T3Spacing.sm) {
                                ForEach(attachments) { attachment in
                                    AttachmentChip(
                                        attachment: attachment,
                                        onTapAnnotate: { annotatingAttachment = attachment },
                                        onRemove: { attachments.removeAll { $0.id == attachment.id } }
                                    )
                                }
                                ForEach(fileAttachments) { file in
                                    HStack(spacing: 6) {
                                        Image(systemName: "doc.fill")
                                            .font(.caption)
                                            .foregroundStyle(T3Color.primary)
                                        Text(file.name)
                                            .font(T3Typography.caption)
                                            .lineLimit(1)
                                        Button {
                                            fileAttachments.removeAll { $0.id == file.id }
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.caption)
                                                .foregroundStyle(T3Color.textTertiary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(T3Color.surfaceMuted, in: Capsule())
                                }
                                ForEach(workspaceChips) { chip in
                                    HStack(spacing: 6) {
                                        Image(systemName: chip.kind == .directory ? "folder.fill" : "at")
                                            .font(.caption)
                                            .foregroundStyle(AppAccent.color(for: accentRaw))
                                        Text(chip.path)
                                            .font(.system(.caption, design: .monospaced))
                                            .lineLimit(1)
                                        Button {
                                            workspaceChips.removeAll { $0.id == chip.id }
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.caption)
                                                .foregroundStyle(T3Color.textTertiary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(AppAccent.color(for: accentRaw).opacity(0.12), in: Capsule())
                                }
                            }
                        }
                    }

                    ZStack(alignment: .topLeading) {
                        if prompt.isEmpty {
                            Text("输入任务说明（点按已添加的图片可涂鸦标注）…")
                                .foregroundStyle(T3Color.textTertiary)
                                .font(T3Typography.body)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                        TextEditor(text: $prompt)
                            .focused($promptFocused)
                            .frame(minHeight: 120, maxHeight: 220)
                            .scrollContentBackground(.hidden)
                            .font(T3Typography.body)
                    }

                    HStack(spacing: T3Spacing.md) {
                        Button {
                            promptFocused = false
                            showPhotoPickerSheet = true
                        } label: {
                            Label("相册", systemImage: "photo")
                                .font(T3Typography.footnote)
                                .foregroundStyle(T3Color.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .disabled(attachments.count >= maxAttachments)

                        if T3CameraCaptureSheet.isCameraAvailable {
                            Button {
                                promptFocused = false
                                showCameraSheet = true
                            } label: {
                                Label("拍照", systemImage: "camera")
                                    .font(T3Typography.footnote)
                                    .foregroundStyle(T3Color.textSecondary)
                            }
                            .buttonStyle(.plain)
                            .disabled(attachments.count >= maxAttachments)
                        }

                        Button {
                            showFileImporter = true
                        } label: {
                            Label("文件", systemImage: "paperclip")
                                .font(T3Typography.footnote)
                                .foregroundStyle(T3Color.textSecondary)
                        }
                        .buttonStyle(.plain)

                        if selectedProject != nil {
                            Button {
                                showWorkspacePicker = true
                            } label: {
                                Label("引用目录/文件", systemImage: "folder.badge.plus")
                                    .font(T3Typography.footnote)
                                    .foregroundStyle(T3Color.textSecondary)
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            let prefix = prompt
                            dictation.toggle { transcript in
                                prompt = prefix.isEmpty ? transcript : "\(prefix) \(transcript)"
                            }
                        } label: {
                            Image(systemName: dictation.isRecording ? "waveform.circle.fill" : "mic")
                                .font(.system(size: 16))
                                .foregroundStyle(dictation.isRecording ? T3Color.danger : T3Color.textSecondary)
                        }
                        .buttonStyle(.plain)

                        Spacer()
                        Text("\(prompt.count)")
                            .font(T3Typography.caption)
                            .foregroundStyle(prompt.count > maxChars ? T3Color.danger : T3Color.textTertiary)
                            .monospacedDigit()
                    }
                }
            }
        }
    }

    // MARK: - Model & Mode

    private var modelAndModeSection: some View {
        VStack(alignment: .leading, spacing: T3Spacing.sm) {
            T3Style.SectionHeader(title: "模型与权限")
            T3Style.Card(padding: T3Spacing.md) {
                VStack(alignment: .leading, spacing: T3Spacing.md) {
                    if usableProviders.isEmpty {
                        Text(providerEmptyMessage)
                            .font(T3Typography.callout)
                            .foregroundStyle(T3Color.textSecondary)
                    } else {
                        Button {
                            showModelPicker = true
                        } label: {
                            HStack {
                                Text("模型与思考参数")
                                    .font(T3Typography.body)
                                    .foregroundStyle(T3Color.textPrimary)
                                Spacer()
                                HStack(spacing: T3Spacing.xs) {
                                    if let driver = selectedProvider?.driver {
                                        ProviderIcon(driver: driver, size: 12)
                                    }
                                    Text(newThreadModelSummary)
                                        .font(T3Typography.callout)
                                        .foregroundStyle(T3Color.textPrimary)
                                        .lineLimit(1)
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(T3Color.textTertiary)
                                }
                                .padding(.horizontal, T3Spacing.md)
                                .padding(.vertical, 6)
                                .background(T3Color.surfaceMuted, in: Capsule())
                            }
                        }
                        .buttonStyle(.plain)
                        .sheet(isPresented: $showModelPicker) {
                            ModelPickerSheet(
                                providers: env.serverConfig?.providers ?? [],
                                currentSelection: selectedSelection,
                                accentColor: AppAccent.color(for: accentRaw),
                                currentInteractionMode: interactionMode,
                                currentRuntimeMode: runtimeMode,
                                onUpdateInteractionMode: { interactionMode = $0 },
                                onUpdateRuntimeMode: { runtimeMode = $0 },
                                onSelectSelection: { _, sel in selectedSelection = sel },
                                onSelect: { provider, slug in
                                    selectedSelection = ModelSelection(
                                        instanceId: provider.instanceId,
                                        model: slug,
                                        options: selectedSelection?.options
                                    )
                                }
                            )
                        }
                    }

                    Divider().overlay(T3Color.separator)

                    Picker("会话模式", selection: $interactionMode) {
                        ForEach(ProviderInteractionMode.allCases) { mode in
                            Text(mode.shortLabel).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("权限", selection: $runtimeMode) {
                        ForEach(RuntimeMode.allCases) { mode in
                            Text(mode.shortLabel).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }
        }
    }

    // MARK: - Helpers

    private var usableProviders: [ServerProvider] {
        (env.serverConfig?.providers ?? [])
            .filter(\.isUsable)
            .sorted { $0.label < $1.label }
    }

    private var selectedProject: ProjectShell? {
        guard let selectedProjectId else { return env.threadList.projects.first }
        return env.threadList.project(id: selectedProjectId)
    }

    private var selectedProvider: ServerProvider? {
        guard let inst = selectedSelection?.instanceId else { return usableProviders.first }
        return usableProviders.first { $0.instanceId == inst } ?? usableProviders.first
    }

    private var newThreadModelSummary: String {
        guard let sel = selectedSelection, let prov = selectedProvider else { return "选择模型" }
        return "\(prov.modelLabel(sel.model)) · \(prov.brandDisplayName)"
    }

    private var providerEmptyMessage: String {
        if let error = env.serverConfigError { return error }
        return env.serverConfig == nil ? "正在加载服务商…" : "没有已安装并完成认证的可用服务商。"
    }

    private var canCreate: Bool {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return !isCreating
            && selectedProject != nil
            && selectedSelection != nil
            && (!trimmed.isEmpty || !attachments.isEmpty || !fileAttachments.isEmpty || !workspaceChips.isEmpty)
            && prompt.count <= maxChars
    }

    private func applyInitialSelections() {
        if let seedPrompt = env.initialNewThreadDraftPrompt {
            if prompt.isEmpty { prompt = seedPrompt }
            env.initialNewThreadDraftPrompt = nil
        }
        if let seedProject = env.initialNewThreadProjectId {
            selectedProjectId = seedProject
            env.initialNewThreadProjectId = nil
        } else if selectedProjectId == nil {
            selectedProjectId = env.threadList.projects.first?.id
        }
        if let proj = selectedProject, let defMode = proj.defaultThreadEnvMode {
            workspaceMode = (defMode == "worktree") ? .worktree : .root
        }
        if selectedSelection == nil {
            if let defSel = selectedProject?.defaultModelSelection {
                selectedSelection = defSel
            } else if let firstProv = usableProviders.first {
                selectedSelection = ModelSelection(instanceId: firstProv.instanceId, model: firstProv.defaultModel)
            }
        }
    }

    private func refreshBranches() async {
        guard let client = env.client, let cwd = selectedProject?.workspaceRoot else { return }
        if let refs = try? await client.listVcsRefs(cwd: cwd, limit: 80) {
            await MainActor.run {
                availableBranches = refs
                if selectedBaseBranch.isEmpty {
                    selectedBaseBranch = refs.first(where: \.isDefault)?.name
                        ?? refs.first(where: \.isCurrent)?.name
                        ?? refs.first?.name
                        ?? ""
                }
            }
        }
    }

    private func handleImportedFiles(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result else { return }
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url), !data.isEmpty, data.count <= 50 * 1024 * 1024 else { continue }
            let ext = url.pathExtension
            let mime = UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
            fileAttachments.append(UploadLocalFile(name: url.lastPathComponent, mimeType: mime, data: data))
        }
    }

    private func createThread() async {
        guard let client = env.client,
              let project = selectedProject,
              let selection = selectedSelection else { return }

        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let uploads = attachments.map(\.upload)
        let files = fileAttachments
        let chips = workspaceChips

        await MainActor.run {
            isCreating = true
            errorMessage = nil
        }
        defer { Task { @MainActor in isCreating = false } }

        do {
            let newThreadId = try await client.createThreadAndStart(
                project: project,
                text: text,
                attachments: uploads,
                fileAttachments: files,
                workspaceContext: chips,
                workspaceMode: workspaceMode,
                baseBranch: workspaceMode == .worktree ? selectedBaseBranch : nil,
                modelSelection: selection,
                runtimeMode: runtimeMode,
                interactionMode: interactionMode
            )
            await MainActor.run {
                attachments = []
                fileAttachments = []
                workspaceChips = []
                dismiss()
                Task {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    await MainActor.run {
                        env.navigateToThreadID(newThreadId)
                    }
                }
            }
        } catch {
            await MainActor.run { errorMessage = ChineseLocalization.errorDescription(error) }
        }
    }
}
