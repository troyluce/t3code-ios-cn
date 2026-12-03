import CoreGraphics
import Foundation
import Photos
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Thread-Safe One-Shot Continuation Gate (@Sendable Closure Safe)

private final class ContinuationOnceGate: @unchecked Sendable {
    private let lock = NSLock()
    private var consumed = false

    func tryConsume() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !consumed else { return false }
        consumed = true
        return true
    }
}

// MARK: - Album Descriptor for In-Process Photo Library Picker

struct T3PhotoAlbumOption: Identifiable, Hashable {
    let id: String
    let title: String
    let count: Int
    let collection: PHAssetCollection?

    static func == (lhs: T3PhotoAlbumOption, rhs: T3PhotoAlbumOption) -> Bool {
        lhs.id == rhs.id && lhs.count == rhs.count
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(count)
    }
}

// MARK: - Resilient In-Process Photo Library Sheet (Works 100% on iOS 17+ & TrollStore without XPC Failure)

struct T3PhotoPickerSheet: View {
    @Environment(\.dismiss) private var dismiss

    let maxSelectionCount: Int
    let onFinishPicking: ([LocalAttachment]) -> Void

    @State private var authStatus: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @State private var albums: [T3PhotoAlbumOption] = []
    @State private var selectedAlbumID: String = "__all__"
    @State private var assets: [PHAsset] = []
    @State private var selectedIdentifiers: [String] = []
    @State private var isExporting: Bool = false
    @State private var exportError: String?
    @State private var showSystemPHPicker: Bool = false

    private let gridColumns: [GridItem] = [
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2),
        GridItem(.flexible(), spacing: 2)
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                T3Color.surfaceGrouped.ignoresSafeArea()

                switch authStatus {
                case .authorized, .limited:
                    authorizedLibraryBody
                case .notDetermined:
                    VStack(spacing: T3Spacing.md) {
                        ProgressView()
                        Text("正在请求相册访问权限…")
                            .font(T3Typography.callout)
                            .foregroundStyle(T3Color.textSecondary)
                    }
                case .denied, .restricted:
                    permissionDeniedBody
                @unknown default:
                    permissionDeniedBody
                }

                if isExporting {
                    Color.black.opacity(0.35).ignoresSafeArea()
                    VStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.regular)
                            .tint(.white)
                        Text("正在读取所选照片…")
                            .font(T3Typography.callout.weight(.medium))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 18)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            .navigationTitle(currentAlbumTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(isExporting)
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !albums.isEmpty && (authStatus == .authorized || authStatus == .limited) {
                        Menu {
                            ForEach(albums) { album in
                                Button {
                                    selectedAlbumID = album.id
                                    reloadAssets(for: album)
                                } label: {
                                    if selectedAlbumID == album.id {
                                        Label("\(album.title) (\(album.count))", systemImage: "checkmark")
                                    } else {
                                        Text("\(album.title) (\(album.count))")
                                    }
                                }
                            }

                            Divider()

                            if authStatus == .limited {
                                Button {
                                    presentLimitedLibrarySelector()
                                } label: {
                                    Label("添加更多可访问照片…", systemImage: "plus.rectangle.on.rectangle")
                                }
                            }

                            Button {
                                showSystemPHPicker = true
                            } label: {
                                Label("使用系统选图器打开", systemImage: "photo.stack")
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "rectangle.stack")
                                Text("相簿")
                            }
                            .font(T3Typography.footnote.weight(.medium))
                        }
                        .disabled(isExporting)
                    }

                    Button {
                        Task { await confirmSelection() }
                    } label: {
                        Text(selectedIdentifiers.isEmpty ? "添加" : "添加(\(selectedIdentifiers.count))")
                            .fontWeight(.semibold)
                    }
                    .disabled(selectedIdentifiers.isEmpty || isExporting)
                }
            }
            .task {
                await checkPermissionAndLoad()
            }
            .sheet(isPresented: $showSystemPHPicker) {
                T3SystemPHPickerRepresentable(maxSelectionCount: maxSelectionCount) { picked in
                    if !picked.isEmpty {
                        onFinishPicking(picked)
                        dismiss()
                    }
                }
                .ignoresSafeArea()
            }
        }
    }

    private var currentAlbumTitle: String {
        albums.first(where: { $0.id == selectedAlbumID })?.title ?? "选择照片"
    }

    @ViewBuilder
    private var authorizedLibraryBody: some View {
        VStack(spacing: 0) {
            if authStatus == .limited {
                HStack(spacing: 8) {
                    Image(systemName: "photo.badge.plus")
                        .font(.caption)
                        .foregroundStyle(T3Color.primary)
                    Text("当前仅授权访问部分照片")
                        .font(T3Typography.caption)
                        .foregroundStyle(T3Color.textSecondary)
                    Spacer()
                    Button("选择更多") {
                        presentLimitedLibrarySelector()
                    }
                    .font(T3Typography.caption.weight(.semibold))
                    .foregroundStyle(T3Color.primary)
                }
                .padding(.horizontal, T3Spacing.md)
                .padding(.vertical, 8)
                .background(T3Color.primary.opacity(0.08))
            }

            if let exportError {
                Text(exportError)
                    .font(T3Typography.caption)
                    .foregroundStyle(T3Color.danger)
                    .padding(.horizontal, T3Spacing.md)
                    .padding(.vertical, 6)
            }

            if assets.isEmpty {
                VStack(spacing: T3Spacing.md) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 42))
                        .foregroundStyle(T3Color.textTertiary)
                    Text("当前相簿暂无图片")
                        .font(T3Typography.bodyEmphasis)
                        .foregroundStyle(T3Color.textSecondary)
                    if authStatus == .limited {
                        Button("添加可访问的照片") {
                            presentLimitedLibrarySelector()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    Button("尝试打开系统选图器") {
                        showSystemPHPicker = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: gridColumns, spacing: 2) {
                        ForEach(assets, id: \.localIdentifier) { asset in
                            let selectionIndex = selectedIdentifiers.firstIndex(of: asset.localIdentifier)
                            T3PhotoGridThumbnailCell(
                                asset: asset,
                                selectionOrder: selectionIndex.map { $0 + 1 },
                                isDisabled: selectionIndex == nil && selectedIdentifiers.count >= maxSelectionCount
                            ) {
                                toggleSelection(for: asset.localIdentifier)
                            }
                        }
                    }
                    .padding(.bottom, T3Spacing.xl)
                }
            }
        }
    }

    private var permissionDeniedBody: some View {
        VStack(spacing: T3Spacing.md) {
            Image(systemName: "photo.lock")
                .font(.system(size: 44))
                .foregroundStyle(T3Color.warning)

            Text("需要相册访问权限")
                .font(T3Typography.headline)
                .foregroundStyle(T3Color.textPrimary)

            Text("请在系统设置中允许“T3 Code 中文”访问照片，或点击下方按钮尝试系统选图器。")
                .font(T3Typography.footnote)
                .foregroundStyle(T3Color.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, T3Spacing.xl)

            HStack(spacing: T3Spacing.md) {
                Button("前往系统设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(.borderedProminent)

                Button("系统选图器") {
                    showSystemPHPicker = true
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(T3Spacing.xl)
    }

    private func toggleSelection(for id: String) {
        if let idx = selectedIdentifiers.firstIndex(of: id) {
            selectedIdentifiers.remove(at: idx)
        } else if selectedIdentifiers.count < maxSelectionCount {
            selectedIdentifiers.append(id)
        }
    }

    private func checkPermissionAndLoad() async {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        let resolved: PHAuthorizationStatus
        if current == .notDetermined {
            resolved = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        } else {
            resolved = current
        }
        await MainActor.run {
            authStatus = resolved
            if resolved == .authorized || resolved == .limited {
                loadAlbumsAndAssets()
            }
        }
    }

    private func loadAlbumsAndAssets() {
        var builtAlbums: [T3PhotoAlbumOption] = []

        let allOpts = PHFetchOptions()
        allOpts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let allPhotos = PHAsset.fetchAssets(with: .image, options: allOpts)
        let allOption = T3PhotoAlbumOption(
            id: "__all__",
            title: "最近照片",
            count: allPhotos.count,
            collection: nil
        )
        builtAlbums.append(allOption)

        let smartSubtypes: [(PHAssetCollectionSubtype, String)] = [
            (.smartAlbumFavorites, "个人收藏"),
            (.smartAlbumScreenshots, "截屏"),
            (.smartAlbumSelfPortraits, "自拍"),
            (.smartAlbumPanoramas, "全景照片")
        ]
        for (subtype, fallbackTitle) in smartSubtypes {
            let cols = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: subtype, options: nil)
            cols.enumerateObjects { col, _, _ in
                let count = PHAsset.fetchAssets(in: col, options: nil).count
                if count > 0 {
                    builtAlbums.append(T3PhotoAlbumOption(
                        id: col.localIdentifier,
                        title: col.localizedTitle ?? fallbackTitle,
                        count: count,
                        collection: col
                    ))
                }
            }
        }

        let userCols = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        userCols.enumerateObjects { col, _, _ in
            let opts = PHFetchOptions()
            opts.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
            let count = PHAsset.fetchAssets(in: col, options: opts).count
            if count > 0 {
                builtAlbums.append(T3PhotoAlbumOption(
                    id: col.localIdentifier,
                    title: col.localizedTitle ?? "相簿",
                    count: count,
                    collection: col
                ))
            }
        }

        albums = builtAlbums
        if let active = builtAlbums.first(where: { $0.id == selectedAlbumID }) ?? builtAlbums.first {
            selectedAlbumID = active.id
            reloadAssets(for: active)
        }
    }

    private func reloadAssets(for album: T3PhotoAlbumOption) {
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let fetchResult: PHFetchResult<PHAsset>
        if let col = album.collection {
            opts.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
            fetchResult = PHAsset.fetchAssets(in: col, options: opts)
        } else {
            fetchResult = PHAsset.fetchAssets(with: .image, options: opts)
        }

        var list: [PHAsset] = []
        let cap = min(fetchResult.count, 1500)
        list.reserveCapacity(cap)
        for i in 0..<cap {
            list.append(fetchResult.object(at: i))
        }
        assets = list
    }

    private func presentLimitedLibrarySelector() {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let root = scene.windows.first(where: \.isKeyWindow)?.rootViewController ?? scene.windows.first?.rootViewController else {
            return
        }
        var top = root
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: top) { _ in
            Task { @MainActor in
                loadAlbumsAndAssets()
            }
        }
    }

    private func confirmSelection() async {
        guard !selectedIdentifiers.isEmpty else { return }
        await MainActor.run {
            isExporting = true
            exportError = nil
        }

        let fetch = PHAsset.fetchAssets(withLocalIdentifiers: selectedIdentifiers, options: nil)
        var byID: [String: PHAsset] = [:]
        fetch.enumerateObjects { asset, _, _ in
            byID[asset.localIdentifier] = asset
        }

        var exported: [LocalAttachment] = []
        for id in selectedIdentifiers {
            guard let asset = byID[id] else { continue }
            if let item = await Self.exportNormalizedAttachment(from: asset) {
                exported.append(item)
            }
            if exported.count >= maxSelectionCount { break }
        }

        await MainActor.run {
            isExporting = false
            if exported.isEmpty {
                exportError = "无法读取所选照片（若为 iCloud 云端照片请检查网络连接后重试）。"
            } else {
                onFinishPicking(exported)
                dismiss()
            }
        }
    }

    private static func exportNormalizedAttachment(from asset: PHAsset) async -> LocalAttachment? {
        let rawResult: (data: Data, uti: String?)? = await withCheckedContinuation { continuation in
            let gate = ContinuationOnceGate()
            let opts = PHImageRequestOptions()
            opts.isNetworkAccessAllowed = true
            opts.deliveryMode = .highQualityFormat
            opts.version = .current
            opts.isSynchronous = false

            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: opts) { data, dataUTI, _, _ in
                guard gate.tryConsume() else { return }
                if let data, !data.isEmpty {
                    continuation.resume(returning: (data, dataUTI))
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }

        if let rawResult {
            let mime = rawResult.uti.flatMap { UTType($0)?.preferredMIMEType }
            if let normalized = LocalAttachment.makeNormalized(from: rawResult.data, suggestedMIME: mime) {
                return normalized
            }
        }

        // Fallback via rendered UIImage JPEG bytes if raw data UTI could not be decoded directly
        let fallbackJPEG: Data? = await withCheckedContinuation { continuation in
            let gate = ContinuationOnceGate()
            let opts = PHImageRequestOptions()
            opts.isNetworkAccessAllowed = true
            opts.deliveryMode = .highQualityFormat
            opts.isSynchronous = false
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: 2400, height: 2400),
                contentMode: .aspectFit,
                options: opts
            ) { image, info in
                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                guard !isDegraded, gate.tryConsume() else { return }
                continuation.resume(returning: image?.jpegData(compressionQuality: 0.86))
            }
        }

        if let jpeg = fallbackJPEG {
            return LocalAttachment.makeNormalized(from: jpeg, suggestedMIME: "image/jpeg")
        }
        return nil
    }
}

// MARK: - Grid Thumbnail Cell

private struct T3PhotoGridThumbnailCell: View {
    let asset: PHAsset
    let selectionOrder: Int?
    let isDisabled: Bool
    let onTap: () -> Void

    @State private var thumbnail: UIImage?
    @State private var requestID: PHImageRequestID?

    var body: some View {
        Button(action: onTap) {
            GeometryReader { geo in
                ZStack(alignment: .topTrailing) {
                    if let thumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.width)
                            .clipped()
                    } else {
                        Rectangle()
                            .fill(T3Color.surfaceMuted)
                            .frame(width: geo.size.width, height: geo.size.width)
                            .overlay {
                                Image(systemName: "photo")
                                    .font(.caption)
                                    .foregroundStyle(T3Color.textTertiary)
                            }
                    }

                    if let order = selectionOrder {
                        Rectangle()
                            .fill(Color.black.opacity(0.22))
                        ZStack {
                            Circle()
                                .fill(T3Color.primary)
                                .frame(width: 24, height: 24)
                            Text("\(order)")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        .overlay(Circle().stroke(.white, lineWidth: 1.5))
                        .padding(6)
                    } else {
                        Circle()
                            .fill(Color.black.opacity(0.28))
                            .frame(width: 22, height: 22)
                            .overlay(Circle().stroke(.white.opacity(0.85), lineWidth: 1.5))
                            .padding(6)
                    }
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .opacity(isDisabled ? 0.45 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onAppear {
            loadThumbnail()
        }
        .onDisappear {
            if let req = requestID {
                PHImageManager.default().cancelImageRequest(req)
                requestID = nil
            }
        }
    }

    private func loadThumbnail() {
        guard thumbnail == nil else { return }
        let opts = PHImageRequestOptions()
        opts.deliveryMode = .opportunistic
        opts.resizeMode = .fast
        opts.isNetworkAccessAllowed = true
        let side = CGFloat(260)
        requestID = PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: side, height: side),
            contentMode: .aspectFill,
            options: opts
        ) { image, _ in
            if let image {
                Task { @MainActor in
                    thumbnail = image
                }
            }
        }
    }
}

// MARK: - Secondary System PHPickerViewController Wrapper

struct T3SystemPHPickerRepresentable: UIViewControllerRepresentable {
    let maxSelectionCount: Int
    let onPicked: ([LocalAttachment]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(maxSelectionCount: maxSelectionCount, onPicked: onPicked)
    }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .images
        config.selectionLimit = maxSelectionCount
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let maxSelectionCount: Int
        let onPicked: ([LocalAttachment]) -> Void

        init(maxSelectionCount: Int, onPicked: @escaping ([LocalAttachment]) -> Void) {
            self.maxSelectionCount = maxSelectionCount
            self.onPicked = onPicked
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard !results.isEmpty else {
                onPicked([])
                return
            }
            let providers = results.prefix(maxSelectionCount).map(\.itemProvider)
            let callback = onPicked
            Task { @MainActor in
                var loaded: [LocalAttachment] = []
                for provider in providers {
                    if let item = await Self.loadFromItemProvider(provider) {
                        loaded.append(item)
                    }
                }
                callback(loaded)
            }
        }

        @MainActor
        private static func loadFromItemProvider(_ provider: NSItemProvider) async -> LocalAttachment? {
            let typeID = provider.registeredTypeIdentifiers.first {
                UTType($0)?.conforms(to: .image) == true
            } ?? UTType.image.identifier

            let rawData: Data? = await withCheckedContinuation { continuation in
                let gate = ContinuationOnceGate()
                provider.loadDataRepresentation(forTypeIdentifier: typeID) { data, _ in
                    guard gate.tryConsume() else { return }
                    continuation.resume(returning: data)
                }
            }
            if let rawData, !rawData.isEmpty {
                let mime = UTType(typeID)?.preferredMIMEType
                if let normalized = LocalAttachment.makeNormalized(from: rawData, suggestedMIME: mime) {
                    return normalized
                }
            }

            let fallbackJPEG: Data? = await withCheckedContinuation { continuation in
                let gate = ContinuationOnceGate()
                if provider.canLoadObject(ofClass: UIImage.self) {
                    provider.loadObject(ofClass: UIImage.self) { obj, _ in
                        guard gate.tryConsume() else { return }
                        let jpeg = (obj as? UIImage)?.jpegData(compressionQuality: 0.86)
                        continuation.resume(returning: jpeg)
                    }
                } else if gate.tryConsume() {
                    continuation.resume(returning: nil)
                }
            }
            if let jpeg = fallbackJPEG {
                return LocalAttachment.makeNormalized(from: jpeg, suggestedMIME: "image/jpeg")
            }
            return nil
        }
    }
}

// MARK: - Camera Capture Sheet (Take Photo Directly to Send / Annotate)

struct T3CameraCaptureSheet: UIViewControllerRepresentable {
    let onCaptured: (LocalAttachment) -> Void
    @Environment(\.dismiss) private var dismiss

    static var isCameraAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onCaptured: onCaptured, onCancel: { dismiss() })
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.image.identifier]
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let onCaptured: (LocalAttachment) -> Void
        let onCancel: () -> Void

        init(onCaptured: @escaping (LocalAttachment) -> Void, onCancel: @escaping () -> Void) {
            self.onCaptured = onCaptured
            self.onCancel = onCancel
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onCancel()
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let uiImage = (info[.editedImage] as? UIImage) ?? (info[.originalImage] as? UIImage),
               let jpeg = uiImage.jpegData(compressionQuality: 0.86),
               let attachment = LocalAttachment.makeNormalized(from: jpeg, suggestedMIME: "image/jpeg") {
                onCaptured(attachment)
            }
            onCancel()
        }
    }
}
