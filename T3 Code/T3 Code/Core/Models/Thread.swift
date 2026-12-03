import Foundation

enum RuntimeMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case approvalRequired = "approval-required"
    case autoAcceptEdits  = "auto-accept-edits"
    case automatic        = "auto"
    case fullAccess       = "full-access"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .approvalRequired: "逐项审批"
        case .autoAcceptEdits: "自动接受编辑"
        case .automatic: "自动模式"
        case .fullAccess: "完全访问"
        }
    }

    var shortLabel: String {
        switch self {
        case .approvalRequired: "需审批"
        case .autoAcceptEdits: "自动编辑"
        case .automatic: "自动"
        case .fullAccess: "完全访问"
        }
    }
}

enum ProviderInteractionMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case `default`, plan

    var id: String { rawValue }

    var label: String {
        switch self {
        case .default: "执行模式"
        case .plan: "规划模式"
        }
    }

    var shortLabel: String {
        switch self {
        case .default: "执行"
        case .plan: "规划"
        }
    }
}

enum LatestTurnState: String, Codable, Sendable {
    case running, interrupted, completed, error
}

struct LatestTurn: Codable, Hashable, Sendable {
    let turnId: TurnID
    let state: LatestTurnState
    let requestedAt: Date
    let startedAt: Date?
    let completedAt: Date?
    let assistantMessageId: MessageID?

    init(turnId: TurnID,
         state: LatestTurnState,
         requestedAt: Date,
         startedAt: Date? = nil,
         completedAt: Date? = nil,
         assistantMessageId: MessageID? = nil) {
        self.turnId = turnId
        self.state = state
        self.requestedAt = requestedAt
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.assistantMessageId = assistantMessageId
    }

    private enum CodingKeys: String, CodingKey {
        case turnId, state, requestedAt, startedAt, completedAt, assistantMessageId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        turnId = try c.decode(TurnID.self, forKey: .turnId)
        state = try c.decode(LatestTurnState.self, forKey: .state)
        requestedAt = try ISO8601Decoder.decodeDate(c, key: .requestedAt)
        startedAt = try (c.decodeIfPresent(String.self, forKey: .startedAt)).flatMap(ISO8601Decoder.parse)
        completedAt = try (c.decodeIfPresent(String.self, forKey: .completedAt)).flatMap(ISO8601Decoder.parse)
        assistantMessageId = try c.decodeIfPresent(MessageID.self, forKey: .assistantMessageId)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(turnId, forKey: .turnId)
        try c.encode(state, forKey: .state)
        try c.encode(ISO8601Decoder.formatter.string(from: requestedAt), forKey: .requestedAt)
        if let startedAt { try c.encode(ISO8601Decoder.formatter.string(from: startedAt), forKey: .startedAt) }
        if let completedAt { try c.encode(ISO8601Decoder.formatter.string(from: completedAt), forKey: .completedAt) }
        try c.encodeIfPresent(assistantMessageId, forKey: .assistantMessageId)
    }
}

enum SessionStatus: String, Codable, Sendable {
    case idle, starting, running, ready, interrupted, stopped, error
}

struct OrchestrationSession: Codable, Hashable, Sendable {
    let threadId: ThreadID
    let status: SessionStatus
    let providerName: String?
    let providerInstanceId: ProviderInstanceID?
    let runtimeMode: RuntimeMode
    let activeTurnId: TurnID?
    let lastError: String?
    let updatedAt: Date

    init(threadId: ThreadID,
         status: SessionStatus,
         providerName: String? = nil,
         providerInstanceId: ProviderInstanceID? = nil,
         runtimeMode: RuntimeMode = .fullAccess,
         activeTurnId: TurnID? = nil,
         lastError: String? = nil,
         updatedAt: Date = Date()) {
        self.threadId = threadId
        self.status = status
        self.providerName = providerName
        self.providerInstanceId = providerInstanceId
        self.runtimeMode = runtimeMode
        self.activeTurnId = activeTurnId
        self.lastError = lastError
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case threadId, status, providerName, providerInstanceId, runtimeMode, activeTurnId, lastError, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        threadId = try c.decode(ThreadID.self, forKey: .threadId)
        status = (try? c.decode(SessionStatus.self, forKey: .status)) ?? .ready
        providerName = try c.decodeIfPresent(String.self, forKey: .providerName)
        providerInstanceId = try c.decodeIfPresent(ProviderInstanceID.self, forKey: .providerInstanceId)
        runtimeMode = (try? c.decode(RuntimeMode.self, forKey: .runtimeMode)) ?? .fullAccess
        activeTurnId = try c.decodeIfPresent(TurnID.self, forKey: .activeTurnId)
        lastError = try c.decodeIfPresent(String.self, forKey: .lastError)
        updatedAt = try ISO8601Decoder.decodeDate(c, key: .updatedAt)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(threadId, forKey: .threadId)
        try c.encode(status, forKey: .status)
        try c.encodeIfPresent(providerName, forKey: .providerName)
        try c.encodeIfPresent(providerInstanceId, forKey: .providerInstanceId)
        try c.encode(runtimeMode, forKey: .runtimeMode)
        try c.encodeIfPresent(activeTurnId, forKey: .activeTurnId)
        try c.encodeIfPresent(lastError, forKey: .lastError)
        try c.encode(ISO8601Decoder.formatter.string(from: updatedAt), forKey: .updatedAt)
    }
}

struct ThreadShell: Codable, Hashable, Sendable, Identifiable {
    let id: ThreadID
    let projectId: ProjectID
    var title: String
    var modelSelection: ModelSelection
    var runtimeMode: RuntimeMode
    var interactionMode: ProviderInteractionMode
    var branch: String?
    var worktreePath: String?
    var latestTurn: LatestTurn?
    let createdAt: Date
    var updatedAt: Date
    var archivedAt: Date?
    var pinnedAt: Date?
    var settledAt: Date?
    var settledOverride: String?
    var snoozedUntil: String?
    var snoozedAt: Date?
    var session: OrchestrationSession?
    var latestUserMessageAt: Date?
    var hasPendingApprovals: Bool
    var hasPendingUserInput: Bool
    var hasPendingSecretRequest: Bool
    var hasActionableProposedPlan: Bool
    var queuedCount: Int
    var subagentCount: Int
    var linkedPullRequestNumber: Int?
    var linkedPullRequestURL: String?

    var isPinned: Bool { pinnedAt != nil }
    var isWorking: Bool { latestTurn?.state == .running || session?.status == .running }
    var isSnoozed: Bool { IndefiniteSnooze.isEffectivelySnoozed(snoozedUntil: snoozedUntil) }
    var isIndefinitelySnoozed: Bool { IndefiniteSnooze.isIndefinite(snoozedUntil) }
    var isSettled: Bool {
        if settledOverride == "active" { return false }
        if settledOverride == "settled" { return true }
        return settledAt != nil && !isWorking
    }

    private enum CodingKeys: String, CodingKey {
        case id, projectId, title, modelSelection, runtimeMode, interactionMode, branch,
             worktreePath, latestTurn, createdAt, updatedAt, archivedAt, pinnedAt,
             settledAt, settledOverride, snoozedUntil, snoozedAt, session,
             latestUserMessageAt, hasPendingApprovals, hasPendingUserInput,
             hasPendingSecretRequest, hasActionableProposedPlan, queuedCount,
             subagentCount, linkedPullRequestNumber, linkedPullRequestURL
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(ThreadID.self, forKey: .id)
        projectId = try c.decode(ProjectID.self, forKey: .projectId)
        title = try c.decode(String.self, forKey: .title)
        modelSelection = try c.decode(ModelSelection.self, forKey: .modelSelection)
        runtimeMode = (try? c.decode(RuntimeMode.self, forKey: .runtimeMode)) ?? .fullAccess
        interactionMode = (try? c.decode(ProviderInteractionMode.self, forKey: .interactionMode)) ?? .default
        branch = try c.decodeIfPresent(String.self, forKey: .branch)
        worktreePath = try c.decodeIfPresent(String.self, forKey: .worktreePath)
        latestTurn = try c.decodeIfPresent(LatestTurn.self, forKey: .latestTurn)
        createdAt = try ISO8601Decoder.decodeDate(c, key: .createdAt)
        updatedAt = try ISO8601Decoder.decodeDate(c, key: .updatedAt)
        archivedAt = (try c.decodeIfPresent(String.self, forKey: .archivedAt)).flatMap(ISO8601Decoder.parse)
        pinnedAt = (try? c.decodeIfPresent(String.self, forKey: .pinnedAt)).flatMap(ISO8601Decoder.parse)
        settledAt = (try? c.decodeIfPresent(String.self, forKey: .settledAt)).flatMap(ISO8601Decoder.parse)
        settledOverride = try? c.decodeIfPresent(String.self, forKey: .settledOverride)
        snoozedUntil = try? c.decodeIfPresent(String.self, forKey: .snoozedUntil)
        snoozedAt = (try? c.decodeIfPresent(String.self, forKey: .snoozedAt)).flatMap(ISO8601Decoder.parse)
        session = try c.decodeIfPresent(OrchestrationSession.self, forKey: .session)
        latestUserMessageAt = (try c.decodeIfPresent(String.self, forKey: .latestUserMessageAt))
            .flatMap(ISO8601Decoder.parse)
        hasPendingApprovals = (try? c.decode(Bool.self, forKey: .hasPendingApprovals)) ?? false
        hasPendingUserInput = (try? c.decode(Bool.self, forKey: .hasPendingUserInput)) ?? false
        hasPendingSecretRequest = (try? c.decode(Bool.self, forKey: .hasPendingSecretRequest)) ?? false
        hasActionableProposedPlan = (try? c.decode(Bool.self, forKey: .hasActionableProposedPlan)) ?? false
        queuedCount = (try? c.decode(Int.self, forKey: .queuedCount)) ?? 0
        subagentCount = (try? c.decode(Int.self, forKey: .subagentCount)) ?? 0
        linkedPullRequestNumber = try? c.decodeIfPresent(Int.self, forKey: .linkedPullRequestNumber)
        linkedPullRequestURL = try? c.decodeIfPresent(String.self, forKey: .linkedPullRequestURL)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(projectId, forKey: .projectId)
        try c.encode(title, forKey: .title)
        try c.encode(modelSelection, forKey: .modelSelection)
        try c.encode(runtimeMode, forKey: .runtimeMode)
        try c.encode(interactionMode, forKey: .interactionMode)
        try c.encodeIfPresent(branch, forKey: .branch)
        try c.encodeIfPresent(worktreePath, forKey: .worktreePath)
        try c.encodeIfPresent(latestTurn, forKey: .latestTurn)
        try c.encode(ISO8601Decoder.formatter.string(from: createdAt), forKey: .createdAt)
        try c.encode(ISO8601Decoder.formatter.string(from: updatedAt), forKey: .updatedAt)
        if let archivedAt { try c.encode(ISO8601Decoder.formatter.string(from: archivedAt), forKey: .archivedAt) }
        if let pinnedAt { try c.encode(ISO8601Decoder.formatter.string(from: pinnedAt), forKey: .pinnedAt) }
        if let settledAt { try c.encode(ISO8601Decoder.formatter.string(from: settledAt), forKey: .settledAt) }
        try c.encodeIfPresent(settledOverride, forKey: .settledOverride)
        try c.encodeIfPresent(snoozedUntil, forKey: .snoozedUntil)
        if let snoozedAt { try c.encode(ISO8601Decoder.formatter.string(from: snoozedAt), forKey: .snoozedAt) }
        try c.encodeIfPresent(session, forKey: .session)
        if let latestUserMessageAt {
            try c.encode(ISO8601Decoder.formatter.string(from: latestUserMessageAt), forKey: .latestUserMessageAt)
        }
        try c.encode(hasPendingApprovals, forKey: .hasPendingApprovals)
        try c.encode(hasPendingUserInput, forKey: .hasPendingUserInput)
        try c.encode(hasPendingSecretRequest, forKey: .hasPendingSecretRequest)
        try c.encode(hasActionableProposedPlan, forKey: .hasActionableProposedPlan)
        try c.encode(queuedCount, forKey: .queuedCount)
        try c.encode(subagentCount, forKey: .subagentCount)
        try c.encodeIfPresent(linkedPullRequestNumber, forKey: .linkedPullRequestNumber)
        try c.encodeIfPresent(linkedPullRequestURL, forKey: .linkedPullRequestURL)
    }
}

struct ThreadDetail: Hashable, Sendable, Identifiable {
    let id: ThreadID
    let projectId: ProjectID
    var title: String
    var modelSelection: ModelSelection
    var runtimeMode: RuntimeMode
    var interactionMode: ProviderInteractionMode
    var branch: String?
    var worktreePath: String?
    var latestTurn: LatestTurn?
    let createdAt: Date
    var updatedAt: Date
    var archivedAt: Date?
    var pinnedAt: Date?
    var settledAt: Date?
    var settledOverride: String?
    var snoozedUntil: String?
    var messages: [Message]
    var session: OrchestrationSession?
    var proposedPlans: [ProposedPlan]
    var activities: [ThreadActivity]
    var queuedRuns: [QueuedRunItem]
    var subagents: [SubagentItem]
    var pendingSecretRequests: [PendingSecretRequest]
    var completedTurnCount: Int
}

extension ThreadDetail {
    /// Decodes a thread snapshot directly from in-memory `[String: Any]` dictionaries without
    /// re-serializing multi-megabyte JSON buffers through `JSONSerialization` + `JSONDecoder`.
    nonisolated static func decode(from any: Any) throws -> ThreadDetail {
        guard let dict = any as? [String: Any],
              let idRaw = dict["id"] as? String,
              let projectIdRaw = dict["projectId"] as? String,
              let title = dict["title"] as? String,
              let modelDict = dict["modelSelection"] as? [String: Any],
              let modelSelection = ModelSelection.decode(from: modelDict) else {
            throw DecodingError.dataCorrupted(.init(codingPath: [],
                debugDescription: "ThreadDetail expected a valid thread object"))
        }

        let threadId = ThreadID(rawValue: idRaw)
        let projectId = ProjectID(rawValue: projectIdRaw)
        let runtimeMode = (dict["runtimeMode"] as? String).flatMap(RuntimeMode.init(rawValue:)) ?? .fullAccess
        let interactionMode = (dict["interactionMode"] as? String).flatMap(ProviderInteractionMode.init(rawValue:)) ?? .default
        let branch = dict["branch"] as? String
        let worktreePath = dict["worktreePath"] as? String
        let createdAt = (dict["createdAt"] as? String).flatMap(ISO8601Decoder.parse) ?? Date()
        let updatedAt = (dict["updatedAt"] as? String).flatMap(ISO8601Decoder.parse) ?? createdAt
        let archivedAt = (dict["archivedAt"] as? String).flatMap(ISO8601Decoder.parse)
        let pinnedAt = (dict["pinnedAt"] as? String).flatMap(ISO8601Decoder.parse)
        let settledAt = (dict["settledAt"] as? String).flatMap(ISO8601Decoder.parse)
        let settledOverride = dict["settledOverride"] as? String
        let snoozedUntil = dict["snoozedUntil"] as? String
        let completedTurnCount = (dict["completedTurnCount"] as? Int) ?? 0

        var latestTurn: LatestTurn?
        if let lt = dict["latestTurn"] as? [String: Any],
           let turnIdRaw = lt["turnId"] as? String,
           let stateRaw = lt["state"] as? String,
           let state = LatestTurnState(rawValue: stateRaw) {
            latestTurn = LatestTurn(
                turnId: TurnID(rawValue: turnIdRaw),
                state: state,
                requestedAt: (lt["requestedAt"] as? String).flatMap(ISO8601Decoder.parse) ?? updatedAt,
                startedAt: (lt["startedAt"] as? String).flatMap(ISO8601Decoder.parse),
                completedAt: (lt["completedAt"] as? String).flatMap(ISO8601Decoder.parse),
                assistantMessageId: (lt["assistantMessageId"] as? String).map(MessageID.init(rawValue:))
            )
        }

        var session: OrchestrationSession?
        if let s = dict["session"] as? [String: Any],
           let sThreadRaw = s["threadId"] as? String {
            session = OrchestrationSession(
                threadId: ThreadID(rawValue: sThreadRaw),
                status: (s["status"] as? String).flatMap(SessionStatus.init(rawValue:)) ?? .ready,
                providerName: s["providerName"] as? String,
                providerInstanceId: (s["providerInstanceId"] as? String).map(ProviderInstanceID.init(rawValue:)),
                runtimeMode: (s["runtimeMode"] as? String).flatMap(RuntimeMode.init(rawValue:)) ?? .fullAccess,
                activeTurnId: (s["activeTurnId"] as? String).map(TurnID.init(rawValue:)),
                lastError: s["lastError"] as? String,
                updatedAt: (s["updatedAt"] as? String).flatMap(ISO8601Decoder.parse) ?? updatedAt
            )
        }

        let rawMessages = dict["messages"] as? [[String: Any]] ?? []
        var messages: [Message] = []
        messages.reserveCapacity(rawMessages.count)
        for m in rawMessages {
            if let msg = Message(dictionary: m) {
                messages.append(msg)
            }
        }
        messages.sort { $0.createdAt < $1.createdAt }

        let proposedPlans: [ProposedPlan] = (dict["proposedPlans"] as? [[String: Any]] ?? [])
            .compactMap { ProposedPlan.decode(from: $0) }
        let activities: [ThreadActivity] = (dict["activities"] as? [[String: Any]] ?? [])
            .compactMap { ThreadActivity.decode(from: $0) }

        let queuedRuns: [QueuedRunItem] = (dict["queuedRuns"] as? [[String: Any]] ?? []).compactMap { raw in
            guard let id = raw["id"] as? String else { return nil }
            let text = (raw["text"] as? String) ?? ""
            let created = (raw["createdAt"] as? String).flatMap(ISO8601Decoder.parse) ?? Date()
            let count = (raw["attachmentsCount"] as? Int) ?? 0
            return QueuedRunItem(id: id, text: text, createdAt: created, attachmentsCount: count)
        }

        let subagents: [SubagentItem] = (dict["subagents"] as? [[String: Any]] ?? []).compactMap { raw in
            guard let id = raw["id"] as? String else { return nil }
            let title = (raw["title"] as? String)
                ?? (raw["role"] as? String)
                ?? (raw["name"] as? String)
                ?? "子智能体"
            let status = (raw["status"] as? String) ?? "running"
            let childId = (raw["childThreadId"] as? String) ?? (raw["threadId"] as? String)
            let model = raw["model"] as? String
            let summary = (raw["summary"] as? String) ?? (raw["result"] as? String)
            let updated = (raw["updatedAt"] as? String).flatMap(ISO8601Decoder.parse) ?? Date()
            return SubagentItem(
                id: id,
                title: title,
                status: status,
                childThreadId: childId,
                model: model,
                summary: summary,
                updatedAt: updated
            )
        }

        let secretRequests: [PendingSecretRequest] = (dict["pendingSecretRequests"] as? [[String: Any]] ?? []).compactMap { raw in
            guard let turnItemId = (raw["turnItemId"] as? String) ?? (raw["id"] as? String),
                  let label = raw["label"] as? String else { return nil }
            let reason = (raw["reason"] as? String) ?? ""
            let urlString = raw["url"] as? String
            let placeholder = raw["placeholder"] as? String
            let delivery = raw["delivery"] as? String
            let rawFields = raw["fields"] as? [[String: Any]] ?? []
            let fields: [SecretRequestField] = rawFields.compactMap { f in
                guard let name = f["name"] as? String,
                      let fieldLabel = f["label"] as? String else { return nil }
                return SecretRequestField(
                    name: name,
                    label: fieldLabel,
                    placeholder: f["placeholder"] as? String,
                    isSecret: (f["secret"] as? Bool) ?? true
                )
            }
            let created = (raw["createdAt"] as? String).flatMap(ISO8601Decoder.parse) ?? Date()
            return PendingSecretRequest(
                turnItemId: turnItemId,
                threadId: threadId,
                label: label,
                reason: reason,
                urlString: urlString,
                placeholder: placeholder,
                delivery: delivery,
                fields: fields,
                createdAt: created
            )
        }

        return ThreadDetail(
            id: threadId,
            projectId: projectId,
            title: title,
            modelSelection: modelSelection,
            runtimeMode: runtimeMode,
            interactionMode: interactionMode,
            branch: branch,
            worktreePath: worktreePath,
            latestTurn: latestTurn,
            createdAt: createdAt,
            updatedAt: updatedAt,
            archivedAt: archivedAt,
            pinnedAt: pinnedAt,
            settledAt: settledAt,
            settledOverride: settledOverride,
            snoozedUntil: snoozedUntil,
            messages: messages,
            session: session,
            proposedPlans: proposedPlans,
            activities: activities,
            queuedRuns: queuedRuns,
            subagents: subagents,
            pendingSecretRequests: secretRequests,
            completedTurnCount: completedTurnCount
        )
    }
}

struct ProjectShell: Codable, Hashable, Sendable, Identifiable {
    let id: ProjectID
    var title: String
    var workspaceRoot: String
    var defaultModelSelection: ModelSelection?
    var defaultThreadEnvMode: String?
    let createdAt: Date
    var updatedAt: Date

    private enum CodingKeys: String, CodingKey {
        case id, title, workspaceRoot, defaultModelSelection, defaultThreadEnvMode, createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(ProjectID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        workspaceRoot = try c.decode(String.self, forKey: .workspaceRoot)
        defaultModelSelection = try c.decodeIfPresent(ModelSelection.self, forKey: .defaultModelSelection)
        defaultThreadEnvMode = try? c.decodeIfPresent(String.self, forKey: .defaultThreadEnvMode)
        createdAt = try ISO8601Decoder.decodeDate(c, key: .createdAt)
        updatedAt = try ISO8601Decoder.decodeDate(c, key: .updatedAt)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(workspaceRoot, forKey: .workspaceRoot)
        try c.encodeIfPresent(defaultModelSelection, forKey: .defaultModelSelection)
        try c.encodeIfPresent(defaultThreadEnvMode, forKey: .defaultThreadEnvMode)
        try c.encode(ISO8601Decoder.formatter.string(from: createdAt), forKey: .createdAt)
        try c.encode(ISO8601Decoder.formatter.string(from: updatedAt), forKey: .updatedAt)
    }
}

// MARK: - Git / VCS

struct VcsWorkingTreeFile: Hashable, Sendable {
    let path: String
    let insertions: Int
    let deletions: Int
}

struct VcsWorkingTreeSummary: Hashable, Sendable {
    let files: [VcsWorkingTreeFile]
    let insertions: Int
    let deletions: Int
}

struct VcsPullRequestStatus: Hashable, Sendable {
    let number: Int
    let title: String
    let url: String
    let state: String
    let isDraft: Bool
}

struct VcsRefItem: Identifiable, Hashable, Sendable {
    let name: String
    let isRemote: Bool
    let isCurrent: Bool
    let isDefault: Bool
    let worktreePath: String?

    var id: String { name }
}

struct VcsStatusSummary: Hashable, Sendable {
    let isRepo: Bool
    let refName: String?
    let hasWorkingTreeChanges: Bool
    let hasUpstream: Bool
    let aheadCount: Int
    let behindCount: Int
    let workingTree: VcsWorkingTreeSummary
    let pr: VcsPullRequestStatus?

    nonisolated static func decode(from any: Any) throws -> VcsStatusSummary {
        let data = try JSONSerialization.data(withJSONObject: any)
        let root = try JSONDecoder().decode(VcsStatusSummaryPayload.self, from: data)
        return VcsStatusSummary(
            isRepo: root.isRepo,
            refName: root.refName,
            hasWorkingTreeChanges: root.hasWorkingTreeChanges,
            hasUpstream: root.hasUpstream,
            aheadCount: root.aheadCount,
            behindCount: root.behindCount,
            workingTree: VcsWorkingTreeSummary(
                files: root.workingTree.files.map {
                    VcsWorkingTreeFile(path: $0.path, insertions: $0.insertions, deletions: $0.deletions)
                },
                insertions: root.workingTree.insertions,
                deletions: root.workingTree.deletions
            ),
            pr: root.pr.map {
                VcsPullRequestStatus(
                    number: $0.number,
                    title: $0.title,
                    url: $0.url,
                    state: $0.state,
                    isDraft: $0.isDraft ?? false
                )
            }
        )
    }
}

private struct VcsStatusSummaryPayload: Decodable {
    struct WorkingTreePayload: Decodable {
        struct FilePayload: Decodable {
            let path: String
            let insertions: Int
            let deletions: Int
        }
        let files: [FilePayload]
        let insertions: Int
        let deletions: Int
    }
    struct PRPayload: Decodable {
        let number: Int
        let title: String
        let url: String
        let state: String
        let isDraft: Bool?
    }

    let isRepo: Bool
    let refName: String?
    let hasWorkingTreeChanges: Bool
    let hasUpstream: Bool
    let aheadCount: Int
    let behindCount: Int
    let workingTree: WorkingTreePayload
    let pr: PRPayload?
}

struct VcsPullSummary: Hashable, Sendable {
    let status: String
    let refName: String
    let upstreamRef: String?

    nonisolated static func decode(from any: Any) throws -> VcsPullSummary {
        let data = try JSONSerialization.data(withJSONObject: any)
        let payload = try JSONDecoder().decode(VcsPullSummaryPayload.self, from: data)
        return VcsPullSummary(status: payload.status, refName: payload.refName, upstreamRef: payload.upstreamRef)
    }
}

private struct VcsPullSummaryPayload: Decodable {
    let status: String
    let refName: String
    let upstreamRef: String?
}

enum GitStackedAction: String, Sendable {
    case commit
    case push
    case createPr = "create_pr"
    case commitPush = "commit_push"
    case commitPushPr = "commit_push_pr"
}

struct GitActionSummary: Hashable, Sendable {
    let toastTitle: String
    let toastDescription: String?
    let prURL: String?
}
