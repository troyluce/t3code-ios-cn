import Foundation

enum T3Error: Error { case requestFailed(String) }

@main
struct ProtocolV2Regression {
    static func main() throws {
        let adapter = OrchestrationV2()
        let date = "2026-01-01T00:00:00.000Z"
        let model: [String: Any] = ["instanceId": "provider-fixture", "model": "model-fixture"]
        let project: [String: Any] = [
            "id": "project-fixture",
            "title": "Fixture",
            "workspaceRoot": "/tmp/fixture",
            "createdAt": date,
            "updatedAt": date
        ]
        let thread: [String: Any] = [
            "id": "thread-fixture",
            "projectId": "project-fixture",
            "title": "Fixture",
            "modelSelection": model,
            "runtimeMode": "full-access",
            "interactionMode": "default",
            "createdAt": date,
            "updatedAt": date,
            "status": "running",
            "latestRunId": "run-fixture",
            "activeRunId": "run-fixture",
            "pinnedAt": date,
            "snoozedUntil": IndefiniteSnooze.untilISOString,
            "queuedRunCount": 2
        ]
        let shell: [String: Any] = [
            "kind": "snapshot",
            "snapshot": [
                "schemaVersion": 2,
                "snapshotSequence": 1,
                "projects": [project],
                "threads": [thread],
                "archivedThreads": []
            ]
        ]
        let normalizedShell = try adapter.streamItem(shell, method: "orchestration.subscribeShell", input: [:])!
        guard case .snapshot(let decodedShell) = try ShellStreamItem.decode(from: normalizedShell) else {
            fatalError("Missing shell snapshot")
        }
        precondition(decodedShell.projects.count == 1 && decodedShell.threads.count == 1)
        precondition(decodedShell.threads[0].latestTurn?.state == .running)
        precondition(decodedShell.threads[0].isPinned)
        precondition(decodedShell.threads[0].isSnoozed)
        precondition(decodedShell.threads[0].queuedCount == 2)
        precondition(IndefiniteSnooze.isIndefinite(decodedShell.threads[0].snoozedUntil))

        let enrichment: [String: Any] = [
            "kind": "snapshot",
            "resolvedRepositoryIdentityRoots": ["/tmp/fixture"],
            "snapshot": ["snapshotSequence": 1, "projects": [project], "threads": [], "archivedThreads": []]
        ]
        let enriched = try adapter.streamItem(enrichment, method: "orchestration.subscribeShell", input: [:])!
        guard case .snapshot(let enrichedShell) = try ShellStreamItem.decode(from: enriched) else {
            fatalError("Missing enrichment")
        }
        precondition(enrichedShell.projects.count == 1 && enrichedShell.threads.count == 1)
        let completion = try adapter.streamItem(["kind": "synchronized"], method: "orchestration.subscribeShell", input: [:])
        precondition(completion == nil)
        let update: [String: Any] = ["kind": "thread.updated", "sequence": 2, "thread": thread]
        guard case .threadUpserted = try ShellStreamItem.decode(
            from: adapter.streamItem(update, method: "orchestration.subscribeShell", input: [:])!
        ) else {
            fatalError("Missing shell update")
        }
        print("PASS: v2 shell snapshot, pin/snooze/queue metadata, updates and completion marker")

        let message: [String: Any] = [
            "id": "message-fixture",
            "role": "assistant",
            "text": "Hello",
            "streaming": true,
            "createdAt": date,
            "updatedAt": date,
            "runId": "run-fixture",
            "attachments": []
        ]
        let run: [String: Any] = ["id": "run-fixture", "ordinal": 1, "status": "running", "requestedAt": date]
        let queuedRun: [String: Any] = ["id": "run-queued-1", "ordinal": 2, "status": "queued", "text": "Follow up queued", "requestedAt": date]
        let secretItem: [String: Any] = [
            "id": "secret-item-1",
            "type": "secret_request",
            "status": "pending",
            "label": "API Token",
            "reason": "Needed for staging deploy",
            "url": "https://dashboard.example.com/tokens?scope[env]=prod&team=core",
            "startedAt": date
        ]
        let subagentRecord: [String: Any] = [
            "id": "subagent-1",
            "role": "Code Reviewer",
            "status": "running",
            "childThreadId": "child-thread-1",
            "updatedAt": date
        ]
        let projection: [String: Any] = [
            "thread": thread,
            "runs": [run, queuedRun],
            "messages": [message],
            "runtimeRequests": [],
            "turnItems": [secretItem],
            "subagents": [subagentRecord],
            "plans": [],
            "providerSessions": [],
            "updatedAt": date
        ]
        let input: [String: Any] = ["threadId": "thread-fixture"]
        let snapshot: [String: Any] = ["kind": "snapshot", "snapshotSequence": 3, "projection": projection]
        let normalizedThread = try adapter.streamItem(snapshot, method: "orchestration.subscribeThread", input: input)!
        guard case .snapshot(let detail, _) = try ThreadStreamItem.decode(from: normalizedThread) else {
            fatalError("Missing thread projection")
        }
        precondition(detail.messages.first?.text == "Hello")
        precondition(detail.messages.first?.turnId?.rawValue == "run-fixture")
        precondition(detail.latestTurn?.state == .running)
        precondition(detail.queuedRuns.count == 1 && detail.queuedRuns[0].text == "Follow up queued")
        precondition(detail.subagents.count == 1 && detail.subagents[0].title == "Code Reviewer")
        precondition(detail.pendingSecretRequests.count == 1)
        let secretURL = detail.pendingSecretRequests[0].validPageURL
        precondition(secretURL != nil && secretURL!.absoluteString.contains("scope"))

        var finished = message
        finished["text"] = "Hello world"
        finished["streaming"] = false
        let event: [String: Any] = [
            "kind": "event",
            "sequence": 4,
            "event": ["type": "message.updated", "payload": finished, "occurredAt": date]
        ]
        let normalizedEvent = try adapter.streamItem(event, method: "orchestration.subscribeThread", input: input)!
        guard case .snapshot(let updated, _) = try ThreadStreamItem.decode(from: normalizedEvent) else {
            fatalError("Missing message update")
        }
        precondition(updated.messages.count == 1 && updated.messages[0].text == "Hello world" && !updated.messages[0].streaming)
        print("PASS: v2 thread projection, queued runs, subagents, secret requests (#44810) and streaming message replacement")

        // Active run steering, queueing, restarting, and freshContext (/clear)
        let command: [String: Any] = [
            "type": "thread.turn.start",
            "commandId": "command-fixture",
            "threadId": "thread-fixture",
            "message": ["messageId": "outgoing-fixture", "text": "Fixture prompt", "attachments": []],
            "runtimeMode": "full-access",
            "interactionMode": "default",
            "modelSelection": model
        ]
        let send = try adapter.operations(for: command)
        precondition(send.count == 1 && send[0].payload["type"] as? String == "message.dispatch")
        precondition((send[0].payload["dispatchMode"] as? [String: String])?["type"] == "steer_active")
        precondition((send[0].payload["dispatchMode"] as? [String: String])?["targetRunId"] == "run-fixture")

        var queueCmd = command
        queueCmd["followUpMode"] = "queue"
        let queuedSend = try adapter.operations(for: queueCmd)
        precondition((queuedSend[0].payload["dispatchMode"] as? [String: String])?["type"] == "queue_after_active")

        var restartCmd = command
        restartCmd["followUpMode"] = "restart"
        let restartSend = try adapter.operations(for: restartCmd)
        precondition((restartSend[0].payload["dispatchMode"] as? [String: String])?["type"] == "restart_active")

        var clearCmd = command
        clearCmd["freshContext"] = true
        let clearSend = try adapter.operations(for: clearCmd)
        precondition(clearSend[0].payload["freshContext"] as? Bool == true)
        precondition((clearSend[0].payload["dispatchMode"] as? [String: String])?["type"] == "start_immediately")

        // Worktree launch strategy
        var creation = command
        creation["bootstrap"] = [
            "createThread": [
                "projectId": "project-fixture",
                "title": "New fixture",
                "modelSelection": model,
                "runtimeMode": "approval-required",
                "interactionMode": "default",
                "workspaceStrategy": ["type": "worktree", "baseBranch": "main"]
            ]
        ]
        let launch = try adapter.operations(for: creation)
        precondition(launch.count == 1 && launch[0].method == "orchestration.launchThread")
        precondition((launch[0].payload["workspaceStrategy"] as? [String: String])?["type"] == "worktree")
        precondition((launch[0].payload["workspaceStrategy"] as? [String: String])?["baseBranch"] == "main")

        for (legacy, modern) in [
            ("thread.approval.respond", "runtime-request.respond"),
            ("thread.user-input.respond", "runtime-request.respond"),
            ("thread.session.stop", "thread.stop")
        ] {
            let operation = try adapter.operations(for: ["type": legacy, "threadId": "thread-fixture", "commandId": "fixture"])
            precondition(operation[0].payload["type"] as? String == modern)
        }

        let unsnoozeOp = try adapter.operations(for: ["type": "thread.unsnooze", "threadId": "thread-fixture", "commandId": "fixture"])
        precondition(unsnoozeOp[0].payload["reason"] as? String == "user")

        let rename = try adapter.operations(for: ["type": "thread.meta.update", "threadId": "thread-fixture", "title": "Renamed", "commandId": "fixture"])
        precondition(rename[0].payload["type"] as? String == "thread.metadata.update")
        print("PASS: v2 send, follow-up modes (steer/queue/restart), /clear freshContext, worktree launch and lifecycle commands")

        // UnifiedDiffParser & ANSITextSanitizer checks
        let samplePatch = """
        diff --git a/src/App.swift b/src/App.swift
        index 1111111..2222222 100644
        --- a/src/App.swift
        +++ b/src/App.swift
        @@ -1,2 +1,3 @@
         import Foundation
        -let oldVal = 1
        +let newVal = 2
        +let extra = 3
        """
        let parsedDiff = UnifiedDiffParser.parse(samplePatch)
        precondition(parsedDiff.count == 1 && parsedDiff[0].path == "src/App.swift")
        precondition(parsedDiff[0].additions == 2 && parsedDiff[0].deletions == 1)

        let ansiSample = "\u{001B}[32mCompiling...\u{001B}[0m\r\u{001B}[1;34mBuild succeeded\u{001B}[0m\nDone"
        let cleanTerminal = ANSITextSanitizer.renderPlainText(ansiSample)
        precondition(cleanTerminal == "Build succeeded\nDone")

        // Markdown image extraction, workspace path normalization & tool output image projection
        let mdWithImages = """
        Here is the screenshot:
        ![界面预览](/home/user/app/preview.png)
        Inline ![svg icon](<file:///tmp/my%20icon.svg>) and ![remote](https://example.com/chart.png "Chart")
        """
        let extractedImgs = MarkdownImageExtractor.extractAll(from: mdWithImages)
        precondition(extractedImgs.count == 3)
        precondition(extractedImgs[0].alt == "界面预览" && extractedImgs[0].rawSource == "/home/user/app/preview.png")
        precondition(MarkdownImageExtractor.normalizeWorkspacePath(extractedImgs[0].rawSource) == "/home/user/app/preview.png")
        precondition(MarkdownImageExtractor.normalizeWorkspacePath(extractedImgs[1].rawSource) == "/tmp/my icon.svg")
        precondition(MarkdownImageExtractor.normalizeWorkspacePath(extractedImgs[2].rawSource) == nil)
        let strippedMd = MarkdownImageExtractor.stripImageTokens(from: "Check ![pic](a.png) now")
        precondition(strippedMd == "Check  now")

        let toolImgItem: [String: Any] = [
            "id": "tool-img-1",
            "type": "dynamic_tool",
            "title": "浏览器截图",
            "status": "completed",
            "output": ["content": [["type": "image", "mimeType": "image/png"]]],
            "startedAt": date
        ]
        var projWithToolImg = projection
        projWithToolImg["turnItems"] = [toolImgItem]
        let normToolSnap = try adapter.streamItem(
            ["kind": "snapshot", "snapshotSequence": 5, "projection": projWithToolImg],
            method: "orchestration.subscribeThread",
            input: input
        )!
        guard case .snapshot(let toolDetail, _) = try ThreadStreamItem.decode(from: normToolSnap) else {
            fatalError("Missing tool image projection")
        }
        let collapsedActs = RenderableActivity.collapse(toolDetail.activities)
        precondition(collapsedActs.first?.toolOutputImageCount == 1)
        precondition(collapsedActs.first?.toolOutputItemId == "tool-img-1")
        print("PASS: UnifiedDiffParser, ANSITextSanitizer, MarkdownImageExtractor and tool-output-image projection")
    }
}
