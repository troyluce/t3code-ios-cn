import Foundation
import SwiftUI
import UIKit

// MARK: - Workspace Files Inspector & File Viewer (#30027 Markdown preview, #33827 Save locally)

struct ThreadFilesView: View {
    let threadId: ThreadID
    let cwd: String
    var initialFilePath: String? = nil
    var initialLine: Int? = nil

    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    enum SearchMode: String, CaseIterable {
        case fileName = "按文件名"
        case contents = "全文检索"
    }

    @State private var currentDir: String = ""
    @State private var query: String = ""
    @State private var searchMode: SearchMode = .fileName
    @State private var entries: [WorkspaceEntry] = []
    @State private var contentMatches: [WorkspaceContentMatch] = []
    @State private var selectedFile: SelectedFileTarget?
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?

    struct SelectedFileTarget: Identifiable, Hashable {
        let path: String
        let line: Int?
        var id: String { "\(path):\(line ?? 0)" }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !query.isEmpty {
                    Picker("搜索模式", selection: $searchMode) {
                        ForEach(SearchMode.allCases, id: \.self) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, T3Spacing.lg)
                    .padding(.vertical, T3Spacing.xs)
                } else if !currentDir.isEmpty {
                    HStack(spacing: T3Spacing.sm) {
                        Button {
                            let parts = currentDir.split(separator: "/").dropLast()
                            currentDir = parts.joined(separator: "/")
                            Task { await reload() }
                        } label: {
                            Label("上级", systemImage: "chevron.left")
                                .font(T3Typography.footnote.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Text(currentDir)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(T3Color.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                        Spacer()
                    }
                    .padding(.horizontal, T3Spacing.lg)
                    .padding(.vertical, T3Spacing.xs)
                }

                Group {
                    if isLoading {
                        ProgressView("正在读取工作区文件…")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let errorMessage {
                        Text(errorMessage)
                            .font(T3Typography.footnote)
                            .foregroundStyle(T3Color.danger)
                            .padding(T3Spacing.xl)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if !query.isEmpty && searchMode == .contents {
                        List(contentMatches) { match in
                            Button {
                                selectedFile = SelectedFileTarget(path: match.path, line: match.lineNumber)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(match.path)
                                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                                            .foregroundStyle(T3Color.primary)
                                            .lineLimit(1)
                                        Spacer()
                                        Text("行 \(match.lineNumber)")
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(T3Color.textTertiary)
                                    }
                                    Text(match.lineContent.trimmingCharacters(in: .whitespaces))
                                        .font(.system(.footnote, design: .monospaced))
                                        .foregroundStyle(T3Color.textPrimary)
                                        .lineLimit(2)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                        .listStyle(.plain)
                    } else {
                        List(entries) { entry in
                            Button {
                                if entry.kind == .directory {
                                    currentDir = entry.path
                                    Task { await reload() }
                                } else {
                                    selectedFile = SelectedFileTarget(path: entry.path, line: nil)
                                }
                            } label: {
                                HStack(spacing: T3Spacing.sm) {
                                    Image(systemName: entry.kind == .directory ? "folder.fill" : iconForEntry(entry))
                                        .foregroundStyle(entry.kind == .directory ? T3Color.primary : T3Color.textSecondary)
                                        .frame(width: 22)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.name)
                                            .font(T3Typography.body)
                                            .foregroundStyle(entry.ignored ? T3Color.textTertiary : T3Color.textPrimary)
                                            .lineLimit(1)
                                        if !query.isEmpty {
                                            Text(entry.path)
                                                .font(.system(.caption2, design: .monospaced))
                                                .foregroundStyle(T3Color.textTertiary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    if entry.kind == .directory {
                                        Image(systemName: "chevron.right")
                                            .font(.caption)
                                            .foregroundStyle(T3Color.textTertiary)
                                    }
                                }
                            }
                        }
                        .listStyle(.plain)
                    }
                }
            }
            .background(T3Color.surfaceGrouped)
            .searchable(text: $query, prompt: "搜索工作区文件名或代码内容…")
            .navigationTitle("工作区文件")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $selectedFile) { target in
                WorkspaceFileDetailView(
                    threadId: threadId,
                    cwd: cwd,
                    relativePath: target.path,
                    targetLine: target.line
                )
                .environment(env)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                if let initialFilePath, !initialFilePath.isEmpty {
                    selectedFile = SelectedFileTarget(path: initialFilePath, line: initialLine)
                }
                await reload()
            }
            .onChange(of: query) { _, _ in
                Task { await reload() }
            }
            .onChange(of: searchMode) { _, _ in
                Task { await reload() }
            }
        }
    }

    private func iconForEntry(_ entry: WorkspaceEntry) -> String {
        entry.systemIconName
    }

    private func reload() async {
        guard let client = env.client else { return }
        await MainActor.run {
            isLoading = true
            errorMessage = nil
        }
        defer { Task { @MainActor in isLoading = false } }
        do {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                let list = try await client.listProjectEntries(
                    cwd: cwd,
                    directoryPath: currentDir.isEmpty ? nil : currentDir
                )
                await MainActor.run { entries = list }
            } else if searchMode == .fileName {
                let list = try await client.searchProjectEntries(cwd: cwd, query: trimmed)
                await MainActor.run { entries = list }
            } else {
                let matches = try await client.searchProjectContents(cwd: cwd, query: trimmed)
                await MainActor.run { contentMatches = matches }
            }
        } catch {
            await MainActor.run { errorMessage = ChineseLocalization.errorDescription(error) }
        }
    }
}

struct WorkspaceFileDetailView: View {
    let threadId: ThreadID?
    let cwd: String
    let relativePath: String
    var targetLine: Int? = nil

    @Environment(AppEnvironment.self) private var env: AppEnvironment?
    @Environment(\.colorScheme) private var colorScheme
    @State private var document: WorkspaceFileDocument?
    @State private var rawBytes: Data?
    @State private var loadedImage: UIImage?
    @State private var mediaURL: URL?
    @State private var localExportURL: URL?
    @State private var webNav = T3WebNavigationController()
    @State private var showRenderedPreview: Bool = true
    @State private var showFullScreenImage: Bool = false
    @State private var showFullBrowserSheet: Bool = false
    @State private var isLoading: Bool = true
    @State private var errorMessage: String?
    @State private var didCopy: Bool = false

    private var entryMeta: WorkspaceEntry {
        WorkspaceEntry(path: relativePath, kind: .file, ignored: false)
    }

    var body: some View {
        VStack(spacing: 0) {
            if entryMeta.supportsRenderedToggle && document != nil {
                Picker("视图", selection: $showRenderedPreview) {
                    Text("渲染预览").tag(true)
                    Text("源码行号").tag(false)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, T3Spacing.lg)
                .padding(.vertical, T3Spacing.sm)
            }

            if isLoading {
                ProgressView("正在读取文件…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                VStack(spacing: T3Spacing.md) {
                    Image(systemName: "doc.badge.exclamationmark")
                        .font(.system(size: 34))
                        .foregroundStyle(T3Color.warning)
                    Text(errorMessage)
                        .font(T3Typography.footnote)
                        .foregroundStyle(T3Color.danger)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, T3Spacing.xl)
                    Button("重试读取") {
                        Task { await loadFile() }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                previewContent
            }
        }
        .background(T3Color.surfaceGrouped)
        .navigationTitle(entryMeta.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if entryMeta.isHTML && showRenderedPreview, mediaURL != nil {
                    Button {
                        webNav.reload()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("刷新网页")

                    Button {
                        showFullBrowserSheet = true
                    } label: {
                        Image(systemName: "safari")
                    }
                    .accessibilityLabel("全屏浏览器打开")
                }

                if let doc = document {
                    Button {
                        UIPasteboard.general.string = doc.contents
                        didCopy = true
                        Task {
                            try? await Task.sleep(nanoseconds: 1_500_000_000)
                            await MainActor.run { didCopy = false }
                        }
                    } label: {
                        Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                    }
                }

                if let localExportURL {
                    ShareLink(item: localExportURL) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("保存到本地或分享")
                }
            }
        }
        .task(id: relativePath) {
            await loadFile()
        }
        .sheet(isPresented: $showFullScreenImage) {
            T3FullScreenImageViewer(
                image: loadedImage,
                svgMarkup: entryMeta.fileExtension == "svg" ? document?.contents : nil,
                title: entryMeta.name
            )
        }
        .sheet(isPresented: $showFullBrowserSheet) {
            if let mediaURL {
                T3WebBrowserSheet(initialURL: mediaURL, initialTitle: entryMeta.name)
                    .environment(env)
            }
        }
    }

    @ViewBuilder
    private var previewContent: some View {
        switch entryMeta.previewKind {
        case .pdf:
            if let rawBytes {
                T3PDFPreviewView(data: rawBytes)
            } else if let localExportURL {
                T3QuickLookPreviewView(fileURL: localExportURL)
                    .ignoresSafeArea(edges: .bottom)
            }
        case .officeOrRich, .archive:
            if let localExportURL {
                T3QuickLookPreviewView(fileURL: localExportURL)
                    .ignoresSafeArea(edges: .bottom)
            }
        case .video, .audio:
            if let playURL = localExportURL ?? mediaURL {
                T3MediaPlayerView(
                    mediaURL: playURL,
                    fileName: entryMeta.name,
                    isAudioOnly: entryMeta.isAudio
                )
            }
        case .image:
            if let ui = loadedImage {
                Button {
                    showFullScreenImage = true
                } label: {
                    Image(uiImage: ui)
                        .resizable()
                        .scaledToFit()
                        .padding()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .buttonStyle(.plain)
            } else if let svgText = document?.contents, entryMeta.fileExtension == "svg" {
                InlineHTMLWebView(html: svgText)
            } else if let mediaURL {
                AsyncImage(url: mediaURL) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFit().padding()
                    case .failure:
                        Text("无法加载图片预览").foregroundStyle(T3Color.textSecondary)
                    default:
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        case .html:
            if showRenderedPreview {
                if let mediaURL {
                    T3InteractiveWebSurface(
                        source: .remoteURL(mediaURL),
                        controller: webNav,
                        injectT3Theme: false,
                        isDark: colorScheme == .dark,
                        allowScrolling: true
                    )
                } else if let doc = document {
                    T3InteractiveWebSurface(
                        source: .htmlString(html: doc.contents, baseURL: nil),
                        controller: webNav,
                        injectT3Theme: false,
                        isDark: colorScheme == .dark,
                        allowScrolling: true
                    )
                }
            } else if let doc = document {
                T3PlainSourceCodeView(contents: doc.contents, targetLine: targetLine)
            }
        case .markdown:
            if let doc = document {
                if showRenderedPreview {
                    ScrollView {
                        MarkdownText(
                            source: doc.contents,
                            threadId: threadId,
                            workspaceRoot: cwd.isEmpty ? nil : cwd
                        )
                        .padding(T3Spacing.lg)
                    }
                } else {
                    T3PlainSourceCodeView(contents: doc.contents, targetLine: targetLine)
                }
            }
        case .ipynb:
            if showRenderedPreview,
               let data = rawBytes ?? document?.contents.data(using: .utf8),
               let notebookMD = NotebookPreviewParser.renderMarkdown(from: data) {
                ScrollView {
                    MarkdownText(
                        source: notebookMD,
                        threadId: threadId,
                        workspaceRoot: cwd.isEmpty ? nil : cwd
                    )
                    .padding(T3Spacing.lg)
                }
            } else if let doc = document {
                T3PlainSourceCodeView(contents: doc.contents, targetLine: targetLine)
            }
        case .mermaid:
            if let doc = document {
                if showRenderedPreview {
                    T3MermaidDiagramView(mermaidSource: doc.contents)
                } else {
                    T3PlainSourceCodeView(contents: doc.contents, targetLine: targetLine)
                }
            }
        case .tabular:
            if let doc = document {
                if showRenderedPreview {
                    T3DelimitedTableView(
                        contents: doc.contents,
                        delimiter: entryMeta.fileExtension == "tsv" ? "\t" : ","
                    )
                } else {
                    T3PlainSourceCodeView(contents: doc.contents, targetLine: targetLine)
                }
            }
        case .text, .binary:
            if let doc = document {
                T3PlainSourceCodeView(contents: doc.contents, targetLine: targetLine)
            } else if let localExportURL {
                T3QuickLookPreviewView(fileURL: localExportURL)
                    .ignoresSafeArea(edges: .bottom)
            }
        }
    }

    private func loadFile() async {
        guard let client = env?.client else {
            await MainActor.run {
                errorMessage = "当前未连接到 T3 服务器。"
                isLoading = false
            }
            return
        }
        await MainActor.run {
            isLoading = true
            errorMessage = nil
        }
        defer { Task { @MainActor in isLoading = false } }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("t3-workspace-preview", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let exportFile = tempDir.appendingPathComponent(entryMeta.name)

        do {
            // 1. Image files: download bytes directly for zoom + SVG + offline share
            if entryMeta.isImage {
                if let signed = try? await client.createWorkspacePreviewURL(
                    threadId: threadId,
                    cwd: cwd,
                    path: relativePath,
                    preferDirectoryScope: false
                ) {
                    await MainActor.run { mediaURL = signed }
                    if let bytes = try? await client.downloadAssetBytes(from: signed, includeBearerAuth: false) {
                        try? bytes.write(to: exportFile, options: .atomic)
                        if entryMeta.fileExtension == "svg", let xml = String(data: bytes, encoding: .utf8) {
                            await MainActor.run {
                                rawBytes = bytes
                                localExportURL = exportFile
                                document = WorkspaceFileDocument(relativePath: relativePath, contents: xml, byteLength: bytes.count, truncated: false, readOnly: true)
                            }
                        } else if let ui = UIImage(data: bytes) {
                            await MainActor.run {
                                rawBytes = bytes
                                loadedImage = ui
                                localExportURL = exportFile
                            }
                        }
                        return
                    }
                }
                throw T3Error.requestFailed("无法读取图片文件。")
            }

            // 2. HTML files: mint directory-scoped `workspace-file` URL so relative CSS/JS/images load!
            if entryMeta.isHTML {
                if let signedPageURL = try? await client.createWorkspacePreviewURL(
                    threadId: threadId,
                    cwd: cwd,
                    path: relativePath,
                    preferDirectoryScope: true
                ) {
                    await MainActor.run { mediaURL = signedPageURL }
                }
                if !relativePath.hasPrefix("/") && !cwd.isEmpty,
                   let doc = try? await client.readProjectFile(cwd: cwd, relativePath: relativePath) {
                    try? doc.contents.data(using: .utf8)?.write(to: exportFile, options: .atomic)
                    await MainActor.run {
                        document = doc
                        localExportURL = exportFile
                        if targetLine != nil { showRenderedPreview = false }
                    }
                } else if let bytes = try? await client.fetchWorkspaceFileBytes(threadId: threadId, cwd: cwd, path: relativePath) {
                    try? bytes.write(to: exportFile, options: .atomic)
                    if let decoded = MultiEncodingTextDecoder.decode(bytes) {
                        await MainActor.run {
                            document = WorkspaceFileDocument(relativePath: relativePath, contents: decoded.text, byteLength: bytes.count, truncated: decoded.truncated, readOnly: true)
                            localExportURL = exportFile
                            if targetLine != nil { showRenderedPreview = false }
                        }
                    }
                }
                if mediaURL == nil && document == nil {
                    throw T3Error.requestFailed("无法加载该 HTML 页面。")
                }
                return
            }

            // 3. Binary documents & media (.pdf, .docx, .xlsx, .pptx, .rtf, .zip, .mp4, .mp3, etc.)
            if entryMeta.needsBinaryAssetFetch {
                let signed = try await client.createWorkspacePreviewURL(
                    threadId: threadId,
                    cwd: cwd,
                    path: relativePath,
                    preferDirectoryScope: false
                )
                await MainActor.run { mediaURL = signed }
                let bytes = try await client.downloadAssetBytes(from: signed, includeBearerAuth: false)
                try? bytes.write(to: exportFile, options: .atomic)
                await MainActor.run {
                    rawBytes = bytes
                    localExportURL = exportFile
                }
                return
            }

            // 4. Text / Markdown / CSV / Notebook / Source code — try `projects.readFile` first, fallback to `assets.createUrl` + GB18030/UTF-8 multi-encoding decoder!
            if !relativePath.hasPrefix("/") && !cwd.isEmpty {
                do {
                    let doc = try await client.readProjectFile(cwd: cwd, relativePath: relativePath)
                    let utf8Data = doc.contents.data(using: .utf8)
                    try? utf8Data?.write(to: exportFile, options: .atomic)
                    await MainActor.run {
                        document = doc
                        rawBytes = utf8Data
                        localExportURL = exportFile
                        if targetLine != nil {
                            showRenderedPreview = false
                        }
                    }
                    return
                } catch {
                    // Fall through to raw asset download (handles GB18030 / GBK text or binary files!)
                }
            }

            let bytes = try await client.fetchWorkspaceFileBytes(threadId: threadId, cwd: cwd, path: relativePath)
            try? bytes.write(to: exportFile, options: .atomic)
            if let decoded = MultiEncodingTextDecoder.decode(bytes) {
                await MainActor.run {
                    rawBytes = bytes
                    localExportURL = exportFile
                    document = WorkspaceFileDocument(
                        relativePath: relativePath,
                        contents: decoded.text,
                        byteLength: bytes.count,
                        truncated: decoded.truncated,
                        readOnly: true
                    )
                    if targetLine != nil {
                        showRenderedPreview = false
                    }
                }
            } else {
                await MainActor.run {
                    rawBytes = bytes
                    localExportURL = exportFile
                }
            }
        } catch {
            await MainActor.run { errorMessage = ChineseLocalization.errorDescription(error) }
        }
    }
}

// MARK: - Interactive Remote Terminal View

struct ThreadTerminalView: View {
    let threadId: ThreadID
    let cwd: String

    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var sessions: [String] = ["term-1"]
    @State private var activeSessionId: String = "term-1"
    @State private var sessionInfo: TerminalSessionInfo?
    @State private var rawBuffer: String = ""
    @State private var commandInput: String = ""
    @State private var fontSize: CGFloat = 12
    @State private var ctrlArmed: Bool = false
    @State private var errorMessage: String?
    @State private var subscription: StreamSubscription?

    private var renderedOutput: String {
        ANSITextSanitizer.renderPlainText(rawBuffer)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                sessionTabStrip
                Divider().overlay(T3Color.separator)

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(renderedOutput.isEmpty ? "已连接远程终端 (\(cwd))" : renderedOutput)
                                .font(.system(size: fontSize, design: .monospaced))
                                .foregroundStyle(T3Color.terminalForeground)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Color.clear.frame(height: 1).id("TERM_BOTTOM")
                        }
                        .padding(T3Spacing.md)
                    }
                    .background(T3Color.terminalBackground)
                    .onChange(of: rawBuffer) { _, _ in
                        proxy.scrollTo("TERM_BOTTOM", anchor: .bottom)
                    }
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(T3Typography.caption)
                        .foregroundStyle(T3Color.danger)
                        .padding(.horizontal, T3Spacing.md)
                        .padding(.vertical, 4)
                }

                modifierAccessoryBar
                commandInputBar
            }
            .background(T3Color.surfaceGrouped)
            .navigationTitle(sessionInfo?.label ?? "远程终端")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button {
                        fontSize = max(9, fontSize - 1)
                    } label: {
                        Text("A-")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    Button {
                        fontSize = min(20, fontSize + 1)
                    } label: {
                        Text("A+")
                            .font(.system(size: 13, weight: .semibold))
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            rawBuffer = ""
                            Task { try? await env.client?.clearTerminal(threadId: threadId, terminalId: activeSessionId) }
                        } label: {
                            Label("清屏", systemImage: "eraser")
                        }
                        Button {
                            Task { await connectSession(activeSessionId) }
                        } label: {
                            Label("重连终端", systemImage: "arrow.clockwise")
                        }
                        Button(role: .destructive) {
                            Task {
                                try? await env.client?.closeTerminal(threadId: threadId, terminalId: activeSessionId)
                                rawBuffer = ""
                            }
                        } label: {
                            Label("关闭当前会话", systemImage: "xmark.octagon")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }

                    Button("完成") { dismiss() }
                }
            }
            .task {
                await connectSession(activeSessionId)
            }
            .onDisappear {
                Task { await subscription?.cancel() }
            }
        }
    }

    private var sessionTabStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(sessions, id: \.self) { id in
                    let isSelected = (id == activeSessionId)
                    Button {
                        activeSessionId = id
                        Task { await connectSession(id) }
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(isSelected ? T3Color.success : T3Color.textTertiary)
                                .frame(width: 6, height: 6)
                            Text(id)
                                .font(.system(size: 12, weight: isSelected ? .semibold : .regular, design: .monospaced))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(isSelected ? T3Color.primary.opacity(0.14) : T3Color.surfaceElevated, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    let next = "term-\(sessions.count + 1)"
                    sessions.append(next)
                    activeSessionId = next
                    Task { await connectSession(next) }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                        .padding(6)
                        .background(T3Color.surfaceElevated, in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, T3Spacing.md)
            .padding(.vertical, 6)
        }
    }

    private var modifierAccessoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                keyButton("ESC") { sendRaw("\u{001B}") }
                keyButton("TAB") { sendRaw("\t") }
                Button {
                    ctrlArmed.toggle()
                } label: {
                    Text("CTRL")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(ctrlArmed ? .white : T3Color.textPrimary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(ctrlArmed ? T3Color.primary : T3Color.surfaceElevated, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                keyButton("^C") { sendRaw("\u{0003}") }
                keyButton("^D") { sendRaw("\u{0004}") }
                keyButton("↑") { sendRaw("\u{001B}[A") }
                keyButton("↓") { sendRaw("\u{001B}[B") }
                keyButton("←") { sendRaw("\u{001B}[D") }
                keyButton("→") { sendRaw("\u{001B}[C") }
                keyButton("粘贴") {
                    if let str = UIPasteboard.general.string, !str.isEmpty {
                        sendRaw(str)
                    }
                }
            }
            .padding(.horizontal, T3Spacing.md)
            .padding(.vertical, 6)
        }
        .background(T3Color.surfaceMuted)
    }

    private func keyButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(T3Color.textPrimary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(T3Color.surfaceElevated, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(T3Color.separator, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    private var commandInputBar: some View {
        HStack(spacing: T3Spacing.sm) {
            Text("$")
                .font(.system(.callout, design: .monospaced).weight(.bold))
                .foregroundStyle(T3Color.primary)
            TextField("输入终端命令并回车执行…", text: $commandInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(.callout, design: .monospaced))
                .onSubmit {
                    submitCommandLine()
                }
            Button {
                submitCommandLine()
            } label: {
                Image(systemName: "return")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 34, height: 32)
                    .background(T3Color.primary, in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, T3Spacing.md)
        .padding(.vertical, 8)
        .background(T3Color.surfaceElevated)
    }

    private func submitCommandLine() {
        var payload = commandInput
        commandInput = ""
        if ctrlArmed, let first = payload.lowercased().unicodeScalars.first,
           first.value >= 97 && first.value <= 122 {
            let ctrlScalar = UnicodeScalar(first.value - 96)!
            ctrlArmed = false
            sendRaw(String(ctrlScalar))
            return
        }
        ctrlArmed = false
        payload += "\r"
        sendRaw(payload)
    }

    private func sendRaw(_ data: String) {
        guard let client = env.client else { return }
        Task {
            do {
                try await client.writeTerminal(threadId: threadId, terminalId: activeSessionId, data: data)
            } catch {
                await MainActor.run { errorMessage = ChineseLocalization.errorDescription(error) }
            }
        }
    }

    private func connectSession(_ termId: String) async {
        await subscription?.cancel()
        subscription = nil
        guard let client = env.client else { return }
        await MainActor.run {
            rawBuffer = ""
            errorMessage = nil
        }
        do {
            subscription = try await client.attachTerminalSession(
                threadId: threadId,
                terminalId: termId,
                cwd: cwd
            ) { event in
                Task { @MainActor in
                    switch event {
                    case .snapshot(let info, let history):
                        self.sessionInfo = info
                        self.rawBuffer = history
                    case .output(let chunk):
                        self.rawBuffer += chunk
                        if self.rawBuffer.count > 160_000 {
                            self.rawBuffer = String(self.rawBuffer.suffix(120_000))
                        }
                    case .exited(let code):
                        self.rawBuffer += "\n[进程已退出，状态码 \(code ?? 0)]\n"
                    case .cleared:
                        self.rawBuffer = ""
                    case .error(let msg):
                        self.errorMessage = msg
                    case .activity(let label):
                        self.sessionInfo?.label = label
                    }
                }
            }
        } catch {
            await MainActor.run { errorMessage = ChineseLocalization.errorDescription(error) }
        }
    }
}

// MARK: - Code Diff Review Sheet (Matches Android ReviewSheet.tsx)

struct ThreadReviewDiffSheet: View {
    let threadId: ThreadID
    let cwd: String?
    let completedTurnCount: Int
    let fallbackActivityChanges: [ThreadDiffChange]
    let onSendInlineComment: (String) -> Void

    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var section: ReviewSourceSection = .workingTree
    @State private var hideTestFiles: Bool = false
    @State private var diffFiles: [ParsedDiffFile] = []
    @State private var selectedFileId: String?
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    @State private var inlineCommentTarget: (path: String, line: Int)?
    @State private var inlineCommentText: String = ""

    private var visibleFiles: [ParsedDiffFile] {
        hideTestFiles ? diffFiles.filter { !$0.isTestFile } : diffFiles
    }

    private var activeFile: ParsedDiffFile? {
        if let id = selectedFileId, let found = visibleFiles.first(where: { $0.id == id }) {
            return found
        }
        return visibleFiles.first
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: T3Spacing.sm) {
                    Picker("变更范围", selection: $section) {
                        ForEach(ReviewSourceSection.allCases) { s in
                            Text(s.label).tag(s)
                        }
                    }
                    .pickerStyle(.segmented)

                    HStack {
                        Toggle("隐藏测试文件", isOn: $hideTestFiles)
                            .font(T3Typography.footnote)
                        Spacer()
                        Text("\(visibleFiles.count) 个文件")
                            .font(T3Typography.caption)
                            .foregroundStyle(T3Color.textTertiary)
                    }
                }
                .padding(.horizontal, T3Spacing.lg)
                .padding(.vertical, T3Spacing.sm)
                .background(T3Color.surfaceElevated)

                Divider().overlay(T3Color.separator)

                if isLoading {
                    ProgressView("正在生成代码差异…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if visibleFiles.isEmpty {
                    emptyOrFallbackView
                } else {
                    fileSelectorStrip
                    Divider().overlay(T3Color.separator)
                    if let file = activeFile {
                        diffHunkScrollView(file)
                    }
                }
            }
            .background(T3Color.surfaceGrouped)
            .navigationTitle("代码变更评审")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task { await loadDiff() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                await loadDiff()
            }
            .onChange(of: section) { _, _ in
                Task { await loadDiff() }
            }
            .alert("发送行内评审意见",
                   isPresented: Binding(get: { inlineCommentTarget != nil },
                                        set: { if !$0 { inlineCommentTarget = nil } })) {
                TextField("输入修改建议或问题…", text: $inlineCommentText)
                Button("取消", role: .cancel) { inlineCommentTarget = nil }
                Button("发送到会话") {
                    if let target = inlineCommentTarget, !inlineCommentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        let msg = "请查看 `\(target.path):\(target.line)`：\n\(inlineCommentText)"
                        onSendInlineComment(msg)
                        inlineCommentText = ""
                        inlineCommentTarget = nil
                        dismiss()
                    }
                }
            } message: {
                if let target = inlineCommentTarget {
                    Text("\(target.path) 第 \(target.line) 行")
                }
            }
        }
    }

    private var fileSelectorStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(visibleFiles) { file in
                    let isSelected = (activeFile?.id == file.id)
                    Button {
                        selectedFileId = file.id
                    } label: {
                        HStack(spacing: 5) {
                            Text((file.path as NSString).lastPathComponent)
                                .font(.system(size: 12, weight: isSelected ? .semibold : .regular, design: .monospaced))
                                .foregroundStyle(T3Color.textPrimary)
                            if file.additions > 0 {
                                Text("+\(file.additions)")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(T3Color.success)
                            }
                            if file.deletions > 0 {
                                Text("-\(file.deletions)")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(T3Color.danger)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(isSelected ? T3Color.primary.opacity(0.15) : T3Color.surfaceElevated, in: Capsule())
                        .overlay(Capsule().stroke(isSelected ? T3Color.primary.opacity(0.45) : T3Color.separator, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, T3Spacing.md)
            .padding(.vertical, 8)
        }
    }

    private func diffHunkScrollView(_ file: ParsedDiffFile) -> some View {
        ScrollView([.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(file.path)
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(T3Color.textSecondary)
                    Spacer()
                    Text("点按行号可发送行内评论")
                        .font(.system(size: 10))
                        .foregroundStyle(T3Color.textTertiary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)

                ForEach(file.lines) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Button {
                            if let ln = line.newLine ?? line.oldLine {
                                inlineCommentTarget = (file.path, ln)
                            }
                        } label: {
                            Text(line.newLine.map(String.init) ?? line.oldLine.map(String.init) ?? "")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(T3Color.textTertiary)
                                .frame(width: 34, alignment: .trailing)
                        }
                        .buttonStyle(.plain)

                        Text(prefixSymbol(for: line.kind) + line.text)
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(lineForeground(line.kind))
                            .textSelection(.enabled)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(lineBackground(line.kind))
                }
            }
            .padding(.bottom, T3Spacing.xl)
        }
    }

    @ViewBuilder
    private var emptyOrFallbackView: some View {
        if !fallbackActivityChanges.isEmpty {
            List(fallbackActivityChanges) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).font(T3Typography.bodyEmphasis)
                    ForEach(item.files, id: \.self) { f in
                        Text(f).font(.system(.caption, design: .monospaced)).foregroundStyle(T3Color.textSecondary)
                    }
                }
            }
            .listStyle(.plain)
        } else {
            VStack(spacing: T3Spacing.sm) {
                Image(systemName: "checkmark.seal")
                    .font(.largeTitle)
                    .foregroundStyle(T3Color.textTertiary)
                Text("当前范围暂无代码差异")
                    .font(T3Typography.callout)
                    .foregroundStyle(T3Color.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func prefixSymbol(for kind: ParsedDiffLine.Kind) -> String {
        switch kind {
        case .addition: "+ "
        case .deletion: "- "
        case .context: "  "
        default: ""
        }
    }

    private func lineForeground(_ kind: ParsedDiffLine.Kind) -> Color {
        switch kind {
        case .addition: T3Color.success
        case .deletion: T3Color.danger
        case .hunkHeader: T3Color.warning
        default: T3Color.textPrimary
        }
    }

    private func lineBackground(_ kind: ParsedDiffLine.Kind) -> Color {
        switch kind {
        case .addition: T3Color.success.opacity(0.10)
        case .deletion: T3Color.danger.opacity(0.10)
        case .hunkHeader: T3Color.surfaceMuted
        default: Color.clear
        }
    }

    private func loadDiff() async {
        guard let client = env.client else { return }
        await MainActor.run {
            isLoading = true
            errorMessage = nil
        }
        defer { Task { @MainActor in isLoading = false } }
        do {
            let parsed: [ParsedDiffFile]
            switch section {
            case .workingTree, .branchRange:
                if let cwd {
                    parsed = try await client.getReviewDiffPreview(cwd: cwd, sourceKind: section)
                } else {
                    parsed = try await client.getFullThreadDiffFiles(threadId: threadId, toTurn: max(1, completedTurnCount))
                }
            case .latestTurn:
                let toTurn = max(1, completedTurnCount)
                parsed = try await client.getTurnDiffFiles(threadId: threadId, fromTurn: max(0, toTurn - 1), toTurn: toTurn)
            }
            await MainActor.run {
                diffFiles = parsed
                selectedFileId = parsed.first?.id
            }
        } catch {
            await MainActor.run { errorMessage = ChineseLocalization.errorDescription(error) }
        }
    }
}
