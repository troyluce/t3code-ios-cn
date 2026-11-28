import Foundation
import SwiftUI

struct ModelPickerSheet: View {
    let providers: [ServerProvider]
    let currentSelection: ModelSelection?
    let accentColor: Color
    var currentInteractionMode: ProviderInteractionMode? = nil
    var currentRuntimeMode: RuntimeMode? = nil
    var onUpdateInteractionMode: ((ProviderInteractionMode) -> Void)? = nil
    var onUpdateRuntimeMode: ((RuntimeMode) -> Void)? = nil
    var onSelectSelection: ((ServerProvider, ModelSelection) -> Void)? = nil
    let onSelect: (ServerProvider, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedProviderId: ProviderInstanceID?
    @State private var searchQuery: String = ""
    @State private var favoriteIDs: Set<String> = FavoriteModelsStore.load()
    @State private var optionValues: [String: ProviderOptionValue] = [:]
    @State private var interactionModeDraft: ProviderInteractionMode = .default
    @State private var runtimeModeDraft: RuntimeMode = .fullAccess

    private var usableProviders: [ServerProvider] {
        providers
            .filter(\.isUsable)
            .sorted {
                let brandCmp = $0.brandDisplayName.localizedCaseInsensitiveCompare($1.brandDisplayName)
                if brandCmp != .orderedSame { return brandCmp == .orderedAscending }
                return $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending
            }
    }

    private var selectedProvider: ServerProvider? {
        guard let id = selectedProviderId else { return nil }
        return usableProviders.first { $0.instanceId == id }
    }

    private var activeOptionDescriptors: [ProviderOptionDescriptorModel] {
        guard let current = currentSelection,
              let prov = usableProviders.first(where: { $0.instanceId == current.instanceId }) else {
            return selectedProvider?.optionDescriptors ?? []
        }
        return prov.resolvedOptionDescriptors(for: current.model)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                providerSelector
                Divider().overlay(T3Color.separator)
                ScrollView {
                    VStack(alignment: .leading, spacing: T3Spacing.lg) {
                        if onUpdateInteractionMode != nil || onUpdateRuntimeMode != nil || !activeOptionDescriptors.isEmpty {
                            sessionOptionsCard
                                .padding(.horizontal, T3Spacing.lg)
                        }

                        if !favoriteEntries.isEmpty && searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            favoritesSection
                        }

                        modelsSection
                    }
                    .padding(.vertical, T3Spacing.md)
                }
            }
            .background(T3Color.surfaceGrouped)
            .searchable(text: $searchQuery, prompt: "搜索模型名称或服务商…")
            .navigationTitle("会话模型与参数")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        commitPendingOptionsIfNeeded()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .task {
                if selectedProviderId == nil {
                    selectedProviderId = currentSelection?.instanceId ?? usableProviders.first?.instanceId
                }
                if let currentInteractionMode { interactionModeDraft = currentInteractionMode }
                if let currentRuntimeMode { runtimeModeDraft = currentRuntimeMode }
                if let opts = currentSelection?.options {
                    var map: [String: ProviderOptionValue] = [:]
                    for o in opts { map[o.id] = o.value }
                    optionValues = map
                }
            }
        }
    }

    private var sessionOptionsCard: some View {
        T3Style.Card(padding: T3Spacing.md) {
            VStack(alignment: .leading, spacing: T3Spacing.md) {
                if onUpdateInteractionMode != nil {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("交互模式")
                            .font(T3Typography.caption)
                            .foregroundStyle(T3Color.textSecondary)
                        Picker("交互模式", selection: $interactionModeDraft) {
                            ForEach(ProviderInteractionMode.allCases) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: interactionModeDraft) { _, newValue in
                            onUpdateInteractionMode?(newValue)
                        }
                    }
                }

                if onUpdateRuntimeMode != nil {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("执行权限")
                            .font(T3Typography.caption)
                            .foregroundStyle(T3Color.textSecondary)
                        Picker("执行权限", selection: $runtimeModeDraft) {
                            ForEach(RuntimeMode.allCases) { mode in
                                Text(mode.shortLabel).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: runtimeModeDraft) { _, newValue in
                            onUpdateRuntimeMode?(newValue)
                        }
                    }
                }

                ForEach(activeOptionDescriptors) { descriptor in
                    Divider().overlay(T3Color.separator)
                    optionControl(for: descriptor)
                }
            }
        }
    }

    @ViewBuilder
    private func optionControl(for descriptor: ProviderOptionDescriptorModel) -> some View {
        if descriptor.type == "boolean" {
            let currentBool: Bool = {
                if case .bool(let b) = optionValues[descriptor.id] { return b }
                return descriptor.currentBoolValue ?? false
            }()
            Toggle(isOn: Binding(
                get: { currentBool },
                set: { newVal in
                    optionValues[descriptor.id] = .bool(newVal)
                    commitPendingOptionsIfNeeded()
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(descriptor.label)
                        .font(T3Typography.callout)
                        .foregroundStyle(T3Color.textPrimary)
                    if let desc = descriptor.description {
                        Text(desc)
                            .font(T3Typography.caption)
                            .foregroundStyle(T3Color.textTertiary)
                    }
                }
            }
            .tint(accentColor)
        } else if let choices = descriptor.options, !choices.isEmpty {
            let selectedChoice: String = {
                if case .string(let s) = optionValues[descriptor.id] { return s }
                return descriptor.currentStringValue
                    ?? choices.first(where: { $0.isDefault == true })?.id
                    ?? choices.first?.id
                    ?? ""
            }()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(descriptor.label)
                        .font(T3Typography.callout)
                        .foregroundStyle(T3Color.textPrimary)
                    if let desc = descriptor.description {
                        Text(desc)
                            .font(T3Typography.caption)
                            .foregroundStyle(T3Color.textTertiary)
                    }
                }
                Spacer()
                Menu {
                    ForEach(choices) { choice in
                        Button {
                            optionValues[descriptor.id] = .string(choice.id)
                            commitPendingOptionsIfNeeded()
                        } label: {
                            if choice.id == selectedChoice {
                                Label(choice.label, systemImage: "checkmark")
                            } else {
                                Text(choice.label)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(choices.first(where: { $0.id == selectedChoice })?.label ?? selectedChoice)
                            .font(T3Typography.footnote.weight(.semibold))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(T3Color.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(T3Color.surfaceMuted, in: Capsule())
                }
            }
        }
    }

    private func commitPendingOptionsIfNeeded() {
        guard let current = currentSelection,
              let prov = usableProviders.first(where: { $0.instanceId == current.instanceId }) else { return }
        let opts = optionValues.map { ProviderOptionSelection(id: $0.key, value: $0.value) }
            .sorted { $0.id < $1.id }
        let updated = ModelSelection(
            instanceId: prov.instanceId,
            model: current.model,
            options: opts.isEmpty ? nil : opts
        )
        onSelectSelection?(prov, updated)
    }

    private var providerSelector: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: T3Spacing.sm) {
                Button {
                    selectedProviderId = nil
                } label: {
                    Text("全部")
                        .font(.system(size: 13, weight: selectedProviderId == nil ? .semibold : .medium))
                        .foregroundStyle(selectedProviderId == nil ? accentColor : T3Color.textSecondary)
                        .padding(.horizontal, T3Spacing.md)
                        .padding(.vertical, T3Spacing.sm)
                        .background(selectedProviderId == nil ? accentColor.opacity(0.14) : T3Color.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                                .stroke(selectedProviderId == nil ? accentColor.opacity(0.4) : T3Color.separator, lineWidth: 0.6)
                        )
                }
                .buttonStyle(.plain)

                ForEach(usableProviders) { provider in
                    providerChip(provider)
                }
            }
            .padding(.horizontal, T3Spacing.lg)
            .padding(.vertical, T3Spacing.sm)
        }
    }

    private func providerChip(_ provider: ServerProvider) -> some View {
        let isSelected = selectedProviderId == provider.instanceId
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                selectedProviderId = provider.instanceId
            }
        } label: {
            HStack(spacing: 6) {
                ProviderIcon(driver: provider.driver, size: 14)
                VStack(alignment: .leading, spacing: 1) {
                    Text(provider.brandDisplayName)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    Text(provider.label)
                        .font(.system(size: 10))
                        .foregroundStyle(T3Color.textTertiary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, T3Spacing.md)
            .padding(.vertical, T3Spacing.sm)
            .background(isSelected ? accentColor.opacity(0.14) : T3Color.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: T3Radius.md, style: .continuous)
                    .stroke(isSelected ? accentColor.opacity(0.40) : T3Color.separator,
                            lineWidth: isSelected ? 1 : 0.5)
            )
        }
        .buttonStyle(.plain)
    }

    private var favoriteEntries: [ModelCatalogEntry] {
        ModelCatalogEntry.sortedCatalog(providers: usableProviders).filter { favoriteIDs.contains($0.id) }
    }

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: T3Spacing.xs) {
            Text("收藏模型")
                .font(T3Typography.caption)
                .foregroundStyle(T3Color.textTertiary)
                .padding(.horizontal, T3Spacing.lg)
            VStack(spacing: 0) {
                ForEach(favoriteEntries) { entry in
                    modelRow(entry)
                    if entry.id != favoriteEntries.last?.id {
                        Divider().overlay(T3Color.separator).padding(.leading, T3Spacing.lg)
                    }
                }
            }
            .background(T3Color.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: T3Radius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: T3Radius.lg, style: .continuous)
                    .stroke(T3Color.separator, lineWidth: 0.5)
            )
            .padding(.horizontal, T3Spacing.lg)
        }
    }

    @ViewBuilder
    private var modelsSection: some View {
        let targetProviders = selectedProvider.map { [$0] } ?? usableProviders
        let rawSections = ModelCatalogSection.grouped(providers: targetProviders)
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filteredSections: [ModelCatalogSection] = rawSections.compactMap { sec in
            guard !query.isEmpty else { return sec }
            let matched = sec.entries.filter {
                $0.model.label.localizedCaseInsensitiveContains(query)
                    || $0.model.slug.localizedCaseInsensitiveContains(query)
                    || $0.provider.label.localizedCaseInsensitiveContains(query)
                    || $0.provider.brandDisplayName.localizedCaseInsensitiveContains(query)
            }
            guard !matched.isEmpty else { return nil }
            return ModelCatalogSection(
                sectionId: sec.sectionId,
                provider: sec.provider,
                entries: matched,
                headerSuffix: sec.headerSuffix
            )
        }

        if filteredSections.isEmpty {
            VStack(spacing: T3Spacing.md) {
                Image(systemName: "sparkles")
                    .font(.largeTitle)
                    .foregroundStyle(T3Color.textTertiary)
                Text("暂无匹配模型")
                    .font(T3Typography.callout)
                    .foregroundStyle(T3Color.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, T3Spacing.xxl)
        } else {
            ForEach(filteredSections) { section in
                VStack(alignment: .leading, spacing: T3Spacing.xs) {
                    Text(section.headerTitle)
                        .font(T3Typography.caption)
                        .foregroundStyle(T3Color.textTertiary)
                        .padding(.horizontal, T3Spacing.lg)
                    VStack(spacing: 0) {
                        ForEach(section.entries) { entry in
                            modelRow(entry)
                            if entry.id != section.entries.last?.id {
                                Divider().overlay(T3Color.separator).padding(.leading, T3Spacing.lg)
                            }
                        }
                    }
                    .background(T3Color.surfaceElevated)
                    .clipShape(RoundedRectangle(cornerRadius: T3Radius.lg, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: T3Radius.lg, style: .continuous)
                            .stroke(T3Color.separator, lineWidth: 0.5)
                    )
                    .padding(.horizontal, T3Spacing.lg)
                }
            }
        }
    }

    private func modelRow(_ entry: ModelCatalogEntry) -> some View {
        let isFav = favoriteIDs.contains(entry.id)
        return HStack(spacing: T3Spacing.sm) {
            Button {
                let opts = optionValues.map { ProviderOptionSelection(id: $0.key, value: $0.value) }
                    .sorted { $0.id < $1.id }
                let selection = ModelSelection(
                    instanceId: entry.provider.instanceId,
                    model: entry.model.slug,
                    options: opts.isEmpty ? nil : opts
                )
                onSelectSelection?(entry.provider, selection)
                onSelect(entry.provider, entry.model.slug)
                dismiss()
            } label: {
                HStack(spacing: T3Spacing.md) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.model.label)
                            .font(T3Typography.body)
                            .foregroundStyle(T3Color.textPrimary)
                        HStack(spacing: 5) {
                            ProviderIcon(driver: entry.provider.driver, size: 11)
                            Text(entry.pickerSubtitle)
                                .font(T3Typography.caption)
                                .foregroundStyle(T3Color.textTertiary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: T3Spacing.sm)
                    if isSelected(entry) {
                        Image(systemName: "checkmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(accentColor)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                favoriteIDs = FavoriteModelsStore.toggle(entry.id)
            } label: {
                Image(systemName: isFav ? "star.fill" : "star")
                    .font(.system(size: 14))
                    .foregroundStyle(isFav ? T3Color.warning : T3Color.textTertiary)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isFav ? "取消收藏" : "收藏模型")
        }
        .padding(.horizontal, T3Spacing.lg)
        .padding(.vertical, T3Spacing.sm + 2)
    }

    private func isSelected(_ entry: ModelCatalogEntry) -> Bool {
        guard let current = currentSelection else { return false }
        return current.instanceId == entry.provider.instanceId
            && current.model == entry.model.slug
    }
}
