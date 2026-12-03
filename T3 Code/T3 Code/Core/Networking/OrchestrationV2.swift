import Foundation

/// Adapts protocol 2 records to the app's timeline and command interfaces.
/// Instances are owned by T3Client and accessed only on that actor.
final class OrchestrationV2 {
    struct Operation {
        let method: String
        let payload: [String: Any]
    }

    private var projections: [String: [String: Any]] = [:]
    private var shells: [String: [String: Any]] = [:]
    private var projects: [String: [String: Any]] = [:]

    /// Coalesces a burst of thread stream items arriving in a single WebSocket chunk
    /// so `normalizeProjection` only runs once per chunk instead of once per delta.
    func streamChunk(_ values: [Any], method: String, input: Any) throws -> [Any] {
        guard method == "orchestration.subscribeThread",
              values.count > 1,
              let threadId = (input as? [String: Any])?["threadId"] as? String else {
            var out: [Any] = []
            out.reserveCapacity(values.count)
            for v in values {
                if let adapted = try streamItem(v, method: method, input: input) {
                    out.append(adapted)
                }
            }
            return out
        }

        var latestSequence: Int?
        for v in values {
            if let seq = ingestThreadStreamItem(v, threadId: threadId) {
                latestSequence = seq
            }
        }
        guard let seq = latestSequence, let projection = projections[threadId] else {
            return []
        }
        return [["kind": "snapshot", "snapshot": ["snapshotSequence": seq, "thread": normalizeProjection(projection)]]]
    }

    private func ingestThreadStreamItem(_ value: Any, threadId: String) -> Int? {
        guard let item = value as? [String: Any], let kind = item["kind"] as? String else { return nil }
        if kind == "synchronized" || kind == "unknown-event" { return nil }
        let sequence = item["snapshotSequence"] as? Int ?? item["sequence"] as? Int ?? 0
        if kind == "snapshot", let projection = item["projection"] as? [String: Any] {
            projections[threadId] = projection
            return sequence
        }
        if kind == "event", let event = item["event"] as? [String: Any],
           let type = event["type"] as? String, let payload = event["payload"] as? [String: Any],
           var projection = projections[threadId] {
            applyEventToProjection(&projection, type: type, payload: payload, occurredAt: event["occurredAt"])
            projections[threadId] = projection
            return sequence
        }
        return nil
    }

    private func applyEventToProjection(_ projection: inout [String: Any],
                                        type: String,
                                        payload: [String: Any],
                                        occurredAt: Any?) {
        if type.hasPrefix("thread."), payload["modelSelection"] != nil {
            projection["thread"] = payload
        } else {
            let collections = ["run": "runs", "run-attempt": "attempts", "node": "nodes", "subagent": "subagents",
                               "provider-session": "providerSessions", "provider-thread": "providerThreads",
                               "provider-turn": "providerTurns", "runtime-request": "runtimeRequests",
                               "message": "messages", "turn-item": "turnItems", "plan": "plans"]
            if type == "provider-session.detached", let id = payload["providerSessionId"] as? String {
                projection["providerSessions"] = records(projection, "providerSessions").filter { $0["id"] as? String != id }
            } else if let prefix = type.split(separator: ".").first.map(String.init),
                      let collection = collections[prefix], let id = payload["id"] as? String {
                var values = records(projection, collection)
                if let index = values.firstIndex(where: { $0["id"] as? String == id }) { values[index] = payload }
                else { values.append(payload) }
                projection[collection] = values
            }
        }
        projection["updatedAt"] = occurredAt ?? projection["updatedAt"]
    }

    func streamItem(_ value: Any, method: String, input: Any) throws -> Any? {
        guard var item = value as? [String: Any], let kind = item["kind"] as? String else { return value }
        if kind == "synchronized" || kind == "unknown-event" { return nil }
        if method == "orchestration.subscribeShell" {
            if kind == "snapshot", var snapshot = item["snapshot"] as? [String: Any] {
                let threads = (snapshot["threads"] as? [[String: Any]] ?? []) + (snapshot["archivedThreads"] as? [[String: Any]] ?? [])
                if item["resolvedRepositoryIdentityRoots"] == nil {
                    shells.removeAll()
                    projects.removeAll()
                }
                for thread in threads { if let id = thread["id"] as? String { shells[id] = thread } }
                for project in records(snapshot, "projects") { if let id = project["id"] as? String { projects[id] = project } }
                snapshot["threads"] = shells.values.map(normalizeShell)
                snapshot["projects"] = projects.values.sorted { ($0["id"] as? String ?? "") < ($1["id"] as? String ?? "") }
                snapshot["updatedAt"] = latestDate(Array(shells.values), fallback: "1970-01-01T00:00:00Z")
                item["snapshot"] = snapshot
            } else {
                let aliases = ["project.updated": "project-upserted", "project.removed": "project-removed",
                               "thread.updated": "thread-upserted", "thread.removed": "thread-removed"]
                guard let translated = aliases[kind] else { return nil }
                item["kind"] = translated
                if let project = item["project"] as? [String: Any], let id = project["id"] as? String { projects[id] = project }
                if kind == "project.removed", let id = item["projectId"] as? String {
                    projects.removeValue(forKey: id)
                    shells = shells.filter { $0.value["projectId"] as? String != id }
                }
                if kind == "thread.removed", let id = item["threadId"] as? String { shells.removeValue(forKey: id) }
                if let thread = item["thread"] as? [String: Any] {
                    if let id = thread["id"] as? String { shells[id] = thread }
                    item["thread"] = normalizeShell(thread)
                }
            }
            return item
        }
        guard method == "orchestration.subscribeThread",
              let threadId = (input as? [String: Any])?["threadId"] as? String else { return value }
        let sequence = item["snapshotSequence"] as? Int ?? item["sequence"] as? Int ?? 0
        if kind == "snapshot", let projection = item["projection"] as? [String: Any] {
            projections[threadId] = projection
        } else if kind == "event", let event = item["event"] as? [String: Any],
                  let type = event["type"] as? String, let payload = event["payload"] as? [String: Any],
                  var projection = projections[threadId] {
            if type.hasPrefix("thread."), payload["modelSelection"] != nil {
                projection["thread"] = payload
            } else {
                let collections = ["run": "runs", "run-attempt": "attempts", "node": "nodes", "subagent": "subagents",
                                   "provider-session": "providerSessions", "provider-thread": "providerThreads",
                                   "provider-turn": "providerTurns", "runtime-request": "runtimeRequests",
                                   "message": "messages", "turn-item": "turnItems", "plan": "plans"]
                if type == "provider-session.detached", let id = payload["providerSessionId"] as? String {
                    projection["providerSessions"] = records(projection, "providerSessions").filter { $0["id"] as? String != id }
                } else if let prefix = type.split(separator: ".").first.map(String.init),
                          let collection = collections[prefix], let id = payload["id"] as? String {
                    var values = records(projection, collection)
                    if let index = values.firstIndex(where: { $0["id"] as? String == id }) { values[index] = payload }
                    else { values.append(payload) }
                    projection[collection] = values
                }
            }
            projection["updatedAt"] = event["occurredAt"] ?? projection["updatedAt"]
            projections[threadId] = projection
        } else { return nil }
        guard let projection = projections[threadId] else { return nil }
        return ["kind": "snapshot", "snapshot": ["snapshotSequence": sequence, "thread": normalizeProjection(projection)]]
    }

    func operations(for command: [String: Any]) throws -> [Operation] {
        guard let type = command["type"] as? String else { throw T3Error.requestFailed("会话命令缺少类型。") }
        var value = command
        value.removeValue(forKey: "createdAt")
        switch type {
        case "thread.turn.start":
            guard let message = value["message"] as? [String: Any], let threadId = value["threadId"] as? String else {
                throw T3Error.requestFailed("消息内容无效。")
            }
            if let bootstrap = value["bootstrap"] as? [String: Any], let creation = bootstrap["createThread"] as? [String: Any] {
                var launch = creation
                launch.removeValue(forKey: "createdAt")
                launch.removeValue(forKey: "branch")
                launch.removeValue(forKey: "worktreePath")
                launch["commandId"] = value["commandId"]
                launch["threadId"] = threadId
                launch["creationSource"] = "mobile"
                if launch["workspaceStrategy"] == nil {
                    launch["workspaceStrategy"] = ["type": "root"]
                }
                var initialMessage: [String: Any] = [
                    "messageId": message["messageId"] ?? UUID().uuidString,
                    "text": message["text"] ?? "",
                    "attachments": message["attachments"] ?? []
                ]
                if let context = message["context"] {
                    initialMessage["context"] = context
                }
                launch["initialMessage"] = initialMessage
                return [Operation(method: "orchestration.launchThread", payload: launch)]
            }
            var operations: [Operation] = []
            let thread = projections[threadId]?["thread"] as? [String: Any] ?? shells[threadId]
            for (field, commandType) in [("runtimeMode", "thread.runtime-mode.set"), ("interactionMode", "thread.interaction-mode.set")] {
                if let desired = value[field] as? String, let current = thread?[field] as? String, desired != current {
                    operations.append(Operation(method: "orchestration.dispatchCommand", payload: [
                        "type": commandType,
                        "commandId": UUID().uuidString,
                        "threadId": threadId,
                        field: desired
                    ]))
                }
            }
            var dispatch: [String: Any] = [
                "type": "message.dispatch",
                "commandId": value["commandId"] ?? UUID().uuidString,
                "createdBy": "user",
                "creationSource": "mobile",
                "threadId": threadId,
                "messageId": message["messageId"] ?? UUID().uuidString,
                "text": message["text"] ?? "",
                "attachments": message["attachments"] ?? []
            ]
            if let context = message["context"] { dispatch["context"] = context }
            if let fresh = value["freshContext"] as? Bool, fresh { dispatch["freshContext"] = true }
            if let model = value["modelSelection"] { dispatch["modelSelection"] = model }
            if let source = value["sourceProposedPlan"] { dispatch["sourcePlanRef"] = source }

            let requestedFollowUp = value["followUpMode"] as? String
            if let activeRun = activeRunId(threadId), (value["freshContext"] as? Bool) != true {
                switch requestedFollowUp {
                case "queue":
                    dispatch["dispatchMode"] = ["type": "queue_after_active"]
                case "restart":
                    dispatch["dispatchMode"] = ["type": "restart_active", "targetRunId": activeRun]
                default:
                    dispatch["dispatchMode"] = ["type": "steer_active", "targetRunId": activeRun]
                }
            } else {
                dispatch["dispatchMode"] = ["type": "start_immediately"]
            }
            operations.append(Operation(method: "orchestration.dispatchCommand", payload: dispatch))
            return operations
        case "thread.turn.interrupt":
            if let run = (value["threadId"] as? String).flatMap(activeRunId) ?? value["turnId"] as? String {
                value["type"] = "run.interrupt"
                value["runId"] = run
                value.removeValue(forKey: "turnId")
            } else {
                value["type"] = "thread.stop"
            }
        case "thread.session.stop":
            value["type"] = "thread.stop"
        case "thread.approval.respond", "thread.user-input.respond":
            value["type"] = "runtime-request.respond"
        case "thread.meta.update":
            value["type"] = value["modelSelection"] == nil ? "thread.metadata.update" : "thread.model-selection.set"
        case "thread.unsettle", "thread.unsnooze":
            if value["reason"] == nil { value["reason"] = "user" }
        default:
            break
        }
        return [Operation(method: "orchestration.dispatchCommand", payload: value)]
    }

    private func activeRunId(_ threadId: String) -> String? {
        if let projection = projections[threadId], let run = records(projection, "runs").last(where: {
            ["preparing", "starting", "running", "waiting"].contains($0["status"] as? String ?? "")
        }) {
            return run["id"] as? String
        }
        return shells[threadId]?["activeRunId"] as? String
    }

    func normalizeShellRecord(_ source: [String: Any]) -> [String: Any] {
        normalizeShell(source)
    }

    private func normalizeShell(_ source: [String: Any]) -> [String: Any] {
        var thread = source
        let pending = source["pendingRuntimeRequest"] as? [String: Any]
        thread["hasPendingUserInput"] = pending?["kind"] as? String == "user_input"
        thread["hasPendingApprovals"] = pending != nil && pending?["kind"] as? String != "user_input"
        thread["hasPendingSecretRequest"] = (source["hasPendingSecretRequest"] as? Bool) ?? false
        if let q = source["queuedRunCount"] as? Int {
            thread["queuedCount"] = q
        } else if let q = source["queuedMessagesCount"] as? Int {
            thread["queuedCount"] = q
        }
        if let pr = source["linkedPullRequest"] as? [String: Any] {
            thread["linkedPullRequestNumber"] = pr["number"]
            thread["linkedPullRequestURL"] = pr["url"]
        } else if let prs = source["pullRequests"] as? [[String: Any]], let first = prs.first {
            thread["linkedPullRequestNumber"] = first["number"]
            thread["linkedPullRequestURL"] = first["url"]
        }
        if let id = source["latestRunId"] as? String {
            let fallback = source["updatedAt"] as? String ?? "1970-01-01T00:00:00Z"
            thread["latestTurn"] = [
                "turnId": id,
                "state": state(source["status"] as? String),
                "requestedAt": source["latestRunRequestedAt"] as? String ?? fallback,
                "startedAt": source["latestRunStartedAt"] ?? NSNull(),
                "completedAt": source["latestRunCompletedAt"] ?? NSNull()
            ]
        }
        return thread
    }

    private func normalizeProjection(_ projection: [String: Any]) -> [String: Any] {
        var thread = projection["thread"] as? [String: Any] ?? [:]
        let threadId = thread["id"] as? String ?? ""
        let fallback = projection["updatedAt"] as? String ?? thread["updatedAt"] as? String ?? "1970-01-01T00:00:00Z"
        let runs = records(projection, "runs")
        if let run = runs.max(by: { ($0["ordinal"] as? Int ?? 0) < ($1["ordinal"] as? Int ?? 0) }) {
            thread["latestTurn"] = [
                "turnId": run["id"] ?? "",
                "state": state(run["status"] as? String),
                "requestedAt": run["requestedAt"] ?? fallback,
                "startedAt": run["startedAt"] ?? NSNull(),
                "completedAt": run["completedAt"] ?? NSNull()
            ]
        }
        thread["completedTurnCount"] = runs.filter { ($0["status"] as? String) == "completed" }.count

        var messages = records(projection, "messages")
        var existingMessageIds = Set(messages.compactMap { $0["id"] as? String })
        let inheritedItems = records(projection, "visibleTurnItems").compactMap { $0["item"] as? [String: Any] }
        for item in inheritedItems {
            guard let type = item["type"] as? String, ["user_message", "assistant_message"].contains(type),
                  let id = item["messageId"] as? String, existingMessageIds.insert(id).inserted else { continue }
            messages.append([
                "id": id,
                "role": type == "user_message" ? "user" : "assistant",
                "text": item["text"] ?? "",
                "streaming": item["streaming"] ?? false,
                "attachments": item["attachments"] ?? [],
                "runId": item["runId"] ?? NSNull(),
                "createdAt": item["startedAt"] as? String ?? item["updatedAt"] as? String ?? fallback,
                "updatedAt": item["updatedAt"] ?? fallback
            ])
        }
        thread["messages"] = messages.map { message in
            var result = message
            result["turnId"] = message["runId"]
            return result
        }

        // Queued runs
        let queuedRuns: [[String: Any]] = runs.filter { ($0["status"] as? String) == "queued" }.map { run in
            let runId = run["id"] as? String ?? UUID().uuidString
            let matchingMsg = messages.first { ($0["runId"] as? String) == runId && ($0["role"] as? String) == "user" }
            let text = (run["text"] as? String) ?? (matchingMsg?["text"] as? String) ?? "排队中的消息"
            let attachmentsCount = (matchingMsg?["attachments"] as? [Any])?.count ?? 0
            return [
                "id": runId,
                "text": text,
                "createdAt": run["requestedAt"] ?? fallback,
                "attachmentsCount": attachmentsCount
            ]
        }
        thread["queuedRuns"] = queuedRuns

        // Subagents
        let subagents: [[String: Any]] = records(projection, "subagents").map { sub in
            var out: [String: Any] = [
                "id": sub["id"] ?? UUID().uuidString,
                "title": sub["role"] ?? sub["title"] ?? sub["typeName"] ?? "子智能体",
                "status": sub["status"] ?? "running",
                "updatedAt": sub["updatedAt"] ?? fallback
            ]
            if let child = sub["childThreadId"] ?? sub["threadId"] { out["childThreadId"] = child }
            if let model = sub["model"] { out["model"] = model }
            if let outcome = sub["outcome"] as? [String: Any], let res = outcome["result"] as? String {
                out["summary"] = res
            }
            return out
        }
        thread["subagents"] = subagents

        let sessions = records(projection, "providerSessions")
        if let session = sessions.max(by: { ($0["updatedAt"] as? String ?? "") < ($1["updatedAt"] as? String ?? "") }) {
            let status = session["status"] as? String ?? "ready"
            thread["session"] = [
                "threadId": threadId,
                "status": status == "waiting" ? "running" : status,
                "providerName": session["driver"] ?? NSNull(),
                "providerInstanceId": session["providerInstanceId"] ?? NSNull(),
                "runtimeMode": thread["runtimeMode"] ?? "approval-required",
                "activeTurnId": activeRunId(threadId) as Any? ?? NSNull(),
                "lastError": session["lastError"] ?? NSNull(),
                "updatedAt": session["updatedAt"] ?? fallback
            ]
        }

        var items = records(projection, "turnItems")
        var existingItemIds = Set(items.compactMap { $0["id"] as? String })
        for item in inheritedItems {
            if let id = item["id"] as? String {
                if existingItemIds.insert(id).inserted {
                    items.append(item)
                }
            } else {
                items.append(item)
            }
        }

        // Pending secret requests (#44810)
        let pendingSecrets: [[String: Any]] = items.compactMap { item in
            guard (item["type"] as? String) == "secret_request" else { return nil }
            let status = (item["secretStatus"] as? String) ?? (item["status"] as? String) ?? "pending"
            guard status == "pending" else { return nil }
            var dict: [String: Any] = [
                "turnItemId": item["id"] ?? item["turnItemId"] ?? UUID().uuidString,
                "label": item["label"] ?? "密钥请求",
                "reason": item["reason"] ?? "",
                "createdAt": item["startedAt"] ?? item["updatedAt"] ?? fallback
            ]
            if let url = item["url"] { dict["url"] = url }
            if let placeholder = item["placeholder"] { dict["placeholder"] = placeholder }
            if let delivery = item["delivery"] { dict["delivery"] = delivery }
            if let fields = item["fields"] { dict["fields"] = fields }
            return dict
        }
        thread["pendingSecretRequests"] = pendingSecrets

        let pending = records(projection, "runtimeRequests").filter { $0["status"] as? String == "pending" }
        var activities: [[String: Any]] = []
        for request in pending {
            guard let id = request["id"] as? String else { continue }
            let item = items.first { $0["requestId"] as? String == id } ?? [:]
            let kind = request["kind"] as? String ?? "command"
            var payload: [String: Any] = [
                "requestId": id,
                "requestKind": kind,
                "detail": item["prompt"] ?? item["reason"] ?? item["title"] ?? "需要确认"
            ]
            payload["questions"] = item["questions"] ?? []
            activities.append([
                "id": "request:" + id,
                "kind": kind == "user_input" ? "user-input.requested" : "approval.requested",
                "summary": kind == "user_input" ? "需要补充信息" : "需要审批",
                "tone": "approval",
                "createdAt": request["createdAt"] ?? fallback,
                "payload": payload
            ])
        }
        for item in items {
            let type = item["type"] as? String ?? ""
            guard ["command_execution", "file_change", "reasoning", "dynamic_tool", "provider_error", "file_search", "web_search"].contains(type) else { continue }
            let running = isActive(item["status"] as? String)
            let title = item["title"] as? String ?? [
                "command_execution": "执行命令",
                "file_change": "修改文件",
                "reasoning": "思考",
                "dynamic_tool": "调用工具",
                "file_search": "搜索文件",
                "web_search": "网页搜索",
                "provider_error": "服务商错误"
            ][type] ?? "工具活动"
            var details: [String: Any] = [:]
            if type == "command_execution" { details["command"] = item["input"] }
            if let file = item["fileName"] as? String { details["changedFiles"] = [file] }
            else if let files = item["changedFiles"] as? [String] { details["changedFiles"] = files }
            if type == "dynamic_tool" {
                let imgCount = Self.countToolOutputImages(item["output"])
                if imgCount > 0, let itemId = item["id"] as? String {
                    details["toolOutputImageCount"] = imgCount
                    details["turnItemId"] = itemId
                    details["threadId"] = threadId
                }
                if let structured = Self.extractDynamicToolResultData(item["output"]) {
                    if let hr = structured["htmlRender"] as? [String: Any],
                       let attId = hr["attachmentId"] as? String, !attId.isEmpty {
                        let hrTitle = (hr["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "HTML 预览"
                        let hrHeight: Int
                        if let i = hr["height"] as? Int {
                            hrHeight = i
                        } else if let d = hr["height"] as? Double, d.isFinite {
                            hrHeight = Int(d.rounded())
                        } else {
                            hrHeight = 320
                        }
                        details["htmlRender"] = [
                            "attachmentId": attId,
                            "title": hrTitle.isEmpty ? "HTML 预览" : hrTitle,
                            "height": min(2000, max(80, hrHeight))
                        ]
                    }
                    if let mcp = structured["t3McpApp"] as? [String: Any],
                       let attId = mcp["attachmentId"] as? String, !attId.isEmpty,
                       let server = mcp["server"] as? String, !server.isEmpty,
                       let tool = mcp["tool"] as? String, !tool.isEmpty,
                       let resourceUri = mcp["resourceUri"] as? String, resourceUri.hasPrefix("ui://") {
                        details["t3McpApp"] = [
                            "attachmentId": attId,
                            "server": server,
                            "tool": tool,
                            "resourceUri": resourceUri
                        ]
                    }
                    if let sent = structured["sentMessage"] as? String, !sent.isEmpty {
                        details["sentMessage"] = sent
                    }
                }
            }
            let detailString = (details["sentMessage"] as? String) ?? Self.extractActivityDetailText(item: item)
            let payload: [String: Any] = [
                "title": title,
                "itemType": type,
                "detail": detailString,
                "data": ["item": details]
            ]
            activities.append([
                "id": item["id"] ?? UUID().uuidString,
                "kind": running ? "tool.updated" : "tool.completed",
                "summary": title,
                "tone": type == "reasoning" ? "thinking" : "tool",
                "createdAt": item["startedAt"] as? String ?? item["updatedAt"] as? String ?? fallback,
                "turnId": item["runId"] ?? NSNull(),
                "payload": payload
            ])
        }
        thread["activities"] = activities
        thread["proposedPlans"] = records(projection, "plans").filter { $0["kind"] as? String == "proposed_plan" }.map { plan in
            [
                "id": plan["id"] ?? "",
                "turnId": plan["runId"] ?? NSNull(),
                "planMarkdown": plan["markdown"] ?? "",
                "createdAt": fallback,
                "updatedAt": fallback,
                "implementedAt": plan["status"] as? String == "completed" ? fallback as Any : NSNull()
            ]
        }
        return thread
    }

    private func records(_ object: [String: Any], _ key: String) -> [[String: Any]] { object[key] as? [[String: Any]] ?? [] }
    private func latestDate(_ records: [[String: Any]], fallback: String) -> String { records.compactMap { $0["updatedAt"] as? String }.max() ?? fallback }
    private func isActive(_ value: String?) -> Bool { ["queued", "preparing", "starting", "running", "waiting", "pending"].contains(value ?? "") }
    private func state(_ value: String?) -> String {
        if isActive(value) { return "running" }
        if value == "failed" || value == "error" { return "error" }
        if value == "cancelled" || value == "interrupted" { return "interrupted" }
        return "completed"
    }

    private nonisolated static func countToolOutputImages(_ output: Any?) -> Int {
        guard let output else { return 0 }
        let blocks: [Any]
        if let arr = output as? [Any] {
            blocks = arr
        } else if let dict = output as? [String: Any], let content = dict["content"] as? [Any] {
            blocks = content
        } else {
            blocks = [output]
        }
        var count = 0
        for block in blocks {
            guard let dict = block as? [String: Any],
                  (dict["type"] as? String) == "image" else { continue }
            let source = dict["source"] as? [String: Any]
            let mime = (source?["media_type"] as? String) ?? (dict["mimeType"] as? String) ?? ""
            if mime.lowercased().hasPrefix("image/") {
                count += 1
                if count >= 8 { break }
            }
        }
        return count
    }

    private nonisolated static func extractDynamicToolResultData(_ value: Any?, depth: Int = 0) -> [String: Any]? {
        guard depth <= 5, let value, !(value is NSNull) else { return nil }
        if let str = value as? String {
            guard str.utf8.count <= 32_768 else { return nil }
            let marker = "\nCommand output:\n"
            let candidate: String
            if let range = str.range(of: marker) {
                candidate = String(str[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                candidate = str.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard candidate.first == "{" || candidate.first == "[",
                  let data = candidate.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: data) else {
                return nil
            }
            return extractDynamicToolResultData(parsed, depth: depth + 1)
        }
        if let arr = value as? [Any] {
            for elem in arr.prefix(32) {
                if let block = elem as? [String: Any] {
                    if let textObj = block["text"] as? [String: Any],
                       let nested = extractDynamicToolResultData(textObj["text"] ?? textObj, depth: depth + 1) {
                        return nested
                    }
                    if let textStr = block["text"] as? String,
                       let nested = extractDynamicToolResultData(textStr, depth: depth + 1) {
                        return nested
                    }
                }
            }
            return nil
        }
        guard let dict = value as? [String: Any] else { return nil }
        let isFailed = (dict["isError"] as? Bool == true)
            || (dict["is_error"] as? Bool == true)
            || (dict["_tag"] as? String == "OrchestratorMcpFailure")
            || (dict["error"] != nil && !(dict["error"] is NSNull))
        if isFailed { return nil }

        if dict["htmlRender"] != nil || dict["t3McpApp"] != nil || dict["sentMessage"] != nil {
            return dict
        }
        if let structured = dict["structuredContent"] {
            return extractDynamicToolResultData(structured, depth: depth + 1)
        }
        if let content = dict["content"] {
            return extractDynamicToolResultData(content, depth: depth + 1)
        }
        if let outStr = dict["output"] as? String {
            return extractDynamicToolResultData(outStr, depth: depth + 1)
        }
        return dict
    }

    private nonisolated static func extractActivityDetailText(item: [String: Any]) -> String {
        if let str = item["output"] as? String { return str }
        if let diff = item["diffStr"] as? String { return diff }
        if let txt = item["text"] as? String { return txt }
        if let arr = item["output"] as? [[String: Any]] {
            let texts = arr.compactMap { ($0["type"] as? String) == "text" ? ($0["text"] as? String) : nil }
            if !texts.isEmpty { return texts.joined(separator: "\n") }
        } else if let dict = item["output"] as? [String: Any], let content = dict["content"] as? [[String: Any]] {
            let texts = content.compactMap { ($0["type"] as? String) == "text" ? ($0["text"] as? String) : nil }
            if !texts.isEmpty { return texts.joined(separator: "\n") }
        }
        return ""
    }
}
