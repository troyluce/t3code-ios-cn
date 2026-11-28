import AVFoundation
import Foundation
import Observation
import PencilKit
import Speech
import SwiftUI
import UIKit

// MARK: - Image Annotation Editor (#44657 Draw on image attachments before sending)

struct ImageAnnotationEditorView: View {
    let originalData: Data
    let fileName: String
    let onSave: (Data, UploadImage) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var drawing = PKDrawing()
    @State private var selectedHex: String = "#ff3b30"
    @State private var strokeWidth: CGFloat = 5
    @State private var strokeHistory: [PKStroke] = []

    private let colorChoices: [(label: String, hex: String)] = [
        ("红", "#ff3b30"),
        ("橙", "#ff9500"),
        ("黄", "#ffcc00"),
        ("绿", "#34c759"),
        ("蓝", "#007aff"),
        ("白", "#ffffff")
    ]

    private var baseImage: UIImage? {
        UIImage(data: originalData)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GeometryReader { proxy in
                    if let uiImage = baseImage {
                        let fitted = aspectFitRect(imageSize: uiImage.size, in: proxy.size)
                        ZStack {
                            Color.black.ignoresSafeArea()
                            Image(uiImage: uiImage)
                                .resizable()
                                .scaledToFit()
                                .frame(width: fitted.width, height: fitted.height)
                            PencilCanvasRepresentable(
                                drawing: $drawing,
                                inkColor: UIColor(Color(hex: selectedHex)),
                                inkWidth: strokeWidth
                            )
                            .frame(width: fitted.width, height: fitted.height)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        Text("无法加载图片")
                            .foregroundStyle(T3Color.textSecondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }

                toolStrip
            }
            .background(Color.black)
            .navigationTitle("涂鸦标注")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        saveAnnotatedImage()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private var toolStrip: some View {
        VStack(spacing: T3Spacing.md) {
            HStack(spacing: T3Spacing.md) {
                ForEach(colorChoices, id: \.hex) { item in
                    let isSelected = selectedHex == item.hex
                    Button {
                        selectedHex = item.hex
                    } label: {
                        Circle()
                            .fill(Color(hex: item.hex))
                            .frame(width: 28, height: 28)
                            .overlay(
                                Circle()
                                    .stroke(Color.white, lineWidth: isSelected ? 2.5 : 0.6)
                            )
                            .scaleEffect(isSelected ? 1.12 : 1.0)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.label)
                }

                Spacer()

                Picker("粗细", selection: $strokeWidth) {
                    Text("细").tag(CGFloat(3))
                    Text("中").tag(CGFloat(6))
                    Text("粗").tag(CGFloat(11))
                }
                .pickerStyle(.segmented)
                .frame(width: 120)
            }

            HStack(spacing: T3Spacing.md) {
                Button {
                    if !drawing.strokes.isEmpty {
                        var strokes = drawing.strokes
                        _ = strokes.popLast()
                        drawing = PKDrawing(strokes: strokes)
                    }
                } label: {
                    Label("撤销一笔", systemImage: "arrow.uturn.backward")
                        .font(T3Typography.footnote.weight(.medium))
                }
                .buttonStyle(.bordered)
                .tint(.white)
                .disabled(drawing.strokes.isEmpty)

                Button(role: .destructive) {
                    drawing = PKDrawing()
                } label: {
                    Label("清空涂鸦", systemImage: "trash")
                        .font(T3Typography.footnote.weight(.medium))
                }
                .buttonStyle(.bordered)
                .disabled(drawing.strokes.isEmpty)

                Spacer()
            }
        }
        .padding(T3Spacing.lg)
        .background(Color(white: 0.10))
    }

    private func aspectFitRect(imageSize: CGSize, in container: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0,
              container.width > 0, container.height > 0 else {
            return CGRect(origin: .zero, size: container)
        }
        let scale = min(container.width / imageSize.width, container.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(x: (container.width - w) / 2, y: (container.height - h) / 2, width: w, height: h)
    }

    private func saveAnnotatedImage() {
        guard let uiImage = baseImage else {
            dismiss()
            return
        }
        if drawing.strokes.isEmpty {
            dismiss()
            return
        }

        // Render base image + scaled PKDrawing at native image bounds
        let imageBounds = CGRect(origin: .zero, size: uiImage.size)
        let screenWidth = max(1, UIScreen.main.bounds.width)
        let screenHeight = max(1, UIScreen.main.bounds.height * 0.65)
        let fitted = aspectFitRect(imageSize: uiImage.size, in: CGSize(width: screenWidth, height: screenHeight))
        let scaleX = fitted.width > 0 ? (uiImage.size.width / fitted.width) : 1
        let scaleY = fitted.height > 0 ? (uiImage.size.height / fitted.height) : 1
        let scaledDrawing = drawing.transformed(using: CGAffineTransform(scaleX: scaleX, y: scaleY))

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: uiImage.size, format: format)
        let merged = renderer.image { _ in
            uiImage.draw(in: imageBounds)
            let overlay = scaledDrawing.image(from: imageBounds, scale: 1.0)
            overlay.draw(in: imageBounds)
        }

        guard let jpegData = merged.jpegData(compressionQuality: 0.88) else {
            dismiss()
            return
        }
        let outName = fileName.hasSuffix(".jpg") || fileName.hasSuffix(".jpeg")
            ? fileName
            : ((fileName as NSString).deletingPathExtension + "-annotated.jpg")
        let dataUrl = "data:image/jpeg;base64,\(jpegData.base64EncodedString())"
        let upload = UploadImage(
            name: outName,
            mimeType: "image/jpeg",
            sizeBytes: jpegData.count,
            dataURL: dataUrl
        )
        onSave(jpegData, upload)
        dismiss()
    }
}

private struct PencilCanvasRepresentable: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    let inkColor: UIColor
    let inkWidth: CGFloat

    func makeCoordinator() -> Coordinator {
        Coordinator(drawing: $drawing)
    }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = .anyInput
        canvas.delegate = context.coordinator
        canvas.tool = PKInkingTool(.pen, color: inkColor, width: inkWidth)
        canvas.drawing = drawing
        return canvas
    }

    func updateUIView(_ uiView: PKCanvasView, context: Context) {
        uiView.tool = PKInkingTool(.pen, color: inkColor, width: inkWidth)
        if uiView.drawing.strokes.count != drawing.strokes.count {
            context.coordinator.isUpdatingFromSwiftUI = true
            uiView.drawing = drawing
            context.coordinator.isUpdatingFromSwiftUI = false
        }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        @Binding var drawing: PKDrawing
        var isUpdatingFromSwiftUI = false

        init(drawing: Binding<PKDrawing>) {
            _drawing = drawing
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !isUpdatingFromSwiftUI else { return }
            drawing = canvasView.drawing
        }
    }
}

// MARK: - Workspace File & Folder Context Picker (#33261 Attach Folder / @ File)

struct WorkspaceContextPickerSheet: View {
    let cwd: String
    let allowFolders: Bool
    let onPick: (WorkspaceContextChip) -> Void

    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var currentDir: String = ""
    @State private var searchQuery: String = ""
    @State private var entries: [WorkspaceEntry] = []
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !currentDir.isEmpty && searchQuery.isEmpty {
                    HStack(spacing: T3Spacing.sm) {
                        Button {
                            navigateUp()
                        } label: {
                            Label("上级目录", systemImage: "chevron.left")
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

                        if allowFolders {
                            Button {
                                onPick(WorkspaceContextChip(
                                    id: "dir:\(currentDir)",
                                    path: currentDir,
                                    kind: .directory
                                ))
                                dismiss()
                            } label: {
                                Label("引用此文件夹", systemImage: "folder.badge.plus")
                                    .font(T3Typography.footnote.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .padding(.horizontal, T3Spacing.lg)
                    .padding(.vertical, T3Spacing.sm)
                    .background(T3Color.surfaceElevated)
                }

                Group {
                    if isLoading {
                        ProgressView("正在读取工作区目录…")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let errorMessage {
                        Text(errorMessage)
                            .font(T3Typography.footnote)
                            .foregroundStyle(T3Color.danger)
                            .padding(T3Spacing.xl)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if entries.isEmpty {
                        Text("未找到匹配的文件或文件夹")
                            .font(T3Typography.callout)
                            .foregroundStyle(T3Color.textSecondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List(entries) { entry in
                            HStack(spacing: T3Spacing.md) {
                                Button {
                                    if entry.kind == .directory {
                                        currentDir = entry.path
                                        Task { await loadEntries() }
                                    } else {
                                        onPick(WorkspaceContextChip(
                                            id: "file:\(entry.path)",
                                            path: entry.path,
                                            kind: .file
                                        ))
                                        dismiss()
                                    }
                                } label: {
                                    HStack(spacing: T3Spacing.sm) {
                                        Image(systemName: entry.kind == .directory ? "folder.fill" : "doc.text")
                                            .foregroundStyle(entry.kind == .directory ? T3Color.primary : T3Color.textSecondary)
                                            .frame(width: 20)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(entry.name)
                                                .font(T3Typography.body)
                                                .foregroundStyle(T3Color.textPrimary)
                                                .lineLimit(1)
                                            if !searchQuery.isEmpty {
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
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if entry.kind == .directory && allowFolders {
                                    Button {
                                        onPick(WorkspaceContextChip(
                                            id: "dir:\(entry.path)",
                                            path: entry.path,
                                            kind: .directory
                                        ))
                                        dismiss()
                                    } label: {
                                        Text("附加文件夹")
                                            .font(T3Typography.caption.weight(.semibold))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(T3Color.primary.opacity(0.14), in: Capsule())
                                            .foregroundStyle(T3Color.primary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .listStyle(.plain)
                    }
                }
            }
            .background(T3Color.surfaceGrouped)
            .searchable(text: $searchQuery, prompt: "搜索工作区文件或文件夹…")
            .navigationTitle("附加工作区上下文")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task {
                await loadEntries()
            }
            .onChange(of: searchQuery) { _, _ in
                Task { await loadEntries() }
            }
        }
    }

    private func navigateUp() {
        let parts = currentDir.split(separator: "/").dropLast()
        currentDir = parts.joined(separator: "/")
        Task { await loadEntries() }
    }

    private func loadEntries() async {
        guard let client = env.client else { return }
        await MainActor.run {
            isLoading = true
            errorMessage = nil
        }
        defer { Task { @MainActor in isLoading = false } }
        do {
            let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            let fetched: [WorkspaceEntry]
            if trimmed.isEmpty {
                fetched = try await client.listProjectEntries(
                    cwd: cwd,
                    directoryPath: currentDir.isEmpty ? nil : currentDir
                )
            } else {
                fetched = try await client.searchProjectEntries(cwd: cwd, query: trimmed)
            }
            await MainActor.run { entries = fetched }
        } catch {
            await MainActor.run { errorMessage = ChineseLocalization.errorDescription(error) }
        }
    }
}

// MARK: - Voice Dictation Manager (iOS 17 Speech + AVAudioEngine)

@Observable
final class VoiceDictationController {
    var isRecording: Bool = false
    var errorMessage: String?

    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")) ?? SFSpeechRecognizer()

    @MainActor
    func toggle(onTranscript: @escaping (String) -> Void) {
        if isRecording {
            stop()
        } else {
            Task { await requestAndStart(onTranscript: onTranscript) }
        }
    }

    @MainActor
    func stop() {
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        audioEngine = nil
        recognitionRequest = nil
        recognitionTask = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func requestAndStart(onTranscript: @escaping (String) -> Void) async {
        let speechStatus = await withCheckedContinuation { (cont: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status)
            }
        }
        guard speechStatus == .authorized else {
            await MainActor.run { errorMessage = "请在系统设置中允许语音识别权限。" }
            return
        }

        let micAllowed = await AVAudioApplication.requestRecordPermission()
        guard micAllowed else {
            await MainActor.run { errorMessage = "请在系统设置中允许麦克风权限。" }
            return
        }

        await MainActor.run {
            startSession(onTranscript: onTranscript)
        }
    }

    @MainActor
    private func startSession(onTranscript: @escaping (String) -> Void) {
        stop()
        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            errorMessage = "当前设备语音识别暂不可用。"
            return
        }

        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.record, mode: .measurement, options: .duckOthers)
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)

            let engine = AVAudioEngine()
            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true

            let inputNode = engine.inputNode
            let format = inputNode.outputFormat(forBus: 0)
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                req.append(buffer)
            }

            engine.prepare()
            try engine.start()

            self.audioEngine = engine
            self.recognitionRequest = req
            self.isRecording = true

            self.recognitionTask = recognizer.recognitionTask(with: req) { [weak self] result, error in
                if let result {
                    let spoken = result.bestTranscription.formattedString
                    Task { @MainActor in
                        onTranscript(spoken)
                    }
                }
                if error != nil || (result?.isFinal == true) {
                    Task { @MainActor in
                        self?.stop()
                    }
                }
            }
        } catch {
            errorMessage = "启动语音听写失败：\(error.localizedDescription)"
            stop()
        }
    }
}
