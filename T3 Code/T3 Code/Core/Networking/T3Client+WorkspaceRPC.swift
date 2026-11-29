import Foundation

extension T3Client {
    // MARK: - Workspace Files & Projects

    func listProjectEntries(cwd: String, directoryPath: String? = nil) async throws -> [WorkspaceEntry] {
        var payload: [String: Any] = ["cwd": cwd]
        if let directoryPath, !directoryPath.isEmpty {
            payload["directoryPath"] = directoryPath
        }
        guard let dict = try await requestRaw(method: "projects.listEntries", payload: payload) as? [String: Any],
              let entries = dict["entries"] as? [[String: Any]] else {
            return []
        }
        return entries.compactMap(Self.parseWorkspaceEntry)
            .sorted { lhs, rhs in
                if lhs.kind != rhs.kind { return lhs.kind == .directory }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
    }

    func searchProjectEntries(cwd: String, query: String, limit: Int = 100) async throws -> [WorkspaceEntry] {
        let payload: [String: Any] = [
            "cwd": cwd,
            "query": String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(256)),
            "limit": min(200, max(1, limit))
        ]
        guard let dict = try await requestRaw(method: "projects.searchEntries", payload: payload) as? [String: Any],
              let entries = dict["entries"] as? [[String: Any]] else {
            return []
        }
        return entries.compactMap(Self.parseWorkspaceEntry)
    }

    func searchProjectContents(cwd: String, query: String, limit: Int = 80) async throws -> [WorkspaceContentMatch] {
        let clean = String(query.prefix(256))
        guard !clean.isEmpty else { return [] }
        let payload: [String: Any] = [
            "cwd": cwd,
            "query": clean,
            "limit": min(500, max(1, limit)),
            "caseSensitive": false,
            "wholeWord": false,
            "useRegex": false
        ]
        guard let dict = try await requestRaw(method: "projects.searchContents", payload: payload) as? [String: Any],
              let matches = dict["matches"] as? [[String: Any]] else {
            return []
        }
        return matches.enumerated().compactMap { idx, item in
            guard let path = item["path"] as? String,
                  let lineNum = item["lineNumber"] as? Int else { return nil }
            let content = (item["lineContent"] as? String) ?? ""
            return WorkspaceContentMatch(
                id: "\(idx):\(path):\(lineNum)",
                path: path,
                lineNumber: lineNum,
                lineContent: content
            )
        }
    }

    func readProjectFile(cwd: String, relativePath: String) async throws -> WorkspaceFileDocument {
        let payload: [String: Any] = [
            "cwd": cwd,
            "relativePath": String(relativePath.prefix(512))
        ]
        guard let dict = try await requestRaw(method: "projects.readFile", payload: payload) as? [String: Any] else {
            throw T3Error.decodingFailed("读取文件响应为空")
        }
        return WorkspaceFileDocument(
            relativePath: (dict["relativePath"] as? String) ?? relativePath,
            contents: (dict["contents"] as? String) ?? "",
            byteLength: (dict["byteLength"] as? Int) ?? 0,
            truncated: (dict["truncated"] as? Bool) ?? false,
            readOnly: (dict["readOnly"] as? Bool) ?? false
        )
    }

    func createAssetURL(resource: [String: Any]) async throws -> URL {
        let payload: [String: Any] = ["resource": resource]
        guard let dict = try await requestRaw(method: "assets.createUrl", payload: payload) as? [String: Any],
              let rel = dict["relativeUrl"] as? String else {
            throw T3Error.requestFailed("无法生成媒体资源访问链接。")
        }
        let cfg = await connection.currentConfig()
        guard let url = URL(string: rel, relativeTo: cfg.serverURL)?.absoluteURL else {
            throw T3Error.requestFailed("媒体资源 URL 无效。")
        }
        return url
    }

    func createWorkspaceMediaURL(threadId: ThreadID, relativePath: String) async throws -> URL {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        return try await createAssetURL(resource: [
            "_tag": "media-file",
            "threadId": threadId.rawValue,
            "path": trimmed
        ])
    }

    func currentServerBaseURL() async -> URL {
        let cfg = await connection.currentConfig()
        return cfg.serverURL
    }

    /// Mints a signed preview URL for a workspace or host file (`workspace-file` supports HTML relative CSS/JS/images; `media-file` supports arbitrary allowed paths and audio/video).
    func createWorkspacePreviewURL(threadId: ThreadID?,
                                   cwd: String,
                                   path: String,
                                   preferDirectoryScope: Bool = false) async throws -> URL {
        let cleanCwd = cwd.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        let absolutePath: String
        let relativePath: String
        let isOutsideWorkspace: Bool

        if cleanPath.hasPrefix("/") {
            absolutePath = cleanPath
            let normalizedCwd = cleanCwd.hasSuffix("/") ? String(cleanCwd.dropLast()) : cleanCwd
            if !normalizedCwd.isEmpty && cleanPath.hasPrefix(normalizedCwd + "/") {
                relativePath = String(cleanPath.dropFirst(normalizedCwd.count + 1))
                isOutsideWorkspace = false
            } else {
                relativePath = cleanPath
                isOutsideWorkspace = true
            }
        } else {
            var rel = cleanPath
            while rel.hasPrefix("./") { rel = String(rel.dropFirst(2)) }
            relativePath = rel
            if cleanCwd.isEmpty {
                absolutePath = rel
            } else {
                let normalizedCwd = cleanCwd.hasSuffix("/") ? String(cleanCwd.dropLast()) : cleanCwd
                absolutePath = normalizedCwd + "/" + rel
            }
            isOutsideWorkspace = false
        }

        if let threadId {
            let primaryTag = (preferDirectoryScope && !isOutsideWorkspace) ? "workspace-file" : "media-file"
            let primaryPath = primaryTag == "workspace-file" ? absolutePath : (cleanPath.hasPrefix("/") ? absolutePath : relativePath)
            if let url = try? await createAssetURL(resource: [
                "_tag": primaryTag,
                "threadId": threadId.rawValue,
                "path": String(primaryPath.prefix(1024))
            ]) {
                return url
            }
            let altTag = primaryTag == "workspace-file" ? "media-file" : "workspace-file"
            if let url = try? await createAssetURL(resource: [
                "_tag": altTag,
                "threadId": threadId.rawValue,
                "path": String(absolutePath.prefix(1024))
            ]) {
                return url
            }
        }

        if !cleanCwd.isEmpty && !isOutsideWorkspace {
            return try await createAssetURL(resource: [
                "_tag": "draft-workspace-file",
                "cwd": String(cleanCwd.prefix(1024)),
                "path": String(relativePath.prefix(1024))
            ])
        }

        throw T3Error.requestFailed("无法为该文件生成预览链接。")
    }

    func fetchWorkspaceFileBytes(threadId: ThreadID?, cwd: String, path: String) async throws -> Data {
        let signedURL = try await createWorkspacePreviewURL(
            threadId: threadId,
            cwd: cwd,
            path: path,
            preferDirectoryScope: false
        )
        return try await downloadAssetBytes(from: signedURL, includeBearerAuth: false)
    }

    func createHtmlRenderAssetURL(_ render: HtmlRenderDescriptor) async throws -> URL {
        try await createAssetURL(resource: [
            "_tag": "attachment",
            "attachmentId": render.attachmentId,
            "fileName": render.fileName,
            "mimeType": "text/html",
            "disposition": "inline"
        ])
    }

    func createMcpAppAssetURL(_ app: McpAppDescriptor) async throws -> URL {
        try await createAssetURL(resource: [
            "_tag": "attachment",
            "attachmentId": app.attachmentId,
            "mimeType": "text/html",
            "disposition": "inline",
            "renderIntent": "mcp-app"
        ])
    }

    func createChatAttachmentSignedURL(_ attachment: ChatImageAttachment) async throws -> URL {
        let cfg = await connection.currentConfig()
        if let rawURL = attachment.url?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawURL.isEmpty,
           let resolved = URL(string: rawURL, relativeTo: cfg.serverURL)?.absoluteURL {
            return resolved
        }
        var resource: [String: Any] = [
            "_tag": "attachment",
            "attachmentId": attachment.id,
            "disposition": "inline"
        ]
        let cleanName = attachment.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanName.isEmpty {
            resource["fileName"] = String(cleanName.prefix(255))
        }
        let cleanMime = attachment.mimeType.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanMime.isEmpty {
            resource["mimeType"] = String(cleanMime.prefix(100))
        }
        return try await createAssetURL(resource: resource)
    }

    func downloadAssetBytes(from url: URL, includeBearerAuth: Bool = false) async throws -> Data {
        let cfg = await connection.currentConfig()
        var req = URLRequest(url: url)
        req.timeoutInterval = 45
        req.setValue("T3Code-iOS/2.4.0", forHTTPHeaderField: "User-Agent")
        if includeBearerAuth,
           url.host?.lowercased() == cfg.serverURL.host?.lowercased(),
           let token = cfg.bearerToken, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw T3Error.requestFailed("图片加载失败（HTTP \(http.statusCode)）。")
        }
        guard !data.isEmpty else {
            throw T3Error.requestFailed("图片内容为空。")
        }
        return data
    }

    /// Resolves and downloads a chat message attachment (`_tag: "attachment"` via `assets.createUrl`, with inline & legacy fallbacks).
    func fetchChatAttachmentData(_ attachment: ChatImageAttachment) async throws -> Data {
        if let cached = LocalUploadedImageCache.shared.data(for: attachment.id) {
            return cached
        }
        if let dataUrl = attachment.dataUrl, let inlineData = Self.decodeDataURLBytes(dataUrl) {
            return inlineData
        }
        let cfg = await connection.currentConfig()
        if let rawURL = attachment.url?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawURL.isEmpty,
           let resolved = URL(string: rawURL, relativeTo: cfg.serverURL)?.absoluteURL {
            let needsAuth = !resolved.path.hasPrefix("/api/assets/")
            if let data = try? await downloadAssetBytes(from: resolved, includeBearerAuth: needsAuth) {
                return data
            }
        }

        var resource: [String: Any] = [
            "_tag": "attachment",
            "attachmentId": attachment.id,
            "disposition": "inline"
        ]
        let cleanName = attachment.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanName.isEmpty {
            resource["fileName"] = String(cleanName.prefix(255))
        }
        let cleanMime = attachment.mimeType.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanMime.isEmpty {
            resource["mimeType"] = String(cleanMime.prefix(100))
        }

        do {
            let signedURL = try await createAssetURL(resource: resource)
            return try await downloadAssetBytes(from: signedURL, includeBearerAuth: false)
        } catch {
            // Fallback for older v1 servers serving `/attachments/<id>` with Bearer auth
            if let legacyURL = URL(string: "/attachments/\(attachment.id)", relativeTo: cfg.serverURL)?.absoluteURL,
               let legacyData = try? await downloadAssetBytes(from: legacyURL, includeBearerAuth: true) {
                return legacyData
            }
            throw error
        }
    }

    /// Resolves and downloads an inline Markdown image (`data:`, `http(s):`, `/api/assets/`, `media-file`, or `draft-workspace-file`).
    func fetchMarkdownImageData(rawSource: String,
                                threadId: ThreadID?,
                                workspaceRoot: String?) async throws -> (data: Data, isSVG: Bool) {
        let trimmed = rawSource.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        if lower.hasPrefix("data:image/") {
            let isSVG = lower.hasPrefix("data:image/svg+xml")
            if let commaIdx = trimmed.firstIndex(of: ",") {
                let meta = String(trimmed[..<commaIdx]).lowercased()
                let body = String(trimmed[trimmed.index(after: commaIdx)...])
                if meta.contains(";base64"), let data = Data(base64Encoded: body, options: .ignoreUnknownCharacters) {
                    return (data, isSVG)
                }
                let decoded = body.removingPercentEncoding ?? body
                if let data = decoded.data(using: .utf8) {
                    return (data, isSVG)
                }
            }
            throw T3Error.requestFailed("内联图片数据无效。")
        }

        let cfg = await connection.currentConfig()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            guard let url = URL(string: trimmed) else {
                throw T3Error.requestFailed("图片链接无效。")
            }
            let needsAuth = url.host?.lowercased() == cfg.serverURL.host?.lowercased() && !url.path.hasPrefix("/api/assets/")
            let data = try await downloadAssetBytes(from: url, includeBearerAuth: needsAuth)
            let isSVG = url.pathExtension.lowercased() == "svg" || Self.looksLikeSVG(data)
            return (data, isSVG)
        }

        if lower.hasPrefix("/api/assets/") || lower.hasPrefix("/attachments/") {
            guard let url = URL(string: trimmed, relativeTo: cfg.serverURL)?.absoluteURL else {
                throw T3Error.requestFailed("服务器图片路径无效。")
            }
            let needsAuth = lower.hasPrefix("/attachments/")
            let data = try await downloadAssetBytes(from: url, includeBearerAuth: needsAuth)
            let isSVG = url.pathExtension.lowercased() == "svg" || Self.looksLikeSVG(data)
            return (data, isSVG)
        }

        guard let normalizedPath = MarkdownImageExtractor.normalizeWorkspacePath(trimmed) else {
            throw T3Error.requestFailed("不支持的图片路径格式。")
        }
        let pathIsSVG = normalizedPath.lowercased().hasSuffix(".svg")

        if let threadId {
            if let signedURL = try? await createAssetURL(resource: [
                "_tag": "media-file",
                "threadId": threadId.rawValue,
                "path": String(normalizedPath.prefix(1024))
            ]) {
                let data = try await downloadAssetBytes(from: signedURL, includeBearerAuth: false)
                return (data, pathIsSVG || Self.looksLikeSVG(data))
            }
        }

        if let workspaceRoot, !workspaceRoot.isEmpty {
            let relPath: String
            if normalizedPath.hasPrefix(workspaceRoot + "/") {
                relPath = String(normalizedPath.dropFirst(workspaceRoot.count + 1))
            } else {
                relPath = normalizedPath
            }
            let signedURL = try await createAssetURL(resource: [
                "_tag": "draft-workspace-file",
                "cwd": String(workspaceRoot.prefix(1024)),
                "path": String(relPath.prefix(1024))
            ])
            let data = try await downloadAssetBytes(from: signedURL, includeBearerAuth: false)
            return (data, pathIsSVG || Self.looksLikeSVG(data))
        }

        throw T3Error.requestFailed("无法访问工作区图片文件。")
    }

    func fetchToolOutputImageData(threadId: ThreadID, itemId: String, index: Int) async throws -> Data {
        let signedURL = try await createAssetURL(resource: [
            "_tag": "tool-output-image",
            "threadId": threadId.rawValue,
            "itemId": itemId,
            "index": max(0, index)
        ])
        return try await downloadAssetBytes(from: signedURL, includeBearerAuth: false)
    }

    private nonisolated static func looksLikeSVG(_ data: Data) -> Bool {
        guard let prefixStr = String(data: data.prefix(256), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() else { return false }
        return prefixStr.hasPrefix("<svg") || (prefixStr.hasPrefix("<?xml") && prefixStr.contains("<svg"))
    }

    func browseFilesystem(path: String? = nil) async throws -> (currentPath: String, parentPath: String?, entries: [FilesystemEntry]) {
        var payload: [String: Any] = [:]
        if let path, !path.isEmpty { payload["path"] = path }
        guard let dict = try await requestRaw(method: "filesystem.browse", payload: payload) as? [String: Any] else {
            throw T3Error.decodingFailed("目录浏览响应为空")
        }
        let current = (dict["path"] as? String) ?? (dict["currentPath"] as? String) ?? "/"
        let parent = dict["parentPath"] as? String
        let rawEntries = (dict["entries"] as? [[String: Any]]) ?? []
        let entries: [FilesystemEntry] = rawEntries.compactMap { item in
            guard let p = item["path"] as? String else { return nil }
            let name = (item["name"] as? String) ?? (p as NSString).lastPathComponent
            let isDir = (item["isDirectory"] as? Bool) ?? ((item["kind"] as? String) != "file")
            let isRepo = (item["isGitRepository"] as? Bool) ?? (item["isRepo"] as? Bool) ?? false
            return FilesystemEntry(name: name, path: p, isDirectory: isDir, isGitRepo: isRepo)
        }
        return (current, parent, entries)
    }

    func addExistingProject(title: String, workspaceRoot: String, createIfMissing: Bool = false) async throws {
        let payload: [String: Any] = [
            "type": "project.create",
            "commandId": CommandID.new().rawValue,
            "projectId": UUID().uuidString,
            "title": title.trimmingCharacters(in: .whitespacesAndNewlines),
            "workspaceRoot": workspaceRoot.trimmingCharacters(in: .whitespacesAndNewlines),
            "createWorkspaceRootIfMissing": createIfMissing
        ]
        _ = try await requestRaw(method: "projects.mutate", payload: payload)
    }

    func createNewRepositoryProject(name: String) async throws {
        let payload: [String: Any] = ["name": name.trimmingCharacters(in: .whitespacesAndNewlines)]
        _ = try await requestRaw(method: "projects.createNew", payload: payload)
    }

    private nonisolated static func parseWorkspaceEntry(_ dict: [String: Any]) -> WorkspaceEntry? {
        guard let path = dict["path"] as? String else { return nil }
        let kindRaw = (dict["kind"] as? String) ?? "file"
        let kind: WorkspaceEntry.Kind = (kindRaw == "directory") ? .directory : .file
        let ignored = (dict["ignored"] as? Bool) ?? false
        return WorkspaceEntry(path: path, kind: kind, ignored: ignored)
    }

    // MARK: - Code Diffs & Review

    func getReviewDiffPreview(cwd: String, sourceKind: ReviewSourceSection) async throws -> [ParsedDiffFile] {
        let payload: [String: Any] = [
            "cwd": cwd,
            "sourceKind": sourceKind == .workingTree ? "working-tree" : "branch-range"
        ]
        guard let dict = try await requestRaw(method: "review.getDiffPreview", payload: payload) as? [String: Any],
              let sources = dict["sources"] as? [[String: Any]] else {
            return []
        }
        let combinedDiff = sources.compactMap { $0["diff"] as? String }.joined(separator: "\n")
        return UnifiedDiffParser.parse(combinedDiff)
    }

    func getTurnDiffFiles(threadId: ThreadID, fromTurn: Int, toTurn: Int) async throws -> [ParsedDiffFile] {
        let payload: [String: Any] = [
            "threadId": threadId.rawValue,
            "fromTurnCount": max(0, fromTurn),
            "toTurnCount": max(fromTurn, toTurn)
        ]
        guard let dict = try await requestRaw(method: "orchestration.getTurnDiff", payload: payload) as? [String: Any] else {
            return []
        }
        var patches: [String] = []
        if let diff = dict["diff"] as? String, !diff.isEmpty { patches.append(diff) }
        if let repos = dict["repositories"] as? [[String: Any]] {
            patches.append(contentsOf: repos.compactMap { $0["diff"] as? String })
        }
        return UnifiedDiffParser.parse(patches.joined(separator: "\n"))
    }

    func getFullThreadDiffFiles(threadId: ThreadID, toTurn: Int) async throws -> [ParsedDiffFile] {
        let payload: [String: Any] = [
            "threadId": threadId.rawValue,
            "toTurnCount": max(0, toTurn)
        ]
        guard let dict = try await requestRaw(method: "orchestration.getFullThreadDiff", payload: payload) as? [String: Any] else {
            return []
        }
        var patches: [String] = []
        if let diff = dict["diff"] as? String, !diff.isEmpty { patches.append(diff) }
        if let repos = dict["repositories"] as? [[String: Any]] {
            patches.append(contentsOf: repos.compactMap { $0["diff"] as? String })
        }
        return UnifiedDiffParser.parse(patches.joined(separator: "\n"))
    }

    // MARK: - Interactive Terminal

    func attachTerminalSession(threadId: ThreadID,
                               terminalId: String = "term-1",
                               cwd: String,
                               cols: Int = 92,
                               rows: Int = 28,
                               onEvent: @escaping (TerminalStreamEventItem) -> Void) async throws -> StreamSubscription {
        let openPayload: [String: Any] = [
            "threadId": threadId.rawValue,
            "terminalId": terminalId,
            "cwd": cwd,
            "cols": cols,
            "rows": rows
        ]
        _ = try? await requestRaw(method: "terminal.open", payload: openPayload)

        let attachPayload: [String: Any] = [
            "threadId": threadId.rawValue,
            "terminalId": terminalId,
            "cwd": cwd,
            "cols": cols,
            "rows": rows,
            "restartIfNotRunning": true,
            "maxHistoryBytes": 262_144
        ]
        return try await subscribe(method: "terminal.attach", payload: attachPayload) { value in
            guard let dict = value as? [String: Any],
                  let type = dict["type"] as? String else { return }
            switch type {
            case "snapshot", "restarted", "started":
                if let snap = dict["snapshot"] as? [String: Any] {
                    let info = TerminalSessionInfo(
                        terminalId: (snap["terminalId"] as? String) ?? terminalId,
                        label: (snap["label"] as? String) ?? terminalId,
                        status: (snap["status"] as? String) ?? "running",
                        cwd: (snap["cwd"] as? String) ?? cwd,
                        pid: snap["pid"] as? Int,
                        exitCode: snap["exitCode"] as? Int,
                        cols: (snap["cols"] as? Int) ?? cols,
                        rows: (snap["rows"] as? Int) ?? rows,
                        error: snap["error"] as? String
                    )
                    let history = (snap["history"] as? String) ?? ""
                    onEvent(.snapshot(info, history: history))
                }
            case "output":
                if let data = dict["data"] as? String {
                    onEvent(.output(data))
                }
            case "exited":
                onEvent(.exited(exitCode: dict["exitCode"] as? Int))
            case "cleared":
                onEvent(.cleared)
            case "error":
                onEvent(.error((dict["message"] as? String) ?? "终端错误"))
            case "activity":
                if let label = dict["label"] as? String {
                    onEvent(.activity(label: label))
                }
            default:
                break
            }
        }
    }

    func writeTerminal(threadId: ThreadID, terminalId: String, data: String) async throws {
        guard !data.isEmpty else { return }
        let payload: [String: Any] = [
            "threadId": threadId.rawValue,
            "terminalId": terminalId,
            "data": String(data.prefix(65_536))
        ]
        _ = try await requestRaw(method: "terminal.write", payload: payload)
    }

    func clearTerminal(threadId: ThreadID, terminalId: String) async throws {
        let payload: [String: Any] = [
            "threadId": threadId.rawValue,
            "terminalId": terminalId
        ]
        _ = try await requestRaw(method: "terminal.clear", payload: payload)
    }

    func closeTerminal(threadId: ThreadID, terminalId: String) async throws {
        let payload: [String: Any] = [
            "threadId": threadId.rawValue,
            "terminalId": terminalId,
            "deleteHistory": true
        ]
        _ = try await requestRaw(method: "terminal.close", payload: payload)
    }

    // MARK: - Pull Requests

    func listPullRequests(state: String = "open",
                          involvement: String = "all",
                          projectId: ProjectID? = nil,
                          query: String? = nil) async throws -> [PullRequestListItem] {
        var payload: [String: Any] = [
            "state": state,
            "involvement": involvement,
            "limit": 50
        ]
        if let projectId { payload["projectId"] = projectId.rawValue }
        if let query {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { payload["query"] = String(trimmed.prefix(200)) }
        }
        guard let dict = try await requestRaw(method: "pullRequests.list", payload: payload) as? [String: Any],
              let entries = dict["entries"] as? [[String: Any]] else {
            return []
        }
        var items = entries.compactMap(Self.parsePullRequestListItem)
        if !items.isEmpty {
            let refs: [[String: Any]] = items.prefix(30).map {
                [
                    "projectId": $0.projectId.rawValue,
                    "host": $0.host,
                    "repository": $0.repository,
                    "number": $0.number
                ]
            }
            if let statsRes = try? await requestRaw(method: "pullRequests.listStats", payload: ["refs": refs]) as? [String: Any],
               let stats = statsRes["stats"] as? [[String: Any]] {
                for stat in stats {
                    guard let repo = stat["repository"] as? String,
                          let num = stat["number"] as? Int else { continue }
                    let add = (stat["additions"] as? Int) ?? 0
                    let del = (stat["deletions"] as? Int) ?? 0
                    for idx in items.indices where items[idx].repository == repo && items[idx].number == num {
                        items[idx].additions = add
                        items[idx].deletions = del
                    }
                }
            }
        }
        return items
    }

    func getPullRequestDetail(item: PullRequestListItem) async throws -> PullRequestDetailModel {
        let ref: [String: Any] = [
            "projectId": item.projectId.rawValue,
            "host": item.host,
            "repository": item.repository,
            "number": item.number
        ]
        guard let detailDict = try await requestRaw(method: "pullRequests.detail", payload: ref) as? [String: Any] else {
            throw T3Error.decodingFailed("拉取请求详情为空")
        }
        let activityDict = (try? await requestRaw(method: "pullRequests.activity", payload: ref) as? [String: Any]) ?? [:]
        let viewedDict = (try? await requestRaw(method: "pullRequests.filesViewed", payload: ref) as? [String: Any]) ?? [:]

        let checksRaw = (detailDict["checks"] as? [[String: Any]]) ?? []
        let checks: [PullRequestCheckItem] = checksRaw.compactMap { c in
            guard let name = c["name"] as? String else { return nil }
            return PullRequestCheckItem(
                name: name,
                status: (c["status"] as? String) ?? "pending",
                description: c["description"] as? String,
                url: c["url"] as? String,
                isRequired: (c["required"] as? Bool) ?? false
            )
        }

        var comments: [PullRequestCommentItem] = []
        for c in (activityDict["comments"] as? [[String: Any]]) ?? [] {
            guard let id = c["id"] as? String else { continue }
            let author = (c["author"] as? [String: Any])?["login"] as? String ?? "用户"
            let body = (c["body"] as? String) ?? ""
            let created = (c["createdAt"] as? String).flatMap(ISO8601Decoder.parse) ?? Date()
            comments.append(PullRequestCommentItem(
                id: id,
                authorLogin: author,
                body: body,
                createdAt: created,
                path: c["path"] as? String,
                line: nil,
                isResolved: false
            ))
        }
        for thread in (activityDict["reviewThreads"] as? [[String: Any]]) ?? [] {
            let path = thread["path"] as? String
            let line = thread["line"] as? Int
            let resolved = (thread["isResolved"] as? Bool) ?? false
            for c in (thread["comments"] as? [[String: Any]]) ?? [] {
                guard let id = c["id"] as? String else { continue }
                let author = (c["author"] as? [String: Any])?["login"] as? String ?? "评审者"
                let body = (c["body"] as? String) ?? ""
                let created = (c["createdAt"] as? String).flatMap(ISO8601Decoder.parse) ?? Date()
                comments.append(PullRequestCommentItem(
                    id: id,
                    authorLogin: author,
                    body: body,
                    createdAt: created,
                    path: path,
                    line: line,
                    isResolved: resolved
                ))
            }
        }
        comments.sort { $0.createdAt < $1.createdAt }

        let perms = (detailDict["viewerPermissions"] as? [String: Any]) ?? [:]
        let caps = (detailDict["capabilities"] as? [String: Any]) ?? [:]
        let actions = (perms["actions"] as? [String]) ?? (caps["actions"] as? [String]) ?? []
        let mergeCaps = (detailDict["mergeCapabilities"] as? [String: Any]) ?? [:]
        var mergeMethods: [String] = []
        for m in ["squash", "merge", "rebase"] where (mergeCaps[m] as? Bool) == true {
            mergeMethods.append(m)
        }
        if mergeMethods.isEmpty { mergeMethods = ["squash", "merge"] }

        var viewedSet: Set<String> = []
        for f in (viewedDict["files"] as? [[String: Any]]) ?? [] {
            if let path = f["path"] as? String, (f["state"] as? String) == "viewed" {
                viewedSet.insert(path)
            }
        }

        return PullRequestDetailModel(
            item: item,
            workspaceRoot: (detailDict["workspaceRoot"] as? String) ?? "",
            body: (detailDict["body"] as? String) ?? "",
            changedFiles: (detailDict["changedFiles"] as? Int) ?? 0,
            checks: checks,
            comments: comments,
            canComment: (perms["comment"] as? Bool) ?? true,
            canMerge: actions.contains("merge") && item.state == "open",
            mergeMethods: mergeMethods,
            availableActions: actions,
            viewedFilePaths: viewedSet
        )
    }

    func setPullRequestFileViewed(item: PullRequestListItem, path: String, viewed: Bool) async throws {
        let payload: [String: Any] = [
            "projectId": item.projectId.rawValue,
            "host": item.host,
            "repository": item.repository,
            "number": item.number,
            "paths": [path],
            "viewed": viewed
        ]
        _ = try await requestRaw(method: "pullRequests.setFilesViewed", payload: payload)
    }

    func commentOnPullRequest(item: PullRequestListItem, body: String) async throws {
        let payload: [String: Any] = [
            "projectId": item.projectId.rawValue,
            "host": item.host,
            "repository": item.repository,
            "number": item.number,
            "body": body
        ]
        _ = try await requestRaw(method: "pullRequests.comment", payload: payload)
    }

    func submitPullRequestReview(item: PullRequestListItem, verdict: String, body: String) async throws {
        let payload: [String: Any] = [
            "projectId": item.projectId.rawValue,
            "host": item.host,
            "repository": item.repository,
            "number": item.number,
            "verdict": verdict,
            "body": body
        ]
        _ = try await requestRaw(method: "pullRequests.submitReview", payload: payload)
    }

    func runPullRequestAction(item: PullRequestListItem, action: String, mergeMethod: String? = nil) async throws {
        var payload: [String: Any] = [
            "projectId": item.projectId.rawValue,
            "host": item.host,
            "repository": item.repository,
            "number": item.number,
            "action": action
        ]
        if let mergeMethod { payload["mergeMethod"] = mergeMethod }
        _ = try await requestRaw(method: "pullRequests.runAction", payload: payload)
    }

    private nonisolated static func parsePullRequestListItem(_ d: [String: Any]) -> PullRequestListItem? {
        guard let projectIdRaw = d["projectId"] as? String,
              let repository = d["repository"] as? String,
              let number = d["number"] as? Int,
              let title = d["title"] as? String else { return nil }
        let labels = ((d["labels"] as? [[String: Any]]) ?? []).compactMap { l -> PullRequestLabelItem? in
            guard let name = l["name"] as? String else { return nil }
            return PullRequestLabelItem(name: name, colorHex: l["color"] as? String)
        }
        return PullRequestListItem(
            provider: (d["provider"] as? String) ?? "github",
            host: (d["host"] as? String) ?? "github.com",
            projectId: ProjectID(rawValue: projectIdRaw),
            projectTitle: (d["projectTitle"] as? String) ?? repository,
            repository: repository,
            number: number,
            title: title,
            url: (d["url"] as? String) ?? "",
            authorLogin: (d["author"] as? [String: Any])?["login"] as? String,
            headBranch: (d["headBranch"] as? String) ?? "",
            baseBranch: (d["baseBranch"] as? String) ?? "main",
            state: (d["state"] as? String) ?? "open",
            isDraft: (d["isDraft"] as? Bool) ?? false,
            mergeability: (d["mergeability"] as? String) ?? "unknown",
            additions: (d["additions"] as? Int) ?? 0,
            deletions: (d["deletions"] as? Int) ?? 0,
            updatedAt: (d["updatedAt"] as? String).flatMap(ISO8601Decoder.parse) ?? Date(),
            viewerReviewRequested: (d["viewerReviewRequested"] as? Bool) ?? false,
            reviewDecision: d["reviewDecision"] as? String,
            checksState: d["checksState"] as? String,
            labels: labels
        )
    }

    // MARK: - Issues (#44608 clamped query length)

    func listIssues(state: String = "open",
                    involvement: String = "all",
                    projectId: ProjectID? = nil,
                    query: String? = nil) async throws -> (items: [IssueListItem], scopes: [IssueScopeOption]) {
        var payload: [String: Any] = [
            "state": state,
            "involvement": involvement,
            "limit": 50
        ]
        if let projectId { payload["projectId"] = projectId.rawValue }
        if let query {
            let clamped = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
            if !clamped.isEmpty { payload["query"] = clamped }
        }
        guard let dict = try await requestRaw(method: "issues.list", payload: payload) as? [String: Any] else {
            return ([], [])
        }
        let entries = (dict["entries"] as? [[String: Any]]) ?? []
        let items: [IssueListItem] = entries.compactMap { d in
            guard let tracker = d["tracker"] as? String,
                  let scope = d["scope"] as? String,
                  let key = d["key"] as? String,
                  let projectIdRaw = d["projectId"] as? String,
                  let title = d["title"] as? String else { return nil }
            let stateObj = d["state"] as? [String: Any]
            let labels = ((d["labels"] as? [[String: Any]]) ?? []).compactMap { l -> PullRequestLabelItem? in
                guard let name = l["name"] as? String else { return nil }
                return PullRequestLabelItem(name: name, colorHex: l["color"] as? String)
            }
            let assignees = ((d["assignees"] as? [[String: Any]]) ?? []).compactMap { $0["login"] as? String }
            return IssueListItem(
                tracker: tracker,
                host: (d["host"] as? String) ?? "",
                scope: scope,
                key: key,
                displayKey: (d["displayKey"] as? String) ?? "#\(key)",
                projectId: ProjectID(rawValue: projectIdRaw),
                projectTitle: (d["projectTitle"] as? String) ?? scope,
                title: title,
                url: (d["url"] as? String) ?? "",
                authorLogin: (d["author"] as? [String: Any])?["login"] as? String,
                stateCategory: (stateObj?["category"] as? String) ?? "open",
                stateName: (stateObj?["name"] as? String) ?? "开启",
                updatedAt: (d["updatedAt"] as? String).flatMap(ISO8601Decoder.parse) ?? Date(),
                assignees: assignees,
                labels: labels,
                commentCount: (d["commentCount"] as? Int) ?? 0
            )
        }

        let rawScopes = (dict["scopes"] as? [[String: Any]]) ?? []
        var scopes: [IssueScopeOption] = rawScopes.compactMap { s in
            guard let pid = s["projectId"] as? String,
                  let tracker = s["tracker"] as? String,
                  let scope = s["scope"] as? String else { return nil }
            return IssueScopeOption(
                projectId: ProjectID(rawValue: pid),
                projectTitle: scope,
                tracker: tracker,
                host: s["host"] as? String,
                scope: scope
            )
        }
        if scopes.isEmpty {
            var seen: Set<String> = []
            for item in items {
                let opt = IssueScopeOption(
                    projectId: item.projectId,
                    projectTitle: item.projectTitle,
                    tracker: item.tracker,
                    host: item.host.isEmpty ? nil : item.host,
                    scope: item.scope
                )
                if seen.insert(opt.id).inserted { scopes.append(opt) }
            }
        }
        return (items, scopes)
    }

    func getIssueDetail(item: IssueListItem) async throws -> IssueDetailModel {
        var payload: [String: Any] = [
            "projectId": item.projectId.rawValue,
            "tracker": item.tracker,
            "scope": item.scope,
            "key": item.key
        ]
        if !item.host.isEmpty { payload["host"] = item.host }
        guard let d = try await requestRaw(method: "issues.detail", payload: payload) as? [String: Any] else {
            throw T3Error.decodingFailed("议题详情为空")
        }
        let states: [IssueStateOption] = ((d["states"] as? [[String: Any]]) ?? []).compactMap { s in
            guard let name = s["name"] as? String else { return nil }
            return IssueStateOption(category: (s["category"] as? String) ?? "open", name: name)
        }
        let comments: [IssueCommentItem] = ((d["comments"] as? [[String: Any]]) ?? []).compactMap { c in
            guard let id = c["id"] as? String else { return nil }
            let author = (c["author"] as? [String: Any])?["login"] as? String ?? "用户"
            return IssueCommentItem(
                id: id,
                authorLogin: author,
                body: (c["body"] as? String) ?? "",
                createdAt: (c["createdAt"] as? String).flatMap(ISO8601Decoder.parse) ?? Date()
            )
        }
        return IssueDetailModel(
            item: item,
            body: (d["body"] as? String) ?? "",
            writable: (d["writable"] as? Bool) ?? true,
            states: states,
            comments: comments
        )
    }

    func createIssue(scope: IssueScopeOption, title: String, body: String) async throws {
        var payload: [String: Any] = [
            "projectId": scope.projectId.rawValue,
            "tracker": scope.tracker,
            "scope": scope.scope,
            "title": String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1024)),
            "body": body,
            "labels": [String](),
            "assignees": [String]()
        ]
        if let host = scope.host, !host.isEmpty { payload["host"] = host }
        _ = try await requestRaw(method: "issues.create", payload: payload)
    }

    func commentOnIssue(item: IssueListItem, body: String) async throws {
        var payload: [String: Any] = [
            "projectId": item.projectId.rawValue,
            "tracker": item.tracker,
            "scope": item.scope,
            "key": item.key,
            "body": body
        ]
        if !item.host.isEmpty { payload["host"] = item.host }
        _ = try await requestRaw(method: "issues.comment", payload: payload)
    }

    func setIssueState(item: IssueListItem, stateName: String) async throws {
        var payload: [String: Any] = [
            "projectId": item.projectId.rawValue,
            "tracker": item.tracker,
            "scope": item.scope,
            "key": item.key,
            "state": stateName
        ]
        if !item.host.isEmpty { payload["host"] = item.host }
        _ = try await requestRaw(method: "issues.setState", payload: payload)
    }

    // MARK: - Usage & Host Resources (#44713, #44714, #43948)

    func getUsageSummary(days: Int) async throws -> UsageSummaryModel {
        let cal = Calendar.current
        let now = Date()
        let start = cal.date(byAdding: .day, value: -max(1, days - 1), to: now) ?? now
        let dayFmt = DateFormatter()
        dayFmt.locale = Locale(identifier: "en_US_POSIX")
        dayFmt.dateFormat = "yyyy-MM-dd"
        let sinceDay = dayFmt.string(from: start)
        let untilDay = dayFmt.string(from: now)

        let payload: [String: Any] = [
            "sinceDay": sinceDay,
            "untilDay": untilDay,
            "timeZone": TimeZone.current.identifier,
            "resolution": "day",
            "provisional": false
        ]
        guard let dict = try await requestRaw(method: "server.getUsageSummary", payload: payload) as? [String: Any] else {
            throw T3Error.decodingFailed("用量统计响应为空")
        }

        let buckets = (dict["buckets"] as? [[String: Any]]) ?? []
        var byDay: [String: (cost: Double, total: Int, input: Int, output: Int)] = [:]
        var byModel: [String: (provider: String, model: String, cost: Double, tokens: Int, sessions: Int)] = [:]
        var totalCost = 0.0
        var totalSavings = 0.0
        var totalTokens = 0

        for b in buckets {
            let day = (b["day"] as? String) ?? untilDay
            let provider = (b["provider"] as? String) ?? "agent"
            let model = (b["model"] as? String) ?? "unknown"
            let cost = (b["costUsd"] as? Double) ?? ((b["costUsd"] as? NSNumber)?.doubleValue ?? 0)
            let savings = (b["cacheSavingsUsd"] as? Double) ?? ((b["cacheSavingsUsd"] as? NSNumber)?.doubleValue ?? 0)
            let totals = (b["totals"] as? [String: Any]) ?? [:]
            let uncached = (totals["uncachedInputTokens"] as? Int) ?? 0
            let cached = (totals["cachedInputTokens"] as? Int) ?? 0
            let cacheCreate = (totals["cacheCreationTokens"] as? Int) ?? 0
            let output = (totals["outputTokens"] as? Int) ?? 0
            let inputSum = uncached + cached + cacheCreate
            let bucketTokens = inputSum + output
            let sessions = (b["sessions"] as? Int) ?? 0

            totalCost += cost
            totalSavings += savings
            totalTokens += bucketTokens

            var dayAcc = byDay[day] ?? (0, 0, 0, 0)
            dayAcc.cost += cost
            dayAcc.total += bucketTokens
            dayAcc.input += inputSum
            dayAcc.output += output
            byDay[day] = dayAcc

            let key = "\(provider)|\(model)"
            var modAcc = byModel[key] ?? (provider, model, 0, 0, 0)
            modAcc.cost += cost
            modAcc.tokens += bucketTokens
            modAcc.sessions += sessions
            byModel[key] = modAcc
        }

        let sources = (dict["sources"] as? [[String: Any]]) ?? []
        let distinctSessions = sources.reduce(0) { $0 + ((($1["distinctSessions"] as? Int) ?? 0)) }

        let accessReqs: [UsageAccessRequestModel] = ((dict["accessRequests"] as? [[String: Any]]) ?? []).compactMap { req in
            guard let inst = req["instanceId"] as? String else { return nil }
            return UsageAccessRequestModel(
                instanceId: ProviderInstanceID(rawValue: inst),
                driver: (req["driver"] as? String) ?? "codex",
                provider: (req["provider"] as? String) ?? "codex",
                paths: (req["paths"] as? [String]) ?? []
            )
        }

        let dailyPoints = byDay.keys.sorted().map { d -> UsageDayPoint in
            let v = byDay[d]!
            return UsageDayPoint(day: d, costUsd: v.cost, totalTokens: v.total, inputTokens: v.input, outputTokens: v.output)
        }
        let breakdown = byModel.values
            .map { UsageProviderBreakdown(provider: $0.provider, model: $0.model, costUsd: $0.cost, totalTokens: $0.tokens, sessions: $0.sessions) }
            .sorted { $0.costUsd != $1.costUsd ? $0.costUsd > $1.costUsd : $0.totalTokens > $1.totalTokens }

        return UsageSummaryModel(
            sinceDay: sinceDay,
            untilDay: untilDay,
            totalCostUsd: totalCost,
            cacheSavingsUsd: totalSavings,
            totalTokens: totalTokens,
            distinctSessions: distinctSessions,
            dailyPoints: dailyPoints,
            modelBreakdown: breakdown,
            accessRequests: accessReqs
        )
    }

    func refreshUsageLimits() async throws {
        _ = try await requestRaw(method: "server.refreshProviders", payload: ["limitsOnly": true])
    }

    func grantProviderUsageAccess(instanceId: ProviderInstanceID, enabled: Bool = true) async throws {
        let payload: [String: Any] = [
            "patch": [String: Any](),
            "providerInstanceMutation": [
                "type": "update",
                "instanceId": instanceId.rawValue,
                "patch": ["allowUsageAccess": enabled]
            ]
        ]
        _ = try? await requestRaw(method: "server.updateSettings", payload: payload)
        _ = try? await requestRaw(method: "server.updateProvider", payload: [
            "instanceId": instanceId.rawValue,
            "allowUsageAccess": enabled
        ])
        _ = try? await requestRaw(method: "server.refreshProviders", payload: ["limitsOnly": true])
    }

    func getHostResources() async throws -> HostResourcesModel {
        guard let d = try await requestRaw(method: "server.getHostResources", payload: [String: Any]()) as? [String: Any] else {
            throw T3Error.decodingFailed("主机资源快照为空")
        }
        let cpu = (d["cpuUtilization"] as? Double) ?? (d["cpuUtilization"] as? NSNumber)?.doubleValue
        let count = (d["cpuCount"] as? Int) ?? 0
        let avail = (d["availableMemoryBytes"] as? NSNumber)?.int64Value ?? 0
        let total = (d["totalMemoryBytes"] as? NSNumber)?.int64Value ?? 0
        let diskFree = (d["diskFreeBytes"] as? NSNumber)?.int64Value
        let diskTotal = (d["diskTotalBytes"] as? NSNumber)?.int64Value
        return HostResourcesModel(
            cpuUtilization: cpu,
            cpuCount: count,
            availableMemoryBytes: avail,
            totalMemoryBytes: total,
            diskFreeBytes: diskFree,
            diskTotalBytes: diskTotal
        )
    }

    // MARK: - Scheduled Tasks

    func subscribeScheduledTasks(onUpdate: @escaping ([ScheduledTaskModel]) -> Void) async throws -> StreamSubscription {
        try await subscribe(method: "scheduledTasks.subscribe", payload: [String: Any]()) { value in
            guard let dict = value as? [String: Any],
                  let rawTasks = dict["tasks"] as? [[String: Any]] else { return }
            let parsed = rawTasks.compactMap(Self.parseScheduledTask)
            onUpdate(parsed)
        }
    }

    func upsertScheduledTask(id: String? = nil,
                             title: String,
                             prompt: String,
                             enabled: Bool,
                             scheduleKind: ScheduledTaskScheduleKind,
                             intervalMinutes: Int = 60,
                             timeOfDay: String = "09:00",
                             weekdays: [Int] = [],
                             onceDate: Date = Date().addingTimeInterval(3600),
                             projectId: ProjectID,
                             modelSelection: ModelSelection,
                             runtimeMode: RuntimeMode,
                             interactionMode: ProviderInteractionMode) async throws {
        let schedule: [String: Any]
        switch scheduleKind {
        case .interval:
            schedule = ["type": "interval", "everyMs": max(1, intervalMinutes) * 60_000]
        case .fixedTime:
            var s: [String: Any] = ["type": "fixed_time", "timeOfDay": timeOfDay]
            if !weekdays.isEmpty && weekdays.count < 7 {
                s["weekdays"] = weekdays.sorted()
            }
            schedule = s
        case .once:
            schedule = ["type": "once", "runAt": ISO8601Decoder.formatter.string(from: onceDate)]
        case .webhook:
            schedule = ["type": "webhook"]
        }

        var payload: [String: Any] = [
            "commandId": CommandID.new().rawValue,
            "title": title.trimmingCharacters(in: .whitespacesAndNewlines),
            "prompt": prompt.trimmingCharacters(in: .whitespacesAndNewlines),
            "enabled": enabled,
            "schedule": schedule,
            "projectId": projectId.rawValue,
            "workspaceStrategy": ["type": "root"],
            "modelSelection": modelSelection.encoded,
            "runtimeMode": runtimeMode.rawValue,
            "interactionMode": interactionMode.rawValue,
            "createdBy": "user",
            "creationSource": "mobile"
        ]
        if let id { payload["id"] = id }
        _ = try await requestRaw(method: "scheduledTasks.upsert", payload: payload)
    }

    func setScheduledTaskEnabled(id: String, enabled: Bool) async throws {
        _ = try await requestRaw(method: "scheduledTasks.setEnabled", payload: ["id": id, "enabled": enabled])
    }

    func runScheduledTaskNow(id: String) async throws {
        _ = try await requestRaw(method: "scheduledTasks.runNow", payload: ["id": id])
    }

    func deleteScheduledTask(id: String) async throws {
        _ = try await requestRaw(method: "scheduledTasks.delete", payload: ["id": id])
    }

    private nonisolated static func parseScheduledTask(_ d: [String: Any]) -> ScheduledTaskModel? {
        guard let id = d["id"] as? String,
              let title = d["title"] as? String,
              let prompt = d["prompt"] as? String,
              let projectIdRaw = d["projectId"] as? String else { return nil }
        let sched = (d["schedule"] as? [String: Any]) ?? [:]
        let kindRaw = (sched["type"] as? String) ?? "interval"
        let kind = ScheduledTaskScheduleKind(rawValue: kindRaw) ?? .interval
        let everyMs = (sched["everyMs"] as? Int) ?? 3_600_000

        let modelSelection: ModelSelection
        if let mDict = d["modelSelection"] as? [String: Any],
           let data = try? JSONSerialization.data(withJSONObject: mDict),
           let decoded = try? JSONDecoder().decode(ModelSelection.self, from: data) {
            modelSelection = decoded
        } else {
            modelSelection = ModelSelection(instanceId: ProviderInstanceID(rawValue: "codex"), model: "gpt-5.4")
        }
        let runtime = (d["runtimeMode"] as? String).flatMap(RuntimeMode.init(rawValue:)) ?? .fullAccess
        let interaction = (d["interactionMode"] as? String).flatMap(ProviderInteractionMode.init(rawValue:)) ?? .default
        let webhook = d["webhook"] as? [String: Any]

        return ScheduledTaskModel(
            id: id,
            title: title,
            prompt: prompt,
            enabled: (d["enabled"] as? Bool) ?? true,
            scheduleKind: kind,
            intervalMinutes: max(1, everyMs / 60_000),
            timeOfDay: sched["timeOfDay"] as? String,
            weekdays: (sched["weekdays"] as? [Int]) ?? [],
            runAtISO: sched["runAt"] as? String,
            webhookURL: webhook?["url"] as? String,
            projectId: ProjectID(rawValue: projectIdRaw),
            modelSelection: modelSelection,
            runtimeMode: runtime,
            interactionMode: interaction,
            nextRunAt: (d["nextRunAt"] as? String).flatMap(ISO8601Decoder.parse),
            lastRunAt: (d["lastRunAt"] as? String).flatMap(ISO8601Decoder.parse),
            lastRunStatus: (d["lastRunStatus"] as? String) ?? "never",
            lastRunError: d["lastRunError"] as? String,
            runCount: (d["runCount"] as? Int) ?? 0
        )
    }
}

final class LocalUploadedImageCache: @unchecked Sendable {
    static let shared = LocalUploadedImageCache()
    private let lock = NSLock()
    private var storage: [String: Data] = [:]
    private var order: [String] = []
    private let maxEntries = 36

    func store(_ data: Data, for attachmentId: String) {
        guard !attachmentId.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        storage[attachmentId] = data
        order.removeAll { $0 == attachmentId }
        order.append(attachmentId)
        while order.count > maxEntries {
            let evicted = order.removeFirst()
            storage.removeValue(forKey: evicted)
        }
    }

    func data(for attachmentId: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return storage[attachmentId]
    }
}
