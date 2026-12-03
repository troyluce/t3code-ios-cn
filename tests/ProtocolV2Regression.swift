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

        // html_render & t3McpApp dynamic_tool projection + document & link preview classification
        let htmlRenderToolItem: [String: Any] = [
            "id": "tool-html-1",
            "type": "dynamic_tool",
            "title": "渲染统计图表",
            "status": "completed",
            "output": "Created At: 2026-11-29\nCommand output:\n{\"htmlRender\":{\"attachmentId\":\"att-html-99\",\"title\":\"Q4 营收趋势图\",\"height\":460}}",
            "startedAt": date
        ]
        let mcpAppToolItem: [String: Any] = [
            "id": "tool-mcp-1",
            "type": "dynamic_tool",
            "title": "交互式看板",
            "status": "completed",
            "output": [
                "structuredContent": [
                    "t3McpApp": [
                        "attachmentId": "att-mcp-77",
                        "server": "analytics",
                        "tool": "render_board",
                        "resourceUri": "ui://analytics/board"
                    ]
                ]
            ],
            "startedAt": date
        ]
        var projWithRichTools = projection
        projWithRichTools["turnItems"] = [htmlRenderToolItem, mcpAppToolItem]
        let normRichSnap = try adapter.streamItem(
            ["kind": "snapshot", "snapshotSequence": 6, "projection": projWithRichTools],
            method: "orchestration.subscribeThread",
            input: input
        )!
        guard case .snapshot(let richDetail, _) = try ThreadStreamItem.decode(from: normRichSnap) else {
            fatalError("Missing htmlRender / mcpApp projection")
        }
        let richActs = RenderableActivity.collapse(richDetail.activities)
        let hrAct = richActs.first { $0.id == "tool-html-1" }
        precondition(hrAct?.htmlRender?.attachmentId == "att-html-99")
        precondition(hrAct?.htmlRender?.title == "Q4 营收趋势图")
        precondition(hrAct?.htmlRender?.height == 460)
        precondition(hrAct?.htmlRender?.fileName == "Q4 营收趋势图.html")

        let mcpAct = richActs.first { $0.id == "tool-mcp-1" }
        precondition(mcpAct?.mcpApp?.attachmentId == "att-mcp-77")
        precondition(mcpAct?.mcpApp?.server == "analytics")
        precondition(mcpAct?.mcpApp?.tool == "render_board")

        // DocumentPreviewClassifier checks
        precondition(DocumentPreviewClassifier.classify(fileName: "preview.html", mimeType: "text/plain") == .html)
        precondition(DocumentPreviewClassifier.classify(fileName: "软著操作手册.docx", mimeType: "application/octet-stream") == .officeOrRich)
        precondition(DocumentPreviewClassifier.classify(fileName: "架构汇报.pptx", mimeType: nil) == .officeOrRich)
        precondition(DocumentPreviewClassifier.classify(fileName: "报表.xlsx", mimeType: nil) == .officeOrRich)
        precondition(DocumentPreviewClassifier.classify(fileName: "论文.pdf", mimeType: "application/pdf") == .pdf)
        precondition(DocumentPreviewClassifier.classify(fileName: "analysis.ipynb", mimeType: "application/json") == .ipynb)
        precondition(DocumentPreviewClassifier.classify(fileName: "flow.mmd", mimeType: nil) == .mermaid)
        precondition(DocumentPreviewClassifier.classify(fileName: "metrics.csv", mimeType: "text/csv") == .tabular)
        precondition(DocumentPreviewClassifier.classify(fileName: "demo.mp4", mimeType: "video/mp4") == .video)
        precondition(DocumentPreviewClassifier.classify(fileName: "speech.mp3", mimeType: "audio/mpeg") == .audio)
        precondition(DocumentPreviewClassifier.classify(fileName: "bundle.zip", mimeType: "application/zip") == .archive)

        // MarkdownLinkClassifier checks (Chinese file:// paths, line anchors, relative docs, loopback URL rewrite)
        let encodedChineseHref = "file:///tmp/fixture/docs/%E6%93%8D%E4%BD%9C%E6%89%8B%E5%86%8C.docx"
        precondition(
            MarkdownLinkClassifier.classify(rawHref: encodedChineseHref, workspaceRoot: "/tmp/fixture")
            == .workspaceFile(path: "docs/操作手册.docx", line: nil)
        )
        let wrappedInternal = MarkdownLinkClassifier.encodeInternalLinkURL(rawTarget: "file:///tmp/fixture/src/App.swift#L42-L55")!
        precondition(
            MarkdownLinkClassifier.classify(rawHref: wrappedInternal.absoluteString, workspaceRoot: "/tmp/fixture")
            == .workspaceFile(path: "src/App.swift", line: 42)
        )
        precondition(
            MarkdownLinkClassifier.classify(rawHref: "./dist/preview.html", workspaceRoot: "/tmp/fixture")
            == .workspaceFile(path: "dist/preview.html", line: nil)
        )
        if case .webURL(let loURL, let isLoop) = MarkdownLinkClassifier.classify(rawHref: "http://localhost:5173/settings?tab=1") {
            precondition(isLoop == true)
            let rewritten = MarkdownLinkClassifier.rewriteLoopbackURL(loURL, remoteServerURL: URL(string: "http://192.168.100.240:3773"))
            precondition(rewritten?.absoluteString == "http://192.168.100.240:5173/settings?tab=1")
        } else {
            fatalError("Expected loopback web URL")
        }

        // GB18030 Chinese fallback decoding & Jupyter Notebook parsing
        let gbBytes = Data([0xC8, 0xED, 0xD6, 0xF8, 0xCE, 0xC4, 0xB5, 0xB5]) // "软著文档" in GBK/GB18030
        let decodedGB = MultiEncodingTextDecoder.decode(gbBytes)
        precondition(decodedGB?.text == "软著文档")

        let ipynbJSON = """
        {"cells":[{"cell_type":"markdown","source":["# 实验报告"]},{"cell_type":"code","source":["print(42)"],"outputs":[{"text":["42\\n"]}]}]}
        """.data(using: .utf8)!
        let renderedNB = NotebookPreviewParser.renderMarkdown(from: ipynbJSON)
        precondition(renderedNB != nil && renderedNB!.contains("# 实验报告") && renderedNB!.contains("print(42)"))
        print("PASS: html_render, t3McpApp, DocumentPreviewClassifier, MarkdownLinkClassifier, GB18030 & Notebook preview")

        // Fast ISO8601 UTC parser & chunk coalescing checks
        let parsedUTCFrac = ISO8601Decoder.parse("2026-12-03T02:28:51.456Z")
        let parsedUTCWhole = ISO8601Decoder.parse("2026-12-03T02:28:51Z")
        let parsedOffset = ISO8601Decoder.parse("2026-12-03T10:28:51+08:00")
        precondition(parsedUTCFrac != nil && parsedUTCWhole != nil && parsedOffset != nil)
        precondition(abs(parsedUTCFrac!.timeIntervalSince(parsedUTCWhole!) - 0.456) < 0.001)
        precondition(abs(parsedUTCWhole!.timeIntervalSince(parsedOffset!)) < 0.001)

        var msgStep1 = finished
        msgStep1["text"] = "Stream delta 1"
        msgStep1["streaming"] = true
        var msgStep2 = finished
        msgStep2["text"] = "Stream delta 1 + 2 final"
        msgStep2["streaming"] = false
        let burstChunk: [Any] = [
            ["kind": "event", "sequence": 7, "event": ["type": "message.updated", "payload": msgStep1, "occurredAt": date]],
            ["kind": "event", "sequence": 8, "event": ["type": "message.updated", "payload": msgStep2, "occurredAt": date]]
        ]
        let coalesced = try adapter.streamChunk(burstChunk, method: "orchestration.subscribeThread", input: input)
        precondition(coalesced.count == 1)
        guard case .snapshot(let burstDetail, let burstSeq) = try ThreadStreamItem.decode(from: coalesced[0]) else {
            fatalError("Missing coalesced burst snapshot")
        }
        precondition(burstSeq == 8)
        precondition(burstDetail.messages.first?.text == "Stream delta 1 + 2 final")
        precondition(burstDetail.messages.first?.streaming == false)
        print("PASS: Fast UTC ISO8601 parser, zero-roundtrip ThreadDetail decode & streamChunk coalescing")
    }
}
