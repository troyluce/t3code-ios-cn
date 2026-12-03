import CoreGraphics
import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ComposerView: View {
    @Environment(AppEnvironment.self) private var env
    @Bindable var store: ThreadStore
    var workspaceCwd: String? = nil

    @State private var draft: String = ""
    @State private var attachments: [LocalAttachment] = []
    @State private var fileAttachments: [UploadLocalFile] = []
    @State private var workspaceChips: [WorkspaceContextChip] = []
    @State private var freshContextNextSend: Bool = false
    @State private var annotatingAttachment: LocalAttachment?
    @State private var showPhotoPickerSheet = false
    @State private var showCameraSheet = false
    @State private var showFileImporter = false
    @State private var showWorkspacePicker = false
    @State private var showModelPicker = false
    @State private var showQueueSheet = false
    @State private var dictation = VoiceDictationController()
    @FocusState private var focused: Bool

    @AppStorage("composerSize") private var composerSizeRaw: String = ComposerSize.comfortable.rawValue
    @AppStorage("defaultFollowUpBehavior") private var followUpRaw: String = FollowUpBehavior.steer.rawValue
    @AppStorage("accent") private var accentRaw: String = AppAccent.blue.rawValue

    private let maxChars = 120_000
    private let maxAttachments = 10

    var body: some View {
        VStack(spacing: T3Spacing.xs) {
            if !store.queuedRuns.isEmpty {
                queuedRunsStrip
            }

            if showSlashCommandBar {
                slashCommandSuggestions
            }

            if !attachments.isEmpty || !fileAttachments.isEmpty || !workspaceChips.isEmpty || freshContextNextSend {
                attachmentRow
            }

            VStack(alignment: .leading, spacing: T3Spacing.sm) {
                textField
                controlRow
            }
            .padding(.horizontal, T3Spacing.md)
            .padding(.top, T3Spacing.sm + 2)
            .padding(.bottom, T3Spacing.sm)
            .background(T3Color.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: T3Radius.xl, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: T3Radius.xl, style: .continuous)
                    .stroke(focused ? accentColor.opacity(0.55) : T3Color.separator,
                            lineWidth: focused ? 1 : 0.5)
            )
        }
        .padding(.horizontal, T3Spacing.lg)
        .padding(.top, T3Spacing.xs)
        .padding(.bottom, T3Spacing.sm)
        .background(T3Color.surfaceGrouped)
        .onDisappear {
            dictation.stop()
        }
        .sheet(isPresented: $showPhotoPickerSheet) {
            T3PhotoPickerSheet(maxSelectionCount: max(1, maxAttachments - attachments.count)) { picked in
                appendPickedAttachments(picked)
            }
        }
        .fullScreenCover(isPresented: $showCameraSheet) {
            T3CameraCaptureSheet { captured in
                appendPickedAttachments([captured])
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
            if let cwd = workspaceCwd {
                WorkspaceContextPickerSheet(cwd: cwd, allowFolders: true) { chip in
                    if !workspaceChips.contains(chip) {
                        workspaceChips.append(chip)
                    }
                }
                .environment(env)
            }
        }
        .sheet(isPresented: $showQueueSheet) {
            QueuedMessagesSheet(store: store)
                .presentationDetents([.medium, .large])
        }
    }

    // MARK: - Queued Messages Strip & Slash Popover

    private var queuedRunsStrip: some View {
        Button {
            showQueueSheet = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "text.append")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accentColor)
                Text("已有 \(store.queuedRuns.count) 条消息在排队等待")
                    .font(T3Typography.caption.weight(.semibold))
                    .foregroundStyle(T3Color.textPrimary)
                Spacer()
                Text("管理队列")
                    .font(T3Typography.caption)
                    .foregroundStyle(accentColor)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(T3Color.textTertiary)
            }
            .padding(.horizontal, T3Spacing.md)
            .padding(.vertical, 7)
            .background(T3Color.surfaceElevated, in: Capsule())
            .overlay(Capsule().stroke(T3Color.separator, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    private var showSlashCommandBar: Bool {
        let trimmed = draft.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("/") && !trimmed.contains(" ")
    }

    private var slashCommandSuggestions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                slashChip(cmd: "/plan", label: "切换规划模式") {
                    draft = ""
                    Task { await store.setInteractionMode(.plan) }
                }
                slashChip(cmd: "/default", label: "切换执行模式") {
                    draft = ""
                    Task { await store.setInteractionMode(.default) }
                }
                slashChip(cmd: "/clear", label: "新开干净上下文") {
                    draft = ""
                    freshContextNextSend = true
                }
                if workspaceCwd != nil {
                    slashChip(cmd: "@文件/目录", label: "引用工作区") {
                        draft = ""
                        showWorkspacePicker = true
                    }
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private func slashChip(cmd: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(cmd)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(accentColor)
                Text(label)
                    .font(T3Typography.caption)
                    .foregroundStyle(T3Color.textSecondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(T3Color.surfaceElevated, in: Capsule())
            .overlay(Capsule().stroke(T3Color.separator, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Text field

    private var textField: some View {
        ZStack(alignment: .topLeading) {
            if draft.isEmpty {
                Text("输入指令，用 / 查看命令，点 + 附加图片涂鸦、文件或目录…")
                    .foregroundStyle(T3Color.textTertiary)
                    .font(T3Typography.callout)
                    .padding(.top, 8)
                    .padding(.leading, 5)
                    .allowsHitTesting(false)
            }
            TextEditor(text: $draft)
                .focused($focused)
                .frame(height: editorHeight)
                .scrollContentBackground(.hidden)
                .font(T3Typography.callout)
                .foregroundStyle(T3Color.textPrimary)
                .tint(accentColor)
        }
    }

    // MARK: - Bottom control row

    private var controlRow: some View {
        HStack(spacing: T3Spacing.xs + 2) {
            plusAttachmentMenu

            Button {
                focused = false
                showPhotoPickerSheet = true
            } label: {
                Image(systemName: "photo")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(T3Color.textPrimary)
                    .frame(width: 32, height: 32)
                    .background(T3Color.surfaceMuted)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(attachments.count >= maxAttachments)
            .accessibilityLabel("选择相册照片")

            modelChip

            if let mode = store.detail?.interactionMode, mode == .plan {
                T3Style.Pill(text: "规划", systemImage: "map", tint: accentColor, emphasized: true)
            }

            Spacer(minLength: 0)

            Button {
                let prefix = draft
                dictation.toggle { spoken in
                    draft = prefix.isEmpty ? spoken : "\(prefix) \(spoken)"
                }
            } label: {
                Image(systemName: dictation.isRecording ? "waveform.circle.fill" : "mic")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(dictation.isRecording ? T3Color.danger : T3Color.textSecondary)
                    .frame(width: 32, height: 32)
                    .background(T3Color.surfaceMuted.opacity(0.6))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("语音听写")

            sendAndStopControls
        }
    }

    private var plusAttachmentMenu: some View {
        Menu {
            Button {
                focused = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    showPhotoPickerSheet = true
                }
            } label: {
                Label("从相册选择照片（支持涂鸦）", systemImage: "photo.on.rectangle")
            }
            .disabled(attachments.count >= maxAttachments)

            if T3CameraCaptureSheet.isCameraAvailable {
                Button {
                    focused = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                        showCameraSheet = true
                    }
                } label: {
                    Label("相机拍照", systemImage: "camera")
                }
                .disabled(attachments.count >= maxAttachments)
            }

            if UIPasteboard.general.hasImages {
                Button {
                    pasteClipboardImages()
                } label: {
                    Label("粘贴剪贴板图片", systemImage: "doc.on.clipboard")
                }
                .disabled(attachments.count >= maxAttachments)
            }

            Button {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    showFileImporter = true
                }
            } label: {
                Label("选择本地文件", systemImage: "doc.badge.plus")
            }

            if workspaceCwd != nil {
                Button {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                        showWorkspacePicker = true
                    }
                } label: {
                    Label("附加工作区文件或文件夹", systemImage: "folder.badge.plus")
                }
            }

            Divider()

            Button {
                freshContextNextSend.toggle()
            } label: {
                Label(
                    freshContextNextSend ? "取消清空上下文" : "下一条消息开启全新上下文 (/clear)",
                    systemImage: "sparkles"
                )
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(T3Color.textPrimary)
                .frame(width: 32, height: 32)
                .background(T3Color.surfaceMuted)
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("添加附件或上下文")
    }

    @ViewBuilder
    private var sendAndStopControls: some View {
        if isTurnRunning {
            if canSend {
                Menu {
                    ForEach(FollowUpBehavior.allCases) { behavior in
                        Button {
                            send(followUpOverride: behavior)
                        } label: {
                            Label(behavior.label, systemImage: iconForFollowUp(behavior))
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(accentColor)
                } primaryAction: {
                    let preferred = FollowUpBehavior(rawValue: followUpRaw) ?? .steer
                    send(followUpOverride: preferred)
                }
            }

            Button {
                Task { await store.interruptTurn() }
            } label: {
                Image(systemName: "stop.fill")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 32, height: 32)
                    .foregroundStyle(.white)
                    .background(T3Color.danger, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("停止当前任务")
        } else {
            Button {
                send(followUpOverride: nil)
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 15, weight: .bold))
                    .frame(width: 34, height: 34)
                    .foregroundStyle(canSend ? .white : T3Color.textTertiary)
                    .background(canSend ? accentColor : T3Color.surfaceMuted, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .accessibilityLabel("发送消息")
        }
    }

    private func iconForFollowUp(_ behavior: FollowUpBehavior) -> String {
        switch behavior {
        case .steer: "arrow.turn.up.right"
        case .queue: "text.append"
        case .restart: "arrow.clockwise"
        }
    }

    private var isTurnRunning: Bool {
        store.isTurnRunning
    }

    private var modelChip: some View {
        Button { showModelPicker = true } label: {
            HStack(spacing: 5) {
                if let driver = currentProviderDriver {
                    ProviderIcon(driver: driver, size: 12)
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accentColor)
                }
                Text(modelName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(T3Color.textPrimary)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(T3Color.textTertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(T3Color.surfaceMuted, in: Capsule())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showModelPicker) {
            ModelPickerSheet(
                providers: env.serverConfig?.providers ?? [],
                currentSelection: store.detail?.modelSelection,
                accentColor: accentColor,
                currentInteractionMode: store.detail?.interactionMode,
                currentRuntimeMode: store.detail?.runtimeMode,
                onUpdateInteractionMode: { mode in
                    Task { await store.setInteractionMode(mode) }
                },
                onUpdateRuntimeMode: { mode in
                    Task { await store.setRuntimeMode(mode) }
                },
                onSelectSelection: { _, sel in
                    Task { await store.updateModelSelection(sel) }
                },
                onSelect: { provider, slug in
                    let sel = ModelSelection(
                        instanceId: provider.instanceId,
                        model: slug,
                        options: store.detail?.modelSelection.options
                    )
                    Task { await store.updateModelSelection(sel) }
                }
            )
        }
    }

    private var currentProviderDriver: String? {
        guard let selection = store.detail?.modelSelection else { return nil }
        return env.serverConfig?.providers
            .first { $0.instanceId == selection.instanceId }?
            .driver
    }

    // MARK: - Attachments Row

    private var attachmentRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: T3Spacing.sm) {
                if freshContextNextSend {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.caption2)
                        Text("全新上下文")
                            .font(T3Typography.caption.weight(.semibold))
                        Button {
                            freshContextNextSend = false
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                        }
                        .buttonStyle(.plain)
                    }
                    .foregroundStyle(T3Color.warning)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(T3Color.warning.opacity(0.14), in: Capsule())
                }

                ForEach(attachments) { attachment in
                    AttachmentChip(
                        attachment: attachment,
                        onTapAnnotate: { annotatingAttachment = attachment },
                        onRemove: { attachments.removeAll { $0.id == attachment.id } }
                    )
                }

                ForEach(fileAttachments) { file in
                    HStack(spacing: 5) {
                        Image(systemName: "doc.fill")
                            .font(.caption)
                            .foregroundStyle(accentColor)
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
                    .padding(.vertical, 5)
                    .background(T3Color.surfaceElevated, in: Capsule())
                    .overlay(Capsule().stroke(T3Color.separator, lineWidth: 0.5))
                }

                ForEach(workspaceChips) { chip in
                    HStack(spacing: 5) {
                        Image(systemName: chip.kind == .directory ? "folder.fill" : "at")
                            .font(.caption)
                            .foregroundStyle(accentColor)
                        Text(chip.displayName)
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
                    .padding(.vertical, 5)
                    .background(accentColor.opacity(0.12), in: Capsule())
                }
            }
            .padding(.horizontal, 4)
        }
    }

    // MARK: - Helpers

    private var modelName: String {
        guard let detail = store.detail else { return "模型" }
        return env.serverConfig?.modelDisplayLabel(selection: detail.modelSelection)
            ?? detail.modelSelection.model
    }

    private var editorHeight: CGFloat {
        let lines = max(1, draft.components(separatedBy: .newlines).count)
        let textExtra = min(4, draft.count / 42)
        let visibleLines = min(composerSize.maxLines, max(2, lines + textExtra))
        return CGFloat(visibleLines) * 21 + 8
    }

    private var composerSize: ComposerSize {
        ComposerSize(rawValue: composerSizeRaw) ?? .comfortable
    }

    private var accentColor: Color {
        AppAccent.color(for: accentRaw)
    }

    private var canSend: Bool {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return (!text.isEmpty || !attachments.isEmpty || !fileAttachments.isEmpty || !workspaceChips.isEmpty)
            && text.count <= maxChars
            && !store.isSending
    }

    private func send(followUpOverride: FollowUpBehavior?) {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let uploads = attachments.map(\.upload)
        let files = fileAttachments
        let chips = workspaceChips
        let useFresh = freshContextNextSend
        draft = ""
        attachments = []
        fileAttachments = []
        workspaceChips = []
        freshContextNextSend = false

        Task {
            await store.sendMessage(
                text: text,
                attachments: uploads,
                fileAttachments: files,
                workspaceContext: chips,
                followUpMode: followUpOverride,
                freshContext: useFresh,
                fallbackModelSelection: nil
            )
        }
    }

    private func appendPickedAttachments(_ picked: [LocalAttachment]) {
        for item in picked where attachments.count < maxAttachments {
            attachments.append(item)
        }
    }

    private func pasteClipboardImages() {
        for img in UIPasteboard.general.images ?? [] {
            guard attachments.count < maxAttachments else { break }
            if let jpeg = img.jpegData(compressionQuality: 0.86),
               let normalized = LocalAttachment.makeNormalized(from: jpeg, suggestedMIME: "image/jpeg") {
                attachments.append(normalized)
            }
        }
    }

    private func handleImportedFiles(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result else { return }
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url), !data.isEmpty, data.count <= 50 * 1024 * 1024 else { continue }
            let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            fileAttachments.append(UploadLocalFile(name: url.lastPathComponent, mimeType: mime, data: data))
        }
    }
}

struct LocalAttachment: Identifiable, Equatable {
    let id = UUID()
    let upload: UploadImage
    let preview: Data

    static func == (lhs: LocalAttachment, rhs: LocalAttachment) -> Bool {
        lhs.id == rhs.id && lhs.preview == rhs.preview
    }

    /// Ensures picked iPhone photos (including `image/heic` and oversized photos) conform to server supported MIME types (`image/jpeg`, `image/png`, `image/gif`, `image/webp`) and <= 9.5 MB cap.
    nonisolated static func makeNormalized(from rawData: Data, suggestedMIME: String?) -> LocalAttachment? {
        let maxBytes = 9_500_000
        let supported: Set<String> = ["image/jpeg", "image/png", "image/gif", "image/webp"]
        let lowerMIME = (suggestedMIME ?? "").lowercased()

        if supported.contains(lowerMIME), rawData.count <= maxBytes, !rawData.isEmpty {
            let ext: String
            switch lowerMIME {
            case "image/png": ext = "png"
            case "image/gif": ext = "gif"
            case "image/webp": ext = "webp"
            default: ext = "jpg"
            }
            let name = "image-\(UUID().uuidString.prefix(6)).\(ext)"
            let dataUrl = "data:\(lowerMIME);base64,\(rawData.base64EncodedString())"
            let upload = UploadImage(name: name, mimeType: lowerMIME, sizeBytes: rawData.count, dataURL: dataUrl)
            return LocalAttachment(upload: upload, preview: rawData)
        }

        guard var uiImage = UIImage(data: rawData) else { return nil }
        let maxDimension: CGFloat = 2400
        let biggest = max(uiImage.size.width, uiImage.size.height)
        if biggest > maxDimension {
            let ratio = maxDimension / biggest
            let newSize = CGSize(width: floor(uiImage.size.width * ratio), height: floor(uiImage.size.height * ratio))
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1.0
            uiImage = UIGraphicsImageRenderer(size: newSize, format: format).image { _ in
                uiImage.draw(in: CGRect(origin: .zero, size: newSize))
            }
        }

        var quality: CGFloat = 0.86
        var jpegData = uiImage.jpegData(compressionQuality: quality)
        while let current = jpegData, current.count > maxBytes, quality > 0.4 {
            quality -= 0.15
            jpegData = uiImage.jpegData(compressionQuality: quality)
        }
        guard let finalData = jpegData, !finalData.isEmpty, finalData.count <= 10 * 1024 * 1024 else {
            return nil
        }
        let name = "image-\(UUID().uuidString.prefix(6)).jpg"
        let dataUrl = "data:image/jpeg;base64,\(finalData.base64EncodedString())"
        let upload = UploadImage(name: name, mimeType: "image/jpeg", sizeBytes: finalData.count, dataURL: dataUrl)
        return LocalAttachment(upload: upload, preview: finalData)
    }
}

struct AttachmentChip: View {
    let attachment: LocalAttachment
    var onTapAnnotate: (() -> Void)? = nil
    let onRemove: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button {
                onTapAnnotate?()
            } label: {
                ZStack(alignment: .bottomTrailing) {
                    if let image = UIImage(data: attachment.preview) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: T3Radius.sm, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: T3Radius.sm)
                            .fill(T3Color.surfaceMuted)
                            .frame(width: 56, height: 56)
                    }
                    if onTapAnnotate != nil {
                        Image(systemName: "pencil.tip.crop.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(.white, .black.opacity(0.65))
                            .padding(2)
                    }
                }
            }
            .buttonStyle(.plain)

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.white, .black.opacity(0.6))
            }
            .offset(x: 6, y: -6)
        }
    }
}

// MARK: - Queued Messages Manager Sheet

struct QueuedMessagesSheet: View {
    @Bindable var store: ThreadStore
    @Environment(\.dismiss) private var dismiss
    @State private var editingRun: QueuedRunItem?
    @State private var editDraft: String = ""

    var body: some View {
        NavigationStack {
            List {
                if store.queuedRuns.isEmpty {
                    Text("当前没有排队中的消息")
                        .foregroundStyle(T3Color.textSecondary)
                } else {
                    ForEach(store.queuedRuns) { item in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(item.text)
                                .font(T3Typography.body)
                                .foregroundStyle(T3Color.textPrimary)
                            HStack(spacing: T3Spacing.sm) {
                                Button {
                                    Task { await store.promoteQueuedRunToSteer(item.id) }
                                } label: {
                                    Label("立即引导", systemImage: "bolt.fill")
                                        .font(T3Typography.caption.weight(.semibold))
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)

                                Button {
                                    editDraft = item.text
                                    editingRun = item
                                } label: {
                                    Label("编辑", systemImage: "pencil")
                                        .font(T3Typography.caption)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Spacer()

                                Button(role: .destructive) {
                                    Task { await store.cancelQueuedRun(item.id) }
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("待发消息队列")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .alert("编辑排队消息",
                   isPresented: Binding(get: { editingRun != nil },
                                        set: { if !$0 { editingRun = nil } })) {
                TextField("消息内容", text: $editDraft)
                Button("取消", role: .cancel) { editingRun = nil }
                Button("保存") {
                    if let target = editingRun {
                        Task { await store.editQueuedRun(target.id, newText: editDraft) }
                    }
                    editingRun = nil
                }
            }
        }
    }
}
