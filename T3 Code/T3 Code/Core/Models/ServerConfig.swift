import Foundation

struct ServerRuntimeConfig: Decodable, Sendable {
    let providers: [ServerProvider]
    let usageLimitSources: [ServerUsageLimitSource]?
    let hostPressure: ServerHostPressurePayload?

    private enum CodingKeys: String, CodingKey {
        case providers, usageLimitSources, hostPressure
    }

    init(providers: [ServerProvider],
         usageLimitSources: [ServerUsageLimitSource]? = nil,
         hostPressure: ServerHostPressurePayload? = nil) {
        self.providers = providers
        self.usageLimitSources = usageLimitSources
        self.hostPressure = hostPressure
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        providers = (try? c.decode([ServerProvider].self, forKey: .providers)) ?? []
        usageLimitSources = try? c.decodeIfPresent([ServerUsageLimitSource].self, forKey: .usageLimitSources)
        hostPressure = try? c.decodeIfPresent(ServerHostPressurePayload.self, forKey: .hostPressure)
    }
}

struct ServerHostPressurePayload: Decodable, Hashable, Sendable {
    struct HeavyAgent: Decodable, Hashable, Sendable {
        let agent: String
    }
    let memory: String?
    let cpu: String?
    let io: String?
    let disk: String?
    let diskFreeBytes: Int64?
    let heaviestAgents: [HeavyAgent]?

    var asModel: HostPressureModel {
        HostPressureModel(
            memory: memory ?? "none",
            cpu: cpu ?? "none",
            io: io ?? "none",
            disk: disk ?? "none",
            diskFreeBytes: diskFreeBytes,
            heaviestAgentNames: (heaviestAgents ?? []).map(\.agent)
        )
    }
}

struct ServerUsageWindowPayload: Decodable, Hashable, Sendable {
    let id: String
    let kind: String?
    let label: String
    let usedPercent: Double
    let resetsAt: String?

    var asModel: ProviderUsageWindowModel {
        ProviderUsageWindowModel(
            id: id,
            kind: kind ?? "other",
            label: label,
            usedPercent: usedPercent,
            resetsAt: resetsAt.flatMap(ISO8601Decoder.parse)
        )
    }
}

struct ServerProviderUsageLimitsPayload: Decodable, Hashable, Sendable {
    struct UnavailableInfo: Decodable, Hashable, Sendable {
        let reason: String?
        let message: String?
    }
    let checkedAt: String?
    let windows: [ServerUsageWindowPayload]?
    let needsUsageAccess: Bool?
    let unavailable: UnavailableInfo?
}

struct ServerUsageLimitSource: Decodable, Hashable, Sendable {
    struct AccountPayload: Decodable, Hashable, Sendable {
        let id: String
        let driver: String?
        let email: String?
        let plan: String?
        let usageLimits: ServerProviderUsageLimitsPayload?
    }
    let id: String
    let label: String
    let accounts: [AccountPayload]?
}

struct ProviderOptionChoiceDescriptor: Decodable, Hashable, Identifiable, Sendable {
    let id: String
    let label: String
    let description: String?
    let isDefault: Bool?
}

struct ProviderOptionDescriptorModel: Decodable, Hashable, Identifiable, Sendable {
    let id: String
    let label: String
    let description: String?
    let type: String // "select" | "boolean"
    let options: [ProviderOptionChoiceDescriptor]?
    let currentStringValue: String?
    let currentBoolValue: Bool?
    let role: String?

    private enum CodingKeys: String, CodingKey {
        case id, label, description, type, options, currentValue, role
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = try c.decode(String.self, forKey: .label)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        type = (try? c.decode(String.self, forKey: .type)) ?? "select"
        options = try? c.decodeIfPresent([ProviderOptionChoiceDescriptor].self, forKey: .options)
        currentStringValue = try? c.decodeIfPresent(String.self, forKey: .currentValue)
        currentBoolValue = try? c.decodeIfPresent(Bool.self, forKey: .currentValue)
        role = try? c.decodeIfPresent(String.self, forKey: .role)
    }
}

struct ServerProvider: Decodable, Hashable, Identifiable, Sendable {
    let instanceId: ProviderInstanceID
    let driver: String
    let displayName: String?
    let enabled: Bool
    let installed: Bool
    let status: String
    let auth: ServerProviderAuth
    let models: [ServerProviderModel]
    let showInteractionModeToggle: Bool?
    let optionDescriptors: [ProviderOptionDescriptorModel]
    let usageLimits: ServerProviderUsageLimitsPayload?
    let allowUsageAccess: Bool?

    var id: ProviderInstanceID { instanceId }

    var isUsable: Bool {
        enabled && installed && auth.status != "unauthenticated"
    }

    var label: String {
        displayName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? displayName!
            : driver.providerDisplayName
    }

    private enum CodingKeys: String, CodingKey {
        case instanceId, driver, displayName, enabled, installed, status, auth, models
        case showInteractionModeToggle, options, optionDescriptors, usageLimits, allowUsageAccess
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        instanceId = try c.decode(ProviderInstanceID.self, forKey: .instanceId)
        driver = (try? c.decode(String.self, forKey: .driver)) ?? "codex"
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
        installed = (try? c.decode(Bool.self, forKey: .installed)) ?? true
        status = (try? c.decode(String.self, forKey: .status)) ?? "ready"
        auth = (try? c.decode(ServerProviderAuth.self, forKey: .auth))
            ?? ServerProviderAuth(status: "authenticated", label: nil, email: nil)
        models = (try? c.decode([ServerProviderModel].self, forKey: .models)) ?? []
        showInteractionModeToggle = try c.decodeIfPresent(Bool.self, forKey: .showInteractionModeToggle)
        if let opts = try? c.decodeIfPresent([ProviderOptionDescriptorModel].self, forKey: .optionDescriptors) {
            optionDescriptors = opts
        } else if let opts = try? c.decodeIfPresent([ProviderOptionDescriptorModel].self, forKey: .options) {
            optionDescriptors = opts
        } else {
            optionDescriptors = []
        }
        usageLimits = try? c.decodeIfPresent(ServerProviderUsageLimitsPayload.self, forKey: .usageLimits)
        allowUsageAccess = try? c.decodeIfPresent(Bool.self, forKey: .allowUsageAccess)
    }
}

struct ServerProviderAuth: Decodable, Hashable, Sendable {
    let status: String
    let label: String?
    let email: String?
}

struct ServerProviderModel: Decodable, Hashable, Identifiable, Sendable {
    struct CapabilitiesPayload: Decodable, Hashable, Sendable {
        let optionDescriptors: [ProviderOptionDescriptorModel]?
    }

    let slug: String
    let name: String
    let shortName: String?
    let subProvider: String?
    let isCustom: Bool
    let tier: String?
    let catalog: String?
    let bundle: String?
    let eligible: Bool?
    let optionDescriptors: [ProviderOptionDescriptorModel]

    var id: String { slug }
    var label: String { shortName ?? name }

    enum CodingKeys: String, CodingKey {
        case slug, name, shortName, subProvider, isCustom
        case tier, catalog, bundle
        case subscription, routing, channel, offer
        case eligible, available, enabled
        case capabilities, optionDescriptors
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        slug = try c.decode(String.self, forKey: .slug)
        name = (try? c.decode(String.self, forKey: .name)) ?? slug
        shortName = try c.decodeIfPresent(String.self, forKey: .shortName)
        if let raw = try c.decodeIfPresent(String.self, forKey: .subProvider)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            subProvider = raw
        } else {
            subProvider = nil
        }
        isCustom = (try? c.decodeIfPresent(Bool.self, forKey: .isCustom)) ?? false
        tier = try Self.decodeFirstString(c, keys: [.tier, .subscription, .routing, .channel, .offer])
        catalog = try c.decodeIfPresent(String.self, forKey: .catalog)
        bundle = try c.decodeIfPresent(String.self, forKey: .bundle)
        eligible = try Self.decodeFirstBool(c, keys: [.eligible, .available, .enabled])
        if let caps = try? c.decodeIfPresent(CapabilitiesPayload.self, forKey: .capabilities),
           let opts = caps.optionDescriptors {
            optionDescriptors = opts
        } else if let opts = try? c.decodeIfPresent([ProviderOptionDescriptorModel].self, forKey: .optionDescriptors) {
            optionDescriptors = opts
        } else {
            optionDescriptors = []
        }
    }

    private static func decodeFirstString(_ c: KeyedDecodingContainer<CodingKeys>, keys: [CodingKeys]) throws -> String? {
        for k in keys {
            if let v = try c.decodeIfPresent(String.self, forKey: k)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !v.isEmpty {
                return v
            }
        }
        return nil
    }

    private static func decodeFirstBool(_ c: KeyedDecodingContainer<CodingKeys>, keys: [CodingKeys]) throws -> Bool? {
        for k in keys {
            if let v = try c.decodeIfPresent(Bool.self, forKey: k) { return v }
        }
        return nil
    }
}

enum OpenCodeRoutingBucket: String, Hashable, Sendable {
    case zen
    case go
    case standard
    case other

    static func fromMetadata(tier: String?, catalog: String?, bundle: String?, subProvider: String? = nil) -> OpenCodeRoutingBucket? {
        let bits = [tier, catalog, bundle, subProvider].compactMap { $0?.lowercased() }
        for raw in bits {
            if raw.contains("zen") { return .zen }
        }
        for raw in bits {
            if raw.contains("google") { continue }
            if raw == "go"
                || raw.hasPrefix("go/")
                || raw.hasSuffix("/go")
                || raw.contains(" opencode go")
                || raw == "opencode-go" {
                return .go
            }
        }
        return nil
    }

    static func fromSlugPrefix(_ slug: String) -> OpenCodeRoutingBucket? {
        guard let slash = slug.firstIndex(of: "/") else { return nil }
        switch String(slug[..<slash]).lowercased() {
        case "zen": return .zen
        case "go": return .go
        default: return nil
        }
    }

    var sectionSuffix: String {
        switch self {
        case .zen: return "Zen"
        case .go: return "Go"
        case .standard: return "标准路由"
        case .other: return "其他"
        }
    }

    static let allCasesInOrder: [OpenCodeRoutingBucket] = [.zen, .go, .standard, .other]
}

extension ServerProviderModel {
    func opencodeRoutingBucket() -> OpenCodeRoutingBucket {
        if let fromMeta = OpenCodeRoutingBucket.fromMetadata(tier: tier, catalog: catalog, bundle: bundle, subProvider: subProvider) {
            return fromMeta
        }
        if let fromSlug = OpenCodeRoutingBucket.fromSlugPrefix(slug) {
            return fromSlug
        }
        return .standard
    }
}

extension ServerProvider {
    var defaultModel: String {
        models.first(where: { !$0.isCustom && $0.eligible != false })?.slug
            ?? models.first(where: { $0.eligible != false })?.slug
            ?? models.first?.slug
            ?? defaultModelSlug(for: driver)
    }

    func modelLabel(_ slug: String) -> String {
        models.first { $0.slug == slug }?.label ?? slug
    }

    func resolvedOptionDescriptors(for slug: String) -> [ProviderOptionDescriptorModel] {
        if let model = models.first(where: { $0.slug == slug }),
           !model.optionDescriptors.isEmpty {
            return model.optionDescriptors
        }
        return optionDescriptors
    }

    var brandDisplayName: String {
        switch driver {
        case "claudeAgent", "claude":
            return "Anthropic"
        case "cursor":
            return "Cursor"
        case "opencode":
            return "OpenCode"
        case "codex", "openaiChat", "openAIChat", "openai":
            return "OpenAI"
        case "gemini", "googleGemini", "antigravity":
            return "Google"
        case "grok":
            return "xAI"
        default:
            return driver.providerDisplayName
        }
    }

    func upstreamVendorLabel(forModelSlug slug: String) -> String? {
        guard driver == "opencode" else { return nil }
        let routed = Self.opencodeUpstreamSlug(slug)
        guard let slash = routed.firstIndex(of: "/") else { return nil }
        let prefix = String(routed[..<slash]).lowercased()
        return Self.opencodeVendorTitle(prefix)
    }

    static func opencodeUpstreamSlug(_ slug: String) -> String {
        guard let slash = slug.firstIndex(of: "/") else { return slug }
        switch String(slug[..<slash]).lowercased() {
        case "zen", "go":
            let rest = slug[slug.index(after: slash)...]
            return rest.isEmpty ? slug : String(rest)
        default:
            return slug
        }
    }

    private static func opencodeVendorTitle(_ raw: String) -> String {
        switch raw {
        case "openai": return "OpenAI"
        case "anthropic": return "Anthropic"
        case "google", "gemini": return "Google"
        case "groq": return "Groq"
        case "x-ai", "xai": return "xAI"
        case "mistralai", "mistral": return "Mistral"
        case "deepseek": return "DeepSeek"
        case "meta-llama", "meta": return "Meta"
        case "cohere": return "Cohere"
        default:
            return raw
                .split(separator: "-")
                .map(\.capitalized)
                .joined(separator: " ")
        }
    }

    private func defaultModelSlug(for driver: String) -> String {
        switch driver {
        case "claudeAgent":
            return "claude-sonnet-4-6"
        case "cursor":
            return "auto"
        case "opencode":
            return "openai/gpt-5"
        default:
            return "gpt-5.4"
        }
    }
}

extension ServerRuntimeConfig {
    func modelDisplayLabel(selection: ModelSelection) -> String {
        guard let provider = providers.first(where: { $0.instanceId == selection.instanceId }) else {
            return selection.model
        }
        return provider.modelLabel(selection.model)
    }

    var usageAccounts: [ProviderUsageAccountModel] {
        var out: [ProviderUsageAccountModel] = []
        for p in providers where p.enabled {
            if let limits = p.usageLimits {
                let windows = (limits.windows ?? []).map(\.asModel)
                if !windows.isEmpty || limits.needsUsageAccess == true || limits.unavailable != nil {
                    out.append(ProviderUsageAccountModel(
                        id: "provider:\(p.instanceId.rawValue)",
                        providerLabel: p.label,
                        driver: p.driver,
                        accountSubtitle: p.auth.email ?? p.auth.label,
                        windows: windows,
                        needsUsageAccess: limits.needsUsageAccess == true,
                        unavailableMessage: limits.unavailable?.message,
                        instanceId: p.instanceId
                    ))
                }
            }
        }
        for src in usageLimitSources ?? [] {
            for acc in src.accounts ?? [] {
                let windows = (acc.usageLimits?.windows ?? []).map(\.asModel)
                let sub = [acc.email, acc.plan, src.label].compactMap { $0 }.joined(separator: " · ")
                out.append(ProviderUsageAccountModel(
                    id: "source:\(src.id):\(acc.id)",
                    providerLabel: (acc.driver ?? src.label).providerDisplayName,
                    driver: acc.driver ?? "codex",
                    accountSubtitle: sub.isEmpty ? nil : sub,
                    windows: windows,
                    needsUsageAccess: acc.usageLimits?.needsUsageAccess == true,
                    unavailableMessage: acc.usageLimits?.unavailable?.message,
                    instanceId: nil
                ))
            }
        }
        return out
    }
}

struct ModelCatalogEntry: Identifiable, Hashable, Sendable {
    let id: String
    let provider: ServerProvider
    let model: ServerProviderModel

    var opencodeBucket: OpenCodeRoutingBucket? {
        guard provider.driver == "opencode" else { return nil }
        return model.opencodeRoutingBucket()
    }

    var opencodeOfferBadge: String? {
        guard provider.driver == "opencode" else { return nil }
        if let sp = model.subProvider, !sp.isEmpty { return sp }
        let meta = [model.tier, model.catalog, model.bundle]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return meta.first
    }

    static func sortedCatalog(providers: [ServerProvider]) -> [ModelCatalogEntry] {
        let usable = providers.filter(\.isUsable).sorted {
            $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending
        }
        var rows: [ModelCatalogEntry] = []
        for p in usable {
            for m in p.models where m.eligible != false {
                rows.append(ModelCatalogEntry(
                    id: "\(p.instanceId.rawValue)|\(m.slug)",
                    provider: p,
                    model: m
                ))
            }
        }
        rows.sort {
            let nameCmp = $0.model.label.localizedCaseInsensitiveCompare($1.model.label)
            if nameCmp != .orderedSame { return nameCmp == .orderedAscending }
            return $0.provider.label.localizedCaseInsensitiveCompare($1.provider.label) == .orderedAscending
        }
        return rows
    }

    var pickerSubtitle: String {
        let brand = provider.brandDisplayName
        var parts: [String] = [brand]
        if provider.driver == "opencode", let sp = model.subProvider, !sp.isEmpty {
            parts.append(sp)
        } else if provider.driver == "opencode", let b = opencodeBucket {
            parts.append(b.sectionSuffix)
        }
        if let upstream = provider.upstreamVendorLabel(forModelSlug: model.slug) {
            parts.append(upstream)
        }
        parts.append(provider.label)
        return parts.joined(separator: " · ")
    }
}

struct ModelCatalogSection: Identifiable, Sendable {
    let sectionId: String
    let provider: ServerProvider
    let entries: [ModelCatalogEntry]
    let headerSuffix: String?

    var id: String { sectionId }

    var headerTitle: String {
        let base = "\(provider.brandDisplayName) · \(provider.label)"
        if let headerSuffix {
            return "\(base) · \(headerSuffix)"
        }
        return base
    }

    static func grouped(providers: [ServerProvider]) -> [ModelCatalogSection] {
        let usable = providers
            .filter(\.isUsable)
            .sorted {
                let brandCmp = $0.brandDisplayName.localizedCaseInsensitiveCompare($1.brandDisplayName)
                if brandCmp != .orderedSame { return brandCmp == .orderedAscending }
                return $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending
            }

        var sections: [ModelCatalogSection] = []

        for p in usable {
            let rawEntries: [ModelCatalogEntry] = p.models
                .filter { $0.eligible != false }
                .map { m in
                    ModelCatalogEntry(
                        id: "\(p.instanceId.rawValue)|\(m.slug)",
                        provider: p,
                        model: m
                    )
                }

            guard !rawEntries.isEmpty else { continue }

            if p.driver != "opencode" {
                let sorted = rawEntries.sorted {
                    $0.model.label.localizedCaseInsensitiveCompare($1.model.label) == .orderedAscending
                }
                sections.append(ModelCatalogSection(
                    sectionId: p.instanceId.rawValue,
                    provider: p,
                    entries: sorted,
                    headerSuffix: nil
                ))
                continue
            }

            let subProviderKeys = Set(
                rawEntries.compactMap { $0.model.subProvider?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            )
            if !subProviderKeys.isEmpty {
                let groups = Dictionary(grouping: rawEntries) { entry -> String in
                    let s = entry.model.subProvider?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    return s.isEmpty ? "__none__" : s
                }
                let orderedKeys = groups.keys.sorted { a, b in
                    if a == "__none__" { return false }
                    if b == "__none__" { return true }
                    return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
                }
                let nonEmptyKeys = orderedKeys.filter { $0 != "__none__" }
                let shouldShowSuffix = nonEmptyKeys.count > 1 || (orderedKeys.contains("__none__") && !nonEmptyKeys.isEmpty)

                for key in orderedKeys {
                    guard var items = groups[key] else { continue }
                    items.sort {
                        $0.model.label.localizedCaseInsensitiveCompare($1.model.label) == .orderedAscending
                    }
                    let label = key == "__none__" ? "其他" : key
                    let suffix: String? = shouldShowSuffix ? label : nil
                    let sid = "\(p.instanceId.rawValue)|\(key)"
                    sections.append(ModelCatalogSection(
                        sectionId: sid,
                        provider: p,
                        entries: items,
                        headerSuffix: suffix
                    ))
                }
            } else {
                let buckets = Dictionary(grouping: rawEntries) { $0.model.opencodeRoutingBucket() }
                let orderedBuckets = OpenCodeRoutingBucket.allCasesInOrder.filter { buckets[$0] != nil }
                let shouldShowSuffix = !(orderedBuckets.count == 1 && orderedBuckets.first == .standard)

                for bucket in orderedBuckets {
                    guard var items = buckets[bucket] else { continue }
                    items.sort {
                        $0.model.label.localizedCaseInsensitiveCompare($1.model.label) == .orderedAscending
                    }
                    let suffix: String? = shouldShowSuffix ? bucket.sectionSuffix : nil
                    let sid = "\(p.instanceId.rawValue)|\(bucket.rawValue)"
                    sections.append(ModelCatalogSection(
                        sectionId: sid,
                        provider: p,
                        entries: items,
                        headerSuffix: suffix
                    ))
                }
            }
        }

        return sections
    }
}

private extension String {
    var providerDisplayName: String {
        replacingOccurrences(of: "([a-z])([A-Z])",
                              with: "$1 $2",
                              options: .regularExpression)
            .replacingOccurrences(of: "[-_]+",
                                  with: " ",
                                  options: .regularExpression)
            .capitalized
    }
}
