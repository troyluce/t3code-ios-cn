import Foundation

actor T3Client {
    private struct SubscriptionTemplate {
        let method: String
        let payload: Any
        let onValue: (Any) -> Void
    }

    let connection: T3Connection
    let protocolVersion: Int
    private let version2 = OrchestrationV2()
    private var pendingResponses: [String: CheckedContinuation<Any?, Error>] = [:]
    private var streamSubscribers: [String: (Any) -> Void] = [:]
    private var subscriptionTemplates: [String: SubscriptionTemplate] = [:]
    private var demuxTask: Task<Void, Never>?
    private var statusObserverTask: Task<Void, Never>?
    private(set) var status: T3Connection.ConnectionStatus = .offline
    private var statusListeners: [(T3Connection.ConnectionStatus) -> Void] = []

    init(connection: T3Connection, protocolVersion: Int = 1) {
        self.connection = connection
        self.protocolVersion = protocolVersion
    }

    @discardableResult
    func start() async -> Bool {
        let inbound = await connection.inboundStream()
        let status = await connection.statusStream()
        demuxTask = Task { [weak self] in
            for await msg in inbound {
                await self?.handle(msg)
            }
        }
        statusObserverTask = Task { [weak self] in
            for await s in status {
                await self?.update(status: s)
            }
        }
        return await connection.connect()
    }

    func stop() async {
        demuxTask?.cancel()
        statusObserverTask?.cancel()
        await connection.disconnect()
        pendingResponses.values.forEach { $0.resume(throwing: T3Error.notConnected) }
        pendingResponses.removeAll()
        streamSubscribers.removeAll()
        subscriptionTemplates.removeAll()
    }

    func addStatusListener(_ listener: @escaping (T3Connection.ConnectionStatus) -> Void) {
        statusListeners.append(listener)
        listener(status)
    }

    private func update(status newStatus: T3Connection.ConnectionStatus) async {
        let wasConnected = (self.status == .connected)
        self.status = newStatus
        for listener in statusListeners {
            listener(newStatus)
        }
        switch newStatus {
        case .connected:
            await resubscribeAll()
        case .offline, .error, .connecting, .reconnecting:
            if wasConnected {
                failPendingRequests()
            }
        }
    }

    private func failPendingRequests() {
        guard !pendingResponses.isEmpty else { return }
        let waiters = pendingResponses
        pendingResponses.removeAll()
        for cont in waiters.values {
            cont.resume(throwing: T3Error.notConnected)
        }
    }

    private func resubscribeAll() async {
        guard !subscriptionTemplates.isEmpty else { return }
        for (id, template) in subscriptionTemplates {
            do {
                try await connection.send([
                    .streamRequest(id: id,
                                   tag: template.method,
                                   payload: template.payload,
                                   headers: [])
                ])
            } catch {
                NSLog("Failed to resubscribe to \(template.method): \(error)")
            }
        }
    }

    private func handle(_ msg: EffectRPCMessage) async {
        switch msg {
        case let .exit(requestId, success, value, _, errorMessage):
            if let cont = pendingResponses.removeValue(forKey: requestId) {
                if success {
                    cont.resume(returning: value)
                } else {
                    cont.resume(throwing: T3Error.requestFailed(errorMessage ?? "unknown"))
                }
            }
            streamSubscribers.removeValue(forKey: requestId)
            subscriptionTemplates.removeValue(forKey: requestId)
        case let .chunk(requestId, values):
            if let listener = streamSubscribers[requestId] {
                do {
                    if protocolVersion >= 2, let template = subscriptionTemplates[requestId] {
                        let adaptedItems = try version2.streamChunk(values, method: template.method, input: template.payload)
                        for adapted in adaptedItems {
                            listener(adapted)
                        }
                    } else {
                        for v in values {
                            listener(v)
                        }
                    }
                } catch {
                    await update(status: .error(ChineseLocalization.errorDescription(error)))
                }
                try? await connection.send([.ack(requestId: requestId)])
            }
        case .pong, .ping, .eof:
            break
        case let .defect(message):
            for cont in pendingResponses.values {
                cont.resume(throwing: T3Error.requestFailed(message))
            }
            pendingResponses.removeAll()
            streamSubscribers.removeAll()
            subscriptionTemplates.removeAll()
        default:
            break
        }
    }

    func request(method: String, payload: Any) async throws -> Any? {
        if protocolVersion >= 2, method == "orchestration.dispatchCommand", var command = payload as? [String: Any] {
            if var message = command["message"] as? [String: Any] {
                let rawImageUploads = (message["attachments"] as? [[String: Any]]) ?? []
                var finalAttachments: [[String: Any]] = []
                if !rawImageUploads.isEmpty {
                    let imageUploads = rawImageUploads.filter { ($0["dataUrl"] as? String) != nil }
                    let preUploadedFiles = rawImageUploads.filter { ($0["dataUrl"] as? String) == nil }
                    if !imageUploads.isEmpty {
                        var uploadedViaPresigned: [[String: Any]] = []
                        var failedPresigned = false
                        for imgDict in imageUploads {
                            if let uploaded = try? await uploadImageAttachmentDict(imgDict) {
                                uploadedViaPresigned.append(uploaded)
                            } else {
                                failedPresigned = true
                                break
                            }
                        }
                        if !failedPresigned && uploadedViaPresigned.count == imageUploads.count {
                            finalAttachments.append(contentsOf: uploadedViaPresigned)
                        } else {
                            let upload: [String: Any] = [
                                "threadId": command["threadId"] ?? "",
                                "messageId": message["messageId"] ?? "",
                                "attachments": imageUploads
                            ]
                            guard let result = try await requestRaw(method: "assets.persistChatAttachments", payload: upload) as? [String: Any],
                                  let stored = result["attachments"] as? [[String: Any]] else {
                                throw T3Error.requestFailed("上传图片时服务器返回了无效响应。")
                            }
                            for (idx, item) in stored.enumerated() where idx < imageUploads.count {
                                if let attId = item["id"] as? String,
                                   let dUrl = imageUploads[idx]["dataUrl"] as? String,
                                   let rawBytes = Self.decodeDataURLBytes(dUrl) {
                                    LocalUploadedImageCache.shared.store(rawBytes, for: attId)
                                }
                            }
                            finalAttachments.append(contentsOf: stored)
                        }
                    }
                    finalAttachments.append(contentsOf: preUploadedFiles)
                    message["attachments"] = finalAttachments
                    command["message"] = message
                }
            }
            var result: Any?
            for operation in try version2.operations(for: command) {
                result = try await requestRaw(method: operation.method, payload: operation.payload)
            }
            return result
        }
        return try await requestRaw(method: method, payload: payload)
    }

    func requestRaw(method: String, payload: Any) async throws -> Any? {
        let id = await connection.nextRequestId()
        return try await withCheckedThrowingContinuation { continuation in
            pendingResponses[id] = continuation
            Task {
                do {
                    try await connection.send([
                        .request(id: id, tag: method, payload: payload, headers: [])
                    ])
                } catch {
                    pendingResponses.removeValue(forKey: id)?.resume(throwing: error)
                }
            }
        }
    }

    func subscribe(method: String,
                   payload: Any,
                   onValue: @escaping (Any) -> Void) async throws -> StreamSubscription {
        let id = await connection.nextRequestId()
        streamSubscribers[id] = onValue
        subscriptionTemplates[id] = SubscriptionTemplate(method: method,
                                                         payload: payload,
                                                         onValue: onValue)
        try await connection.send([
            .streamRequest(id: id, tag: method, payload: payload, headers: [])
        ])
        return StreamSubscription(client: self, requestId: id)
    }

    func cancel(requestId: String) async {
        streamSubscribers.removeValue(forKey: requestId)
        subscriptionTemplates.removeValue(forKey: requestId)
        pendingResponses.removeValue(forKey: requestId)?
            .resume(throwing: CancellationError())
        try? await connection.send([
            .interrupt(requestId: requestId, interruptors: [])
        ])
    }

    func uploadFileAttachment(_ file: UploadLocalFile) async throws -> [String: Any] {
        let createInput: [String: Any] = [
            "type": "file",
            "name": file.name,
            "mimeType": file.mimeType,
            "sizeBytes": file.data.count
        ]
        guard let result = try await requestRaw(method: "attachments.createUploadUrl", payload: createInput) as? [String: Any],
              let attachmentId = result["attachmentId"] as? String,
              let relativeUrl = result["relativeUrl"] as? String else {
            throw T3Error.requestFailed("创建文件上传地址失败。")
        }
        let cfg = await connection.currentConfig()
        guard let uploadURL = URL(string: relativeUrl, relativeTo: cfg.serverURL)?.absoluteURL else {
            throw T3Error.requestFailed("文件上传 URL 无效。")
        }
        var req = URLRequest(url: uploadURL)
        req.httpMethod = "POST"
        req.setValue(file.mimeType, forHTTPHeaderField: "Content-Type")
        if let token = cfg.bearerToken, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (_, response) = try await URLSession.shared.upload(for: req, from: file.data)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw T3Error.requestFailed("上传文件失败（HTTP \(http.statusCode)）。")
        }
        return [
            "type": "file",
            "id": attachmentId,
            "name": file.name,
            "mimeType": file.mimeType,
            "sizeBytes": file.data.count
        ]
    }

    func uploadImageAttachmentDict(_ imgDict: [String: Any]) async throws -> [String: Any] {
        guard let name = imgDict["name"] as? String,
              let mimeType = imgDict["mimeType"] as? String,
              let dataUrl = imgDict["dataUrl"] as? String,
              let data = Self.decodeDataURLBytes(dataUrl),
              !data.isEmpty else {
            throw T3Error.requestFailed("图片数据无效。")
        }
        let createInput: [String: Any] = [
            "type": "image",
            "name": name,
            "mimeType": mimeType,
            "sizeBytes": data.count
        ]
        guard let result = try await requestRaw(method: "attachments.createUploadUrl", payload: createInput) as? [String: Any],
              let attachmentId = result["attachmentId"] as? String,
              let relativeUrl = result["relativeUrl"] as? String else {
            throw T3Error.requestFailed("创建图片上传地址失败。")
        }
        let cfg = await connection.currentConfig()
        guard let uploadURL = URL(string: relativeUrl, relativeTo: cfg.serverURL)?.absoluteURL else {
            throw T3Error.requestFailed("图片上传 URL 无效。")
        }
        var req = URLRequest(url: uploadURL)
        req.httpMethod = "POST"
        req.setValue(mimeType, forHTTPHeaderField: "Content-Type")
        if let token = cfg.bearerToken, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (_, response) = try await URLSession.shared.upload(for: req, from: data)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw T3Error.requestFailed("上传图片失败（HTTP \(http.statusCode)）。")
        }
        LocalUploadedImageCache.shared.store(data, for: attachmentId)
        return [
            "type": "image",
            "id": attachmentId,
            "name": name,
            "mimeType": mimeType,
            "sizeBytes": data.count
        ]
    }

    nonisolated static func decodeDataURLBytes(_ string: String) -> Data? {
        if let range = string.range(of: ";base64,", range: string.startIndex..<string.endIndex) {
            let b64 = String(string[range.upperBound...])
            return Data(base64Encoded: b64, options: .ignoreUnknownCharacters)
        }
        return Data(base64Encoded: string, options: .ignoreUnknownCharacters)
    }
}

struct StreamSubscription: Sendable {
    private weak var client: T3Client?
    let requestId: String

    nonisolated init(client: T3Client, requestId: String) {
        self.client = client
        self.requestId = requestId
    }

    nonisolated func cancel() async {
        await client?.cancel(requestId: requestId)
    }
}

extension T3Client {
    func subscribeShell(onItem: @escaping (ShellStreamItem) -> Void)
    async throws -> StreamSubscription {
        try await subscribe(method: "orchestration.subscribeShell", payload: [String: Any]()) { value in
            do {
                let item = try ShellStreamItem.decode(from: value)
                onItem(item)
            } catch {
                NSLog("Failed to decode shell stream item: \(error)")
            }
        }
    }

    func subscribeThread(threadId: ThreadID,
                         onItem: @escaping (ThreadStreamItem) -> Void)
    async throws -> StreamSubscription {
        try await subscribe(method: "orchestration.subscribeThread",
                            payload: ["threadId": threadId.rawValue]) { value in
            do {
                let item = try ThreadStreamItem.decode(from: value)
                onItem(item)
            } catch {
                NSLog("Failed to decode thread stream item: \(error)")
            }
        }
    }

    func subscribeServerConfigStream(onConfig: @escaping (ServerRuntimeConfig) -> Void,
                                     onPressure: @escaping (HostPressureModel) -> Void)
    async throws -> StreamSubscription {
        let payload: [String: Any] = [
            "usageLimitSources": true,
            "hostPressure": true
        ]
        return try await subscribe(method: "subscribeServerConfig", payload: payload) { value in
            guard let dict = value as? [String: Any] else { return }
            if let hpDict = dict["hostPressure"] as? [String: Any],
               let data = try? JSONSerialization.data(withJSONObject: hpDict),
               let decoded = try? JSONDecoder().decode(ServerHostPressurePayload.self, from: data) {
                onPressure(decoded.asModel)
            }
            let cfgSource = (dict["config"] as? [String: Any]) ?? dict
            if cfgSource["providers"] != nil,
               let data = try? JSONSerialization.data(withJSONObject: cfgSource),
               let cfg = try? JSONDecoder().decode(ServerRuntimeConfig.self, from: data) {
                onConfig(cfg)
            }
        }
    }

    private nonisolated static func composeTextWithContext(_ text: String,
                                                           context: [WorkspaceContextChip]) -> String {
        guard !context.isEmpty else { return text }
        var refs: [String] = []
        for chip in context {
            let token = chip.kind == .directory
                ? "@\(chip.path.hasSuffix("/") ? chip.path : chip.path + "/")"
                : "@\(chip.path)"
            if !text.contains(token) {
                refs.append(token)
            }
        }
        guard !refs.isEmpty else { return text }
        let prefix = refs.joined(separator: " ")
        return text.isEmpty ? prefix : "\(prefix)\n\(text)"
    }

    func dispatchTurnStart(threadId: ThreadID,
                           text: String,
                           attachments: [UploadImage] = [],
                           fileAttachments: [UploadLocalFile] = [],
                           workspaceContext: [WorkspaceContextChip] = [],
                           followUpMode: FollowUpBehavior? = nil,
                           freshContext: Bool = false,
                           modelSelection: ModelSelection?,
                           runtimeMode: RuntimeMode,
                           interactionMode: ProviderInteractionMode) async throws {
        let messageId = MessageID.newClientID().rawValue
        let commandId = CommandID.new().rawValue
        let now = ISO8601Decoder.formatter.string(from: Date())
        let composedText = Self.composeTextWithContext(text, context: workspaceContext)

        var encodedAttachments: [[String: Any]] = attachments.map { $0.encoded() }
        for file in fileAttachments {
            let uploaded = try await uploadFileAttachment(file)
            encodedAttachments.append(uploaded)
        }

        var payload: [String: Any] = [
            "type": "thread.turn.start",
            "commandId": commandId,
            "threadId": threadId.rawValue,
            "message": [
                "messageId": messageId,
                "role": "user",
                "text": composedText,
                "attachments": encodedAttachments
            ],
            "runtimeMode": runtimeMode.rawValue,
            "interactionMode": interactionMode.rawValue,
            "createdAt": now
        ]
        if let followUpMode {
            payload["followUpMode"] = followUpMode.rawValue
        }
        if freshContext {
            payload["freshContext"] = true
        }
        if let modelSelection {
            payload["modelSelection"] = modelSelection.encoded
        }
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func createThreadAndStart(project: ProjectShell,
                              text: String,
                              attachments: [UploadImage] = [],
                              fileAttachments: [UploadLocalFile] = [],
                              workspaceContext: [WorkspaceContextChip] = [],
                              workspaceMode: WorkspaceLaunchMode = .root,
                              baseBranch: String? = nil,
                              modelSelection: ModelSelection,
                              runtimeMode: RuntimeMode,
                              interactionMode: ProviderInteractionMode) async throws -> ThreadID {
        let threadId = ThreadID.new()
        let messageId = MessageID.newClientID().rawValue
        let commandId = CommandID.new().rawValue
        let now = ISO8601Decoder.formatter.string(from: Date())
        let composedText = Self.composeTextWithContext(text, context: workspaceContext)
        let titleSeed = Self.titleSeed(text: composedText, attachments: attachments, files: fileAttachments)

        var encodedAttachments: [[String: Any]] = attachments.map { $0.encoded() }
        for file in fileAttachments {
            let uploaded = try await uploadFileAttachment(file)
            encodedAttachments.append(uploaded)
        }

        var strategy: [String: Any] = ["type": workspaceMode.rawValue]
        if workspaceMode == .worktree {
            if let baseBranch, !baseBranch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                strategy["baseRef"] = baseBranch
                strategy["startFromOrigin"] = baseBranch.contains("/")
            }
        }

        let payload: [String: Any] = [
            "type": "thread.turn.start",
            "commandId": commandId,
            "threadId": threadId.rawValue,
            "message": [
                "messageId": messageId,
                "role": "user",
                "text": composedText,
                "attachments": encodedAttachments
            ],
            "modelSelection": modelSelection.encoded,
            "titleSeed": titleSeed,
            "runtimeMode": runtimeMode.rawValue,
            "interactionMode": interactionMode.rawValue,
            "bootstrap": [
                "createThread": [
                    "projectId": project.id.rawValue,
                    "title": titleSeed,
                    "modelSelection": modelSelection.encoded,
                    "runtimeMode": runtimeMode.rawValue,
                    "interactionMode": interactionMode.rawValue,
                    "workspaceStrategy": strategy,
                    "branch": NSNull(),
                    "worktreePath": NSNull(),
                    "createdAt": now
                ]
            ],
            "createdAt": now
        ]

        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
        return threadId
    }

    func getServerConfig() async throws -> ServerRuntimeConfig {
        let value = try await request(method: "server.getConfig", payload: [String: Any]())
        guard let value else {
            throw T3Error.decodingFailed("服务器返回的配置信息为空")
        }
        let data = try JSONSerialization.data(withJSONObject: value)
        return try JSONDecoder().decode(ServerRuntimeConfig.self, from: data)
    }

    // MARK: - Mutating orchestration commands

    func interruptTurn(threadId: ThreadID, turnId: TurnID? = nil) async throws {
        var payload: [String: Any] = [
            "type": "thread.turn.interrupt",
            "commandId": CommandID.new().rawValue,
            "threadId": threadId.rawValue,
            "createdAt": ISO8601Decoder.formatter.string(from: Date())
        ]
        if let turnId {
            payload["turnId"] = turnId.rawValue
        }
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func respondApproval(threadId: ThreadID,
                         requestId: ApprovalRequestID,
                         decision: ApprovalDecision) async throws {
        let payload: [String: Any] = [
            "type": "thread.approval.respond",
            "commandId": CommandID.new().rawValue,
            "threadId": threadId.rawValue,
            "requestId": requestId.rawValue,
            "decision": decision.rawValue,
            "createdAt": ISO8601Decoder.formatter.string(from: Date())
        ]
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func respondUserInput(threadId: ThreadID,
                          requestId: ApprovalRequestID,
                          answers: [String: Any]) async throws {
        let payload: [String: Any] = [
            "type": "thread.user-input.respond",
            "commandId": CommandID.new().rawValue,
            "threadId": threadId.rawValue,
            "requestId": requestId.rawValue,
            "answers": answers,
            "createdAt": ISO8601Decoder.formatter.string(from: Date())
        ]
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func answerSecretRequest(threadId: ThreadID,
                             turnItemId: String,
                             singleSecret: String? = nil,
                             fieldValues: [String: String]? = nil,
                             decline: Bool = false) async throws {
        let answer: [String: Any]
        if decline {
            answer = ["type": "decline"]
        } else if let fieldValues, !fieldValues.isEmpty {
            answer = ["type": "save", "values": fieldValues]
        } else if let singleSecret, !singleSecret.isEmpty {
            answer = ["type": "save", "secret": singleSecret]
        } else {
            throw T3Error.requestFailed("密钥内容不能为空。")
        }
        let payload: [String: Any] = [
            "threadId": threadId.rawValue,
            "turnItemId": turnItemId,
            "answer": answer
        ]
        _ = try await requestRaw(method: "secrets.answerRequest", payload: payload)
    }

    func setRuntimeMode(threadId: ThreadID, mode: RuntimeMode) async throws {
        let payload: [String: Any] = [
            "type": "thread.runtime-mode.set",
            "commandId": CommandID.new().rawValue,
            "threadId": threadId.rawValue,
            "runtimeMode": mode.rawValue,
            "createdAt": ISO8601Decoder.formatter.string(from: Date())
        ]
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func setInteractionMode(threadId: ThreadID, mode: ProviderInteractionMode) async throws {
        let payload: [String: Any] = [
            "type": "thread.interaction-mode.set",
            "commandId": CommandID.new().rawValue,
            "threadId": threadId.rawValue,
            "interactionMode": mode.rawValue,
            "createdAt": ISO8601Decoder.formatter.string(from: Date())
        ]
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func updateThreadModelSelection(threadId: ThreadID, modelSelection: ModelSelection) async throws {
        let payload: [String: Any] = [
            "type": "thread.meta.update",
            "commandId": CommandID.new().rawValue,
            "threadId": threadId.rawValue,
            "modelSelection": modelSelection.encoded
        ]
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func renameThread(threadId: ThreadID, title: String) async throws {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let payload: [String: Any] = [
            "type": "thread.meta.update",
            "commandId": CommandID.new().rawValue,
            "threadId": threadId.rawValue,
            "title": trimmed
        ]
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func regenerateThreadTitle(threadId: ThreadID) async throws {
        let payload: [String: Any] = [
            "type": "thread.metadata.update",
            "commandId": CommandID.new().rawValue,
            "threadId": threadId.rawValue,
            "regenerateTitle": true
        ]
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func pinThread(threadId: ThreadID) async throws {
        let payload: [String: Any] = [
            "type": "thread.pin",
            "commandId": CommandID.new().rawValue,
            "threadId": threadId.rawValue
        ]
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func unpinThread(threadId: ThreadID) async throws {
        let payload: [String: Any] = [
            "type": "thread.unpin",
            "commandId": CommandID.new().rawValue,
            "threadId": threadId.rawValue
        ]
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func settleThread(threadId: ThreadID) async throws {
        let payload: [String: Any] = [
            "type": "thread.settle",
            "commandId": CommandID.new().rawValue,
            "threadId": threadId.rawValue
        ]
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func unsettleThread(threadId: ThreadID) async throws {
        let payload: [String: Any] = [
            "type": "thread.unsettle",
            "commandId": CommandID.new().rawValue,
            "threadId": threadId.rawValue,
            "reason": "user"
        ]
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func snoozeThread(threadId: ThreadID, snoozedUntil: String) async throws {
        let payload: [String: Any] = [
            "type": "thread.snooze",
            "commandId": CommandID.new().rawValue,
            "threadId": threadId.rawValue,
            "snoozedUntil": snoozedUntil
        ]
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func unsnoozeThread(threadId: ThreadID) async throws {
        let payload: [String: Any] = [
            "type": "thread.unsnooze",
            "commandId": CommandID.new().rawValue,
            "threadId": threadId.rawValue,
            "reason": "user"
        ]
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func cancelQueuedRun(threadId: ThreadID, runId: String) async throws {
        let payload: [String: Any] = [
            "type": "queued-run.cancel",
            "commandId": CommandID.new().rawValue,
            "threadId": threadId.rawValue,
            "runId": runId
        ]
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func editQueuedRun(threadId: ThreadID, runId: String, text: String) async throws {
        let payload: [String: Any] = [
            "type": "queued-run.edit",
            "commandId": CommandID.new().rawValue,
            "threadId": threadId.rawValue,
            "runId": runId,
            "text": text
        ]
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func promoteQueuedRunToSteer(threadId: ThreadID, queuedRunId: String, targetRunId: String) async throws {
        let payload: [String: Any] = [
            "type": "queued-message.promote-to-steer",
            "commandId": CommandID.new().rawValue,
            "threadId": threadId.rawValue,
            "queuedRunId": queuedRunId,
            "targetRunId": targetRunId
        ]
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func stopSubagent(threadId: ThreadID, subagentId: String) async throws {
        let payload: [String: Any] = [
            "type": "subagent.stop",
            "commandId": CommandID.new().rawValue,
            "threadId": threadId.rawValue,
            "subagentId": subagentId
        ]
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func archiveThread(threadId: ThreadID) async throws {
        let payload: [String: Any] = [
            "type": "thread.archive",
            "commandId": CommandID.new().rawValue,
            "threadId": threadId.rawValue
        ]
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func unarchiveThread(threadId: ThreadID) async throws {
        let payload: [String: Any] = [
            "type": "thread.unarchive",
            "commandId": CommandID.new().rawValue,
            "threadId": threadId.rawValue
        ]
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func deleteThread(threadId: ThreadID) async throws {
        let payload: [String: Any] = [
            "type": "thread.delete",
            "commandId": CommandID.new().rawValue,
            "threadId": threadId.rawValue
        ]
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func stopSession(threadId: ThreadID) async throws {
        let payload: [String: Any] = [
            "type": "thread.session.stop",
            "commandId": CommandID.new().rawValue,
            "threadId": threadId.rawValue,
            "createdAt": ISO8601Decoder.formatter.string(from: Date())
        ]
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func startTurnFromProposedPlan(threadId: ThreadID,
                                   planId: String,
                                   sourceThreadId: ThreadID,
                                   modelSelection: ModelSelection,
                                   runtimeMode: RuntimeMode,
                                   interactionMode: ProviderInteractionMode) async throws {
        let messageId = MessageID.newClientID().rawValue
        let commandId = CommandID.new().rawValue
        let now = ISO8601Decoder.formatter.string(from: Date())
        let payload: [String: Any] = [
            "type": "thread.turn.start",
            "commandId": commandId,
            "threadId": threadId.rawValue,
            "message": [
                "messageId": messageId,
                "role": "user",
                "text": "Implement the proposed plan.",
                "attachments": []
            ],
            "modelSelection": modelSelection.encoded,
            "runtimeMode": runtimeMode.rawValue,
            "interactionMode": interactionMode.rawValue,
            "sourceProposedPlan": [
                "threadId": sourceThreadId.rawValue,
                "planId": planId
            ],
            "createdAt": now
        ]
        _ = try await request(method: "orchestration.dispatchCommand", payload: payload)
    }

    func searchThreads(query: String, limit: Int = 30) async throws -> [ThreadSearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let payload: [String: Any] = [
            "query": String(trimmed.prefix(200)),
            "limit": limit
        ]
        guard let raw = try await requestRaw(method: "orchestration.searchThreads", payload: payload) as? [String: Any] else {
            return []
        }
        let entries = (raw["results"] as? [[String: Any]])
            ?? (raw["matches"] as? [[String: Any]])
            ?? (raw["threads"] as? [[String: Any]])
            ?? []
        return entries.compactMap { item in
            guard let idStr = (item["threadId"] as? String) ?? (item["id"] as? String) else { return nil }
            let projId = (item["projectId"] as? String).map(ProjectID.init(rawValue:))
            let title = (item["title"] as? String) ?? idStr
            let snippet = (item["snippet"] as? String) ?? (item["preview"] as? String)
            let updated = (item["updatedAt"] as? String).flatMap(ISO8601Decoder.parse)
            return ThreadSearchHit(
                threadId: ThreadID(rawValue: idStr),
                projectId: projId,
                title: title,
                snippet: snippet,
                updatedAt: updated
            )
        }
    }

    private static func titleSeed(text: String,
                                  attachments: [UploadImage],
                                  files: [UploadLocalFile] = []) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let seed: String
        if !trimmed.isEmpty {
            seed = trimmed
        } else if let first = attachments.first {
            seed = "图片：\(first.name)"
        } else if let file = files.first {
            seed = "文件：\(file.name)"
        } else {
            seed = "新会话"
        }
        if seed.count <= 80 {
            return seed
        }
        return String(seed.prefix(77)) + "..."
    }

    // MARK: - Git / VCS

    func refreshVcsStatus(cwd: String) async throws -> VcsStatusSummary {
        let payload: [String: Any] = ["cwd": cwd]
        guard let value = try await request(method: "vcs.refreshStatus", payload: payload) else {
            throw T3Error.decodingFailed("Git 状态响应为空")
        }
        return try VcsStatusSummary.decode(from: value)
    }

    func vcsPull(cwd: String) async throws -> VcsPullSummary {
        let payload: [String: Any] = ["cwd": cwd]
        guard let value = try await request(method: "vcs.pull", payload: payload) else {
            throw T3Error.decodingFailed("Git 拉取响应为空")
        }
        return try VcsPullSummary.decode(from: value)
    }

    func listVcsRefs(cwd: String, query: String? = nil, limit: Int = 100) async throws -> [VcsRefItem] {
        var payload: [String: Any] = [
            "cwd": cwd,
            "includeMatchingRemoteRefs": true,
            "limit": limit
        ]
        if let query, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["query"] = query.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let dict = try await requestRaw(method: "vcs.listRefs", payload: payload) as? [String: Any],
              let refs = dict["refs"] as? [[String: Any]] else {
            return []
        }
        return refs.compactMap { item in
            guard let name = item["name"] as? String else { return nil }
            return VcsRefItem(
                name: name,
                isRemote: (item["isRemote"] as? Bool) ?? false,
                isCurrent: (item["current"] as? Bool) ?? false,
                isDefault: (item["isDefault"] as? Bool) ?? false,
                worktreePath: item["worktreePath"] as? String
            )
        }
    }

    func switchVcsRef(cwd: String, refName: String) async throws {
        let payload: [String: Any] = ["cwd": cwd, "refName": refName]
        _ = try await requestRaw(method: "vcs.switchRef", payload: payload)
    }

    func createVcsRef(cwd: String, refName: String, switchRef: Bool = true) async throws {
        let payload: [String: Any] = ["cwd": cwd, "refName": refName, "switchRef": switchRef]
        _ = try await requestRaw(method: "vcs.createRef", payload: payload)
    }

    func runGitStackedAction(cwd: String,
                             action: GitStackedAction,
                             commitMessage: String? = nil,
                             threadId: ThreadID? = nil,
                             projectId: ProjectID? = nil) async throws -> GitActionSummary {
        let actionId = UUID().uuidString
        var payload: [String: Any] = [
            "actionId": actionId,
            "cwd": cwd,
            "action": action.rawValue
        ]
        if let commitMessage {
            let trimmed = commitMessage.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                payload["commitMessage"] = trimmed
            }
        }
        if let threadId { payload["threadId"] = threadId.rawValue }
        if let projectId { payload["projectId"] = projectId.rawValue }

        return try await withCheckedThrowingContinuation { continuation in
            var didResume = false
            let lock = NSLock()

            func resumeOnce(_ result: Result<GitActionSummary, Error>) {
                lock.lock()
                defer { lock.unlock() }
                guard !didResume else { return }
                didResume = true
                continuation.resume(with: result)
            }

            Task {
                do {
                    let subscription = try await subscribe(method: "git.runStackedAction", payload: payload) { value in
                        guard let dict = value as? [String: Any],
                              let kind = dict["kind"] as? String else { return }
                        switch kind {
                        case "action_finished":
                            let result = (dict["result"] as? [String: Any]) ?? [:]
                            let toast = (result["toast"] as? [String: Any]) ?? [:]
                            let pr = result["pr"] as? [String: Any]
                            let title = (toast["title"] as? String) ?? "操作完成"
                            let description = toast["description"] as? String
                            resumeOnce(.success(.init(
                                toastTitle: title,
                                toastDescription: description,
                                prURL: pr?["url"] as? String
                            )))
                        case "action_failed":
                            let message = (dict["message"] as? String) ?? "Git 操作失败。"
                            resumeOnce(.failure(T3Error.requestFailed(message)))
                        default:
                            break
                        }
                    }

                    Task.detached {
                        try? await Task.sleep(nanoseconds: 120_000_000_000)
                        await subscription.cancel()
                        resumeOnce(.failure(T3Error.requestFailed("Git 操作超时。")))
                    }
                } catch {
                    resumeOnce(.failure(error))
                }
            }
        }
    }
}

struct UploadImage: Sendable {
    let name: String
    let mimeType: String
    let sizeBytes: Int
    let dataURL: String

    nonisolated func encoded() -> [String: Any] {
        [
            "type": "image",
            "name": name,
            "mimeType": mimeType,
            "sizeBytes": sizeBytes,
            "dataUrl": dataURL
        ]
    }
}

struct UploadLocalFile: Identifiable, Sendable {
    let id = UUID()
    let name: String
    let mimeType: String
    let data: Data
}
