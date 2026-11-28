import AVFoundation
import Foundation
import SwiftUI
import UIKit

struct ConnectionSetupView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    var isSheetModal: Bool = false

    @State private var profileName: String = ""
    @State private var serverURL: String = ""
    @State private var pairingToken: String = ""
    @State private var isWorking: Bool = false
    @State private var showQRScanner: Bool = false
    @State private var errorMessage: String?
    @FocusState private var focused: Field?

    enum Field { case name, url, token }

    var body: some View {
        NavigationStack {
            ZStack {
                T3Color.surfaceGrouped.ignoresSafeArea()

                VStack(spacing: 0) {
                    headerBar
                        .padding(.horizontal, T3Spacing.lg)
                        .padding(.top, T3Spacing.md)
                        .padding(.bottom, T3Spacing.lg)

                    ScrollView {
                        VStack(alignment: .leading, spacing: T3Spacing.xl) {
                            heroBlock
                            quickScanRow
                            formCard
                            if !env.savedProfiles.isEmpty && !isSheetModal {
                                savedProfilesCard
                            }
                            helpCard
                        }
                        .padding(.horizontal, T3Spacing.lg)
                        .padding(.bottom, T3Spacing.xxxl)
                        .frame(maxWidth: 560, alignment: .leading)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollIndicators(.hidden)
                }
            }
            .navigationBarHidden(true)
            .sheet(isPresented: $showQRScanner) {
                QRScannerSheet { scanned in
                    showQRScanner = false
                    applyScannedCode(scanned)
                }
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: T3Spacing.sm) {
            if isSheetModal {
                T3Style.ToolbarChip(action: { dismiss() }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(T3Color.textPrimary)
                }
            }
            T3WordmarkLabel()
            Spacer()
            T3Style.Pill(text: "配对", systemImage: "link",
                         tint: T3Color.warning, emphasized: true)
        }
    }

    private var heroBlock: some View {
        VStack(alignment: .leading, spacing: T3Spacing.sm) {
            Text(isSheetModal ? "添加或配对远程服务器" : "将此 iPhone 与 T3 Code 服务器配对。")
                .font(T3Typography.title)
                .foregroundStyle(T3Color.textPrimary)
            Text("打开桌面端 Settings → Connections → Network access，直接扫描配对二维码或复制配对链接。支持 Cloudflare Tunnel、Tailscale 及局域网地址。")
                .font(T3Typography.callout)
                .foregroundStyle(T3Color.textSecondary)
        }
    }

    private var quickScanRow: some View {
        HStack(spacing: T3Spacing.sm) {
            Button {
                showQRScanner = true
            } label: {
                HStack(spacing: T3Spacing.sm) {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.system(size: 17, weight: .semibold))
                    Text("扫码配对")
                        .font(T3Typography.bodyEmphasis)
                }
                .frame(maxWidth: .infinity, minHeight: 46)
                .foregroundStyle(T3Color.onPrimary)
                .background(
                    RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                        .fill(T3Color.primary)
                )
            }
            .buttonStyle(.plain)

            Button {
                pastePairingLink()
            } label: {
                HStack(spacing: T3Spacing.sm) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 16, weight: .semibold))
                    Text("粘贴配对链接")
                        .font(T3Typography.bodyEmphasis)
                }
                .frame(maxWidth: .infinity, minHeight: 46)
                .foregroundStyle(T3Color.textPrimary)
                .background(
                    RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                        .fill(T3Color.surfaceElevated)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                        .stroke(T3Color.separator, lineWidth: 0.5)
                )
            }
            .buttonStyle(.plain)
        }
    }

    private var formCard: some View {
        VStack(alignment: .leading, spacing: T3Spacing.sm) {
            T3Style.SectionHeader(title: "手动输入配对信息")
            T3Style.Card {
                VStack(alignment: .leading, spacing: T3Spacing.md) {
                    fieldGroup(label: "备注名称（选填）") {
                        TextField("例如：工作室 Mac Studio", text: $profileName)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(T3Typography.body)
                            .focused($focused, equals: .name)
                    }

                    fieldGroup(label: "服务器地址") {
                        TextField("https://your-host.example.com", text: $serverURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .font(T3Typography.body)
                            .focused($focused, equals: .url)
                    }

                    fieldGroup(label: "一次性配对令牌") {
                        TextField("输入配对码或粘贴完整链接", text: $pairingToken)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(T3Typography.body)
                            .focused($focused, equals: .token)
                            .onChange(of: pairingToken) { _, newValue in
                                if newValue.contains("://"), let parsed = PairingFlow.parsePairingURL(newValue) {
                                    serverURL = PairingFlow.serverBaseURL(from: parsed.serverURL).absoluteString
                                    pairingToken = parsed.token
                                }
                            }
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(T3Typography.footnote)
                            .foregroundStyle(T3Color.danger)
                            .textSelection(.enabled)
                    }

                    HStack {
                        T3ToolbarButton(title: "连接并保存",
                                        systemImage: "link",
                                        isLoading: isWorking,
                                        isEnabled: canConnect) {
                            Task { await connect() }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.top, T3Spacing.xs)
                }
            }
        }
    }

    private var savedProfilesCard: some View {
        VStack(alignment: .leading, spacing: T3Spacing.sm) {
            T3Style.SectionHeader(title: "已保存的服务器")
            T3Style.Card(padding: T3Spacing.md) {
                VStack(spacing: T3Spacing.sm) {
                    ForEach(env.savedProfiles.sorted(by: { $0.lastUsedAt > $1.lastUsedAt })) { profile in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.name)
                                    .font(T3Typography.body)
                                    .foregroundStyle(T3Color.textPrimary)
                                Text(profile.serverURL.absoluteString)
                                    .font(T3Typography.caption)
                                    .foregroundStyle(T3Color.textTertiary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button("重连") {
                                Task { await env.switchToProfile(id: profile.id) }
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
        }
    }

    private func fieldGroup<Content: View>(
        label: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: T3Spacing.xs) {
            Text(label)
                .font(T3Typography.footnote)
                .foregroundStyle(T3Color.textSecondary)
            content()
                .padding(.horizontal, T3Spacing.md)
                .frame(height: 44)
                .background(T3Color.surfaceMuted)
                .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                        .stroke(T3Color.separator, lineWidth: 0.5)
                )
        }
    }

    private var helpCard: some View {
        VStack(alignment: .leading, spacing: T3Spacing.sm) {
            T3Style.SectionHeader(title: "使用提示")
            T3Style.Card {
                VStack(alignment: .leading, spacing: T3Spacing.sm) {
                    tipRow("支持桌面端 T3 Code 协议 v1 与 v2，自动协商 OAuth 令牌与 WebSocket 票据。")
                    tipRow("支持保存多台服务器环境，随时在会话页顶部或设置中一键切换。")
                    tipRow("配对令牌仅使用一次，成功后凭据安全存储于本机钥匙串。")
                }
                .font(T3Typography.footnote)
                .foregroundStyle(T3Color.textSecondary)
            }
        }
    }

    private func tipRow(_ text: String) -> some View {
        HStack(alignment: .top, spacing: T3Spacing.sm) {
            Circle().fill(T3Color.primary).frame(width: 4, height: 4).padding(.top, 6)
            Text(text)
        }
    }

    private var canConnect: Bool {
        let trimmedURL = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmedURL), url.scheme != nil, url.host != nil else {
            return false
        }
        return !pairingToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func pastePairingLink() {
        guard let raw = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            errorMessage = "剪贴板为空"
            return
        }
        applyScannedCode(raw, autoConnect: false)
    }

    private func applyScannedCode(_ raw: String, autoConnect: Bool = true) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = PairingFlow.parsePairingURL(trimmed) {
            serverURL = PairingFlow.serverBaseURL(from: parsed.serverURL).absoluteString
            pairingToken = parsed.token
            errorMessage = nil
            if autoConnect {
                Task { await connect() }
            }
        } else if trimmed.hasPrefix("http"), let url = URL(string: trimmed) {
            serverURL = PairingFlow.serverBaseURL(from: url).absoluteString
            errorMessage = nil
        } else {
            pairingToken = trimmed
        }
    }

    private func connect() async {
        guard !isWorking else { return }
        guard let rawURL = URL(string: serverURL.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            errorMessage = "服务器地址无效"
            return
        }
        let url = PairingFlow.serverBaseURL(from: rawURL)
        let token = pairingToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            errorMessage = "请输入配对令牌"
            return
        }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }

        do {
            _ = try await PairingFlow.fetchEnvironment(serverURL: url)
            let pair = try await PairingFlow.exchangeToken(serverURL: url, oneTimeToken: token)
            await env.configure(serverURL: url, bearerToken: pair.bearerToken, name: profileName)
            if isSheetModal {
                dismiss()
            }
        } catch {
            errorMessage = ChineseLocalization.errorDescription(error)
        }
    }
}

// MARK: - QR Code Scanner Sheet (iOS 17 AVFoundation)

struct QRScannerSheet: View {
    @Environment(\.dismiss) private var dismiss
    var onScanned: (String) -> Void

    @State private var cameraAuthorized: Bool?
    @State private var scannerError: String?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if cameraAuthorized == true {
                    QRCameraPreviewRepresentable(
                        onCodeDetected: { code in
                            onScanned(code)
                        },
                        onFailure: { message in
                            scannerError = message
                        }
                    )
                    .ignoresSafeArea()

                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(Color.white.opacity(0.85), lineWidth: 2.5)
                        .frame(width: 240, height: 240)

                    VStack {
                        Spacer()
                        Text("将桌面端 T3 Code 配对二维码置于框内")
                            .font(T3Typography.callout.weight(.medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.black.opacity(0.65), in: Capsule())
                            .padding(.bottom, 40)
                    }
                } else if cameraAuthorized == false || scannerError != nil {
                    VStack(spacing: T3Spacing.md) {
                        Image(systemName: "video.slash")
                            .font(.system(size: 34))
                            .foregroundStyle(.white.opacity(0.8))
                        Text(scannerError ?? "未授予相机权限，请在系统设置中开启相机访问，或使用“粘贴配对链接”。")
                            .font(T3Typography.callout)
                            .foregroundStyle(.white.opacity(0.85))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, T3Spacing.xl)
                    }
                } else {
                    ProgressView().tint(.white)
                }
            }
            .navigationTitle("扫码配对")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(.white)
                }
            }
            .task {
                await checkCameraPermission()
            }
        }
    }

    private func checkCameraPermission() async {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            cameraAuthorized = true
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            await MainActor.run { cameraAuthorized = granted }
        default:
            cameraAuthorized = false
        }
    }
}

private struct QRCameraPreviewRepresentable: UIViewControllerRepresentable {
    var onCodeDetected: (String) -> Void
    var onFailure: (String) -> Void

    func makeUIViewController(context: Context) -> QRScannerViewController {
        let vc = QRScannerViewController()
        vc.onCodeDetected = onCodeDetected
        vc.onFailure = onFailure
        return vc
    }

    func updateUIViewController(_ uiViewController: QRScannerViewController, context: Context) {}
}

final class QRScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCodeDetected: ((String) -> Void)?
    var onFailure: ((String) -> Void)?

    private let captureSession = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var hasDeliveredCode = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        guard let videoCaptureDevice = AVCaptureDevice.default(for: .video),
              let videoInput = try? AVCaptureDeviceInput(device: videoCaptureDevice),
              captureSession.canAddInput(videoInput) else {
            onFailure?("当前设备无可用相机，请复制配对链接后粘贴。")
            return
        }
        captureSession.addInput(videoInput)

        let metadataOutput = AVCaptureMetadataOutput()
        guard captureSession.canAddOutput(metadataOutput) else {
            onFailure?("无法初始化二维码识别器。")
            return
        }
        captureSession.addOutput(metadataOutput)
        metadataOutput.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
        metadataOutput.metadataObjectTypes = [.qr]

        let preview = AVCaptureVideoPreviewLayer(session: captureSession)
        preview.frame = view.layer.bounds
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
        previewLayer = preview

        let session = captureSession
        DispatchQueue.global(qos: .userInitiated).async {
            session.startRunning()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.layer.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let session = captureSession
        if session.isRunning {
            DispatchQueue.global(qos: .userInitiated).async {
                session.stopRunning()
            }
        }
    }

    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput,
                                    didOutput metadataObjects: [AVMetadataObject],
                                    from connection: AVCaptureConnection) {
        guard let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let stringValue = readable.stringValue,
              !stringValue.isEmpty else { return }
        Task { @MainActor [weak self] in
            guard let self, !self.hasDeliveredCode else { return }
            self.hasDeliveredCode = true
            let generator = UINotificationFeedbackGenerator()
            generator.notificationOccurred(.success)
            self.captureSession.stopRunning()
            self.onCodeDetected?(stringValue)
        }
    }
}
