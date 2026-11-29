import Foundation

// MARK: - Snooze & Lifecycle

nonisolated enum IndefiniteSnooze {
    static let untilISOString = "9999-12-31T23:59:59.000Z"

    static func isIndefinite(_ raw: String?) -> Bool {
        guard let raw, !raw.isEmpty else { return false }
        if raw.hasPrefix("9999-") { return true }
        if let date = ISO8601Decoder.parse(raw) {
            return date.timeIntervalSince1970 >= 253_402_214_400 // Year 9999
        }
        return false
    }

    static func isEffectivelySnoozed(snoozedUntil: String?, now: Date = Date()) -> Bool {
        guard let snoozedUntil, !snoozedUntil.isEmpty else { return false }
        if isIndefinite(snoozedUntil) { return true }
        guard let wakeDate = ISO8601Decoder.parse(snoozedUntil) else { return false }
        return wakeDate > now
    }

    static func wakeBadgeLabel(snoozedUntil: String?, now: Date = Date()) -> String {
        guard let snoozedUntil else { return "已暂缓" }
        if isIndefinite(snoozedUntil) { return "无限期" }
        guard let wakeDate = ISO8601Decoder.parse(snoozedUntil) else { return "已暂缓" }
        if wakeDate <= now { return "即将唤醒" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: wakeDate, relativeTo: now)
    }
}

struct SnoozePresetItem: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let subtitle: String
    let snoozedUntil: String

    nonisolated static func defaultPresets(now: Date = Date()) -> [SnoozePresetItem] {
        let cal = Calendar.current
        var items: [SnoozePresetItem] = []
        let timeFmt = DateFormatter()
        timeFmt.locale = Locale(identifier: "zh_Hans_CN")
        timeFmt.dateFormat = "MM月dd日 HH:mm"

        let oneHour = now.addingTimeInterval(3600)
        items.append(SnoozePresetItem(
            id: "1h",
            label: "1 小时后",
            subtitle: timeFmt.string(from: oneHour),
            snoozedUntil: ISO8601Decoder.formatter.string(from: oneHour)
        ))

        let fourHours = now.addingTimeInterval(4 * 3600)
        items.append(SnoozePresetItem(
            id: "4h",
            label: "4 小时后",
            subtitle: timeFmt.string(from: fourHours),
            snoozedUntil: ISO8601Decoder.formatter.string(from: fourHours)
        ))

        if let tomorrow = cal.date(byAdding: .day, value: 1, to: now),
           let tomorrowMorning = cal.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) {
            items.append(SnoozePresetItem(
                id: "tomorrow_9am",
                label: "明天上午",
                subtitle: timeFmt.string(from: tomorrowMorning),
                snoozedUntil: ISO8601Decoder.formatter.string(from: tomorrowMorning)
            ))
        }

        if let nextWeek = cal.date(byAdding: .day, value: 7, to: now),
           let nextWeekMorning = cal.date(bySettingHour: 9, minute: 0, second: 0, of: nextWeek) {
            items.append(SnoozePresetItem(
                id: "next_week",
                label: "一周后",
                subtitle: timeFmt.string(from: nextWeekMorning),
                snoozedUntil: ISO8601Decoder.formatter.string(from: nextWeekMorning)
            ))
        }

        items.append(SnoozePresetItem(
            id: "indefinite",
            label: "无限期暂缓",
            subtitle: "保持暂缓，直到手动唤醒",
            snoozedUntil: IndefiniteSnooze.untilISOString
        ))
        return items
    }
}

// MARK: - Follow-up & Workspace Launch Strategy

enum FollowUpBehavior: String, CaseIterable, Codable, Identifiable, Sendable {
    case steer
    case queue
    case restart

    var id: String { rawValue }

    var label: String {
        switch self {
        case .steer: "立即引导当前轮次"
        case .queue: "加入待发队列"
        case .restart: "中断并重新开始"
        }
    }

    var shortLabel: String {
        switch self {
        case .steer: "引导"
        case .queue: "排队"
        case .restart: "重跑"
        }
    }
}

enum WorkspaceLaunchMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case root
    case worktree

    var id: String { rawValue }

    var label: String {
        switch self {
        case .root: "本地主目录"
        case .worktree: "独立工作树 (Worktree)"
        }
    }

    var subtitle: String {
        switch self {
        case .root: "直接在项目当前检出目录中执行"
        case .worktree: "基于指定分支创建隔离的 Git 工作树"
        }
    }
}

struct WorkspaceContextChip: Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case file
        case directory
    }
    let id: String
    let path: String
    let kind: Kind

    var displayName: String {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let last = trimmed.split(separator: "/").last {
            return String(last)
        }
        return path
    }
}

// MARK: - Queue, Subagents & Secret Requests

struct QueuedRunItem: Identifiable, Hashable, Sendable {
    let id: String
    var text: String
    let createdAt: Date
    let attachmentsCount: Int
}

struct SubagentItem: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let status: String
    let childThreadId: String?
    let model: String?
    let summary: String?
    let updatedAt: Date

    var isActive: Bool {
        ["preparing", "starting", "running", "waiting", "queued"].contains(status)
    }

    var statusLabel: String {
        switch status {
        case "running", "starting", "preparing": "运行中"
        case "waiting", "queued": "等待中"
        case "completed": "已完成"
        case "failed", "error": "失败"
        case "cancelled", "interrupted", "stopped": "已停止"
        default: status
        }
    }
}

struct SecretRequestField: Identifiable, Hashable, Sendable {
    let name: String
    let label: String
    let placeholder: String?
    let isSecret: Bool

    var id: String { name }
}

struct PendingSecretRequest: Identifiable, Hashable, Sendable {
    let turnItemId: String
    let threadId: ThreadID
    let label: String
    let reason: String
    let urlString: String?
    let placeholder: String?
    let delivery: String?
    let fields: [SecretRequestField]
    let createdAt: Date

    var id: String { turnItemId }

    /// Preserves square brackets and query parameters in URLs (#44810).
    var validPageURL: URL? {
        guard let raw = urlString?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        if let direct = URL(string: raw),
           let scheme = direct.scheme?.lowercased(),
           (scheme == "https" || scheme == "http"),
           direct.host != nil {
            return direct
        }
        var allowed = CharacterSet.urlQueryAllowed
        allowed.insert(charactersIn: "[]#/:?&=+@!$'()*,;%-._~")
        if let encoded = raw.addingPercentEncoding(withAllowedCharacters: allowed),
           let fallback = URL(string: encoded),
           let scheme = fallback.scheme?.lowercased(),
           (scheme == "https" || scheme == "http"),
           fallback.host != nil {
            return fallback
        }
        return nil
    }
}

struct ThreadSearchHit: Identifiable, Hashable, Sendable {
    let threadId: ThreadID
    let projectId: ProjectID?
    let title: String
    let snippet: String?
    let updatedAt: Date?

    var id: String { threadId.rawValue }
}

// MARK: - Workspace Files & Search

struct WorkspaceEntry: Identifiable, Hashable, Sendable {
    enum Kind: String, Hashable, Sendable {
        case file
        case directory
    }
    let path: String
    let kind: Kind
    let ignored: Bool

    var id: String { path }

    var name: String {
        let clean = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return clean.split(separator: "/").last.map(String.init) ?? path
    }

    var fileExtension: String {
        (name as NSString).pathExtension.lowercased()
    }

    var isMarkdown: Bool {
        ["md", "markdown", "mdx"].contains(fileExtension)
    }

    var isTabular: Bool {
        ["csv", "tsv"].contains(fileExtension)
    }

    var isImage: Bool {
        ["png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "ico", "heic"].contains(fileExtension)
    }

    var isHTML: Bool {
        ["html", "htm"].contains(fileExtension)
    }
}

struct WorkspaceFileDocument: Hashable, Sendable {
    let relativePath: String
    let contents: String
    let byteLength: Int
    let truncated: Bool
    let readOnly: Bool
}

struct WorkspaceContentMatch: Identifiable, Hashable, Sendable {
    let id: String
    let path: String
    let lineNumber: Int
    let lineContent: String
}

struct FilesystemEntry: Identifiable, Hashable, Sendable {
    let name: String
    let path: String
    let isDirectory: Bool
    let isGitRepo: Bool

    var id: String { path }
}

// MARK: - Diff & Code Review

enum ReviewSourceSection: String, CaseIterable, Identifiable, Sendable {
    case branchRange = "branch-range"
    case workingTree = "working-tree"
    case latestTurn = "latest-turn"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .branchRange: "分支变更"
        case .workingTree: "未提交"
        case .latestTurn: "最近一轮"
        }
    }
}

struct ParsedDiffLine: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case header
        case hunkHeader
        case context
        case addition
        case deletion
    }
    let id: Int
    let kind: Kind
    let text: String
    let oldLine: Int?
    let newLine: Int?
}

struct ParsedDiffFile: Identifiable, Hashable, Sendable {
    let id: String
    let path: String
    let previousPath: String?
    let changeType: String
    let additions: Int
    let deletions: Int
    let lines: [ParsedDiffLine]

    var isTestFile: Bool {
        let lower = path.lowercased()
        return lower.contains("/test/")
            || lower.contains("/tests/")
            || lower.contains("__tests__")
            || lower.hasSuffix(".test.ts")
            || lower.hasSuffix(".test.tsx")
            || lower.hasSuffix(".spec.ts")
            || lower.hasSuffix(".spec.tsx")
            || lower.hasSuffix("tests.swift")
            || lower.hasSuffix("_test.go")
            || lower.hasSuffix("_test.py")
            || lower.contains("test_")
    }
}

nonisolated enum UnifiedDiffParser {
    static func parse(_ rawDiff: String) -> [ParsedDiffFile] {
        guard !rawDiff.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let rawLines = rawDiff.components(separatedBy: "\n")
        var files: [ParsedDiffFile] = []

        var currentPath: String?
        var previousPath: String?
        var additions = 0
        var deletions = 0
        var changeType = "change"
        var parsedLines: [ParsedDiffLine] = []
        var oldLineNum = 0
        var newLineNum = 0
        var lineCounter = 0

        func flushCurrent() {
            guard let path = currentPath, !path.isEmpty else { return }
            files.append(ParsedDiffFile(
                id: "\(files.count):\(path)",
                path: path,
                previousPath: previousPath != path ? previousPath : nil,
                changeType: changeType,
                additions: additions,
                deletions: deletions,
                lines: parsedLines
            ))
            currentPath = nil
            previousPath = nil
            additions = 0
            deletions = 0
            changeType = "change"
            parsedLines = []
        }

        for line in rawLines {
            if line.hasPrefix("diff --git ") {
                flushCurrent()
                let parts = line.dropFirst("diff --git ".count).split(separator: " ")
                if parts.count >= 2 {
                    let oldRaw = String(parts[0])
                    let newRaw = String(parts[1])
                    previousPath = oldRaw.hasPrefix("a/") ? String(oldRaw.dropFirst(2)) : oldRaw
                    currentPath = newRaw.hasPrefix("b/") ? String(newRaw.dropFirst(2)) : newRaw
                }
                continue
            }
            if line.hasPrefix("new file mode") {
                changeType = "new"
                continue
            }
            if line.hasPrefix("deleted file mode") {
                changeType = "deleted"
                continue
            }
            if line.hasPrefix("rename from ") {
                previousPath = String(line.dropFirst("rename from ".count))
                changeType = "rename-changed"
                continue
            }
            if line.hasPrefix("rename to ") {
                currentPath = String(line.dropFirst("rename to ".count))
                continue
            }
            if line.hasPrefix("--- ") {
                let p = String(line.dropFirst(4))
                if p != "/dev/null", previousPath == nil {
                    previousPath = p.hasPrefix("a/") ? String(p.dropFirst(2)) : p
                }
                continue
            }
            if line.hasPrefix("+++ ") {
                let p = String(line.dropFirst(4))
                if p != "/dev/null" {
                    currentPath = p.hasPrefix("b/") ? String(p.dropFirst(2)) : p
                }
                continue
            }
            if line.hasPrefix("@@") {
                if currentPath == nil { currentPath = "patch" }
                let coords = parseHunkHeader(line)
                oldLineNum = coords.oldStart
                newLineNum = coords.newStart
                lineCounter += 1
                parsedLines.append(ParsedDiffLine(
                    id: lineCounter,
                    kind: .hunkHeader,
                    text: line,
                    oldLine: nil,
                    newLine: nil
                ))
                continue
            }
            guard currentPath != nil else { continue }
            if line.hasPrefix("index ") || line == "\\ No newline at end of file" {
                continue
            }
            lineCounter += 1
            if line.hasPrefix("+") {
                additions += 1
                parsedLines.append(ParsedDiffLine(
                    id: lineCounter,
                    kind: .addition,
                    text: String(line.dropFirst()),
                    oldLine: nil,
                    newLine: newLineNum
                ))
                newLineNum += 1
            } else if line.hasPrefix("-") {
                deletions += 1
                parsedLines.append(ParsedDiffLine(
                    id: lineCounter,
                    kind: .deletion,
                    text: String(line.dropFirst()),
                    oldLine: oldLineNum,
                    newLine: nil
                ))
                oldLineNum += 1
            } else {
                let text = line.hasPrefix(" ") ? String(line.dropFirst()) : line
                parsedLines.append(ParsedDiffLine(
                    id: lineCounter,
                    kind: .context,
                    text: text,
                    oldLine: oldLineNum > 0 ? oldLineNum : nil,
                    newLine: newLineNum > 0 ? newLineNum : nil
                ))
                if oldLineNum > 0 { oldLineNum += 1 }
                if newLineNum > 0 { newLineNum += 1 }
            }
        }
        flushCurrent()
        return files
    }

    private static func parseHunkHeader(_ header: String) -> (oldStart: Int, newStart: Int) {
        // e.g. @@ -12,5 +14,8 @@
        var oldStart = 1
        var newStart = 1
        let parts = header.split(separator: " ")
        for part in parts {
            if part.hasPrefix("-") {
                let num = part.dropFirst().split(separator: ",").first.flatMap { Int($0) }
                if let num { oldStart = num }
            } else if part.hasPrefix("+") {
                let num = part.dropFirst().split(separator: ",").first.flatMap { Int($0) }
                if let num { newStart = num }
            }
        }
        return (oldStart, newStart)
    }
}

// MARK: - Remote Terminal

struct TerminalSessionInfo: Identifiable, Hashable, Sendable {
    let terminalId: String
    var label: String
    var status: String
    var cwd: String
    var pid: Int?
    var exitCode: Int?
    var cols: Int
    var rows: Int
    var error: String?

    var id: String { terminalId }
}

enum TerminalStreamEventItem: Sendable {
    case snapshot(TerminalSessionInfo, history: String)
    case output(String)
    case exited(exitCode: Int?)
    case cleared
    case error(String)
    case activity(label: String)
}

nonisolated enum ANSITextSanitizer {
    /// Strips ANSI CSI/OSC sequences and resolves carriage returns / backspaces for clean mobile display.
    static func renderPlainText(_ raw: String, maxCharacters: Int = 120_000) -> String {
        guard !raw.isEmpty else { return "" }
        // Strip OSC sequences: ESC ] ... (BEL or ESC \)
        var text = raw.replacingOccurrences(
            of: "\u{001B}\\][^\u{0007}\u{001B}]*(?:\u{0007}|\u{001B}\\\\)",
            with: "",
            options: .regularExpression
        )
        // Strip CSI sequences: ESC [ ... [0x40-0x7E]
        text = text.replacingOccurrences(
            of: "\u{001B}\\[[0-9;?]*[ -/]*[@-~]",
            with: "",
            options: .regularExpression
        )
        // Strip remaining 2-char ESC sequences
        text = text.replacingOccurrences(
            of: "\u{001B}[@-Z\\\\-_]",
            with: "",
            options: .regularExpression
        )
        text = text.replacingOccurrences(of: "\r\n", with: "\n")

        var outputLines: [String] = []
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            // Handle \r overwrites within a single line (e.g. progress bars)
            let segments = rawLine.split(separator: "\r", omittingEmptySubsequences: false)
            let active = segments.last.map(String.init) ?? ""
            var chars: [Character] = []
            for ch in active {
                if ch == "\u{0008}" {
                    if !chars.isEmpty { chars.removeLast() }
                } else if ch >= " " || ch == "\t" {
                    chars.append(ch)
                }
            }
            outputLines.append(String(chars))
        }

        let joined = outputLines.joined(separator: "\n")
        if joined.count <= maxCharacters {
            return joined
        }
        return String(joined.suffix(maxCharacters))
    }
}

// MARK: - Pull Requests

struct PullRequestLabelItem: Identifiable, Hashable, Sendable {
    let name: String
    let colorHex: String?
    var id: String { name }
}

struct PullRequestListItem: Identifiable, Hashable, Sendable {
    let provider: String
    let host: String
    let projectId: ProjectID
    let projectTitle: String
    let repository: String
    let number: Int
    let title: String
    let url: String
    let authorLogin: String?
    let headBranch: String
    let baseBranch: String
    let state: String
    let isDraft: Bool
    let mergeability: String
    var additions: Int
    var deletions: Int
    let updatedAt: Date
    let viewerReviewRequested: Bool
    let reviewDecision: String?
    let checksState: String?
    let labels: [PullRequestLabelItem]

    var id: String { "\(host)|\(repository)#\(number)" }

    var stateLabel: String {
        if isDraft && state == "open" { return "草稿" }
        switch state {
        case "open": return "开启"
        case "merged": return "已合并"
        case "closed": return "已关闭"
        default: return state
        }
    }
}

struct PullRequestCheckItem: Identifiable, Hashable, Sendable {
    let name: String
    let status: String
    let description: String?
    let url: String?
    let isRequired: Bool

    var id: String { "\(name)|\(url ?? "")" }
}

struct PullRequestCommentItem: Identifiable, Hashable, Sendable {
    let id: String
    let authorLogin: String
    let body: String
    let createdAt: Date
    let path: String?
    let line: Int?
    let isResolved: Bool
}

struct PullRequestDetailModel: Hashable, Sendable {
    let item: PullRequestListItem
    let workspaceRoot: String
    let body: String
    let changedFiles: Int
    let checks: [PullRequestCheckItem]
    var comments: [PullRequestCommentItem]
    let canComment: Bool
    let canMerge: Bool
    let mergeMethods: [String]
    let availableActions: [String]
    var viewedFilePaths: Set<String>
}

// MARK: - Issues

struct IssueListItem: Identifiable, Hashable, Sendable {
    let tracker: String
    let host: String
    let scope: String
    let key: String
    let displayKey: String
    let projectId: ProjectID
    let projectTitle: String
    let title: String
    let url: String
    let authorLogin: String?
    let stateCategory: String // "open" | "closed"
    let stateName: String
    let updatedAt: Date
    let assignees: [String]
    let labels: [PullRequestLabelItem]
    let commentCount: Int

    var id: String { "\(tracker)|\(host)|\(scope)|\(key)" }
}

struct IssueStateOption: Identifiable, Hashable, Sendable {
    let category: String
    let name: String
    var id: String { name }
}

struct IssueCommentItem: Identifiable, Hashable, Sendable {
    let id: String
    let authorLogin: String
    let body: String
    let createdAt: Date
}

struct IssueScopeOption: Identifiable, Hashable, Sendable {
    let projectId: ProjectID
    let projectTitle: String
    let tracker: String
    let host: String?
    let scope: String

    var id: String { "\(projectId.rawValue)|\(tracker)|\(host ?? "")|\(scope)" }
}

struct IssueDetailModel: Hashable, Sendable {
    let item: IssueListItem
    let body: String
    let writable: Bool
    let states: [IssueStateOption]
    let comments: [IssueCommentItem]
}

// MARK: - Usage & Host Telemetry

struct ProviderUsageWindowModel: Identifiable, Hashable, Sendable {
    let id: String
    let kind: String
    let label: String
    let usedPercent: Double
    let resetsAt: Date?
}

struct ProviderUsageAccountModel: Identifiable, Hashable, Sendable {
    let id: String
    let providerLabel: String
    let driver: String
    let accountSubtitle: String?
    let windows: [ProviderUsageWindowModel]
    let needsUsageAccess: Bool
    let unavailableMessage: String?
    let instanceId: ProviderInstanceID?
}

struct UsageDayPoint: Identifiable, Hashable, Sendable {
    let day: String
    let costUsd: Double
    let totalTokens: Int
    let inputTokens: Int
    let outputTokens: Int

    var id: String { day }

    var shortLabel: String {
        if day.count >= 10 {
            return String(day.suffix(5))
        }
        return day
    }
}

struct UsageProviderBreakdown: Identifiable, Hashable, Sendable {
    let provider: String
    let model: String
    let costUsd: Double
    let totalTokens: Int
    let sessions: Int

    var id: String { "\(provider)|\(model)" }
}

struct UsageAccessRequestModel: Identifiable, Hashable, Sendable {
    let instanceId: ProviderInstanceID
    let driver: String
    let provider: String
    let paths: [String]

    var id: String { instanceId.rawValue }
}

struct UsageSummaryModel: Hashable, Sendable {
    let sinceDay: String
    let untilDay: String
    let totalCostUsd: Double
    let cacheSavingsUsd: Double
    let totalTokens: Int
    let distinctSessions: Int
    let dailyPoints: [UsageDayPoint]
    let modelBreakdown: [UsageProviderBreakdown]
    let accessRequests: [UsageAccessRequestModel]
}

struct HostResourcesModel: Equatable, Sendable {
    let cpuUtilization: Double?
    let cpuCount: Int
    let availableMemoryBytes: Int64
    let totalMemoryBytes: Int64
    let diskFreeBytes: Int64?
    let diskTotalBytes: Int64?

    var memoryUsedPercent: Double {
        guard totalMemoryBytes > 0 else { return 0 }
        let used = max(0, totalMemoryBytes - availableMemoryBytes)
        return min(100, (Double(used) / Double(totalMemoryBytes)) * 100.0)
    }

    var diskUsedPercent: Double? {
        guard let free = diskFreeBytes, let total = diskTotalBytes, total > 0 else { return nil }
        let used = max(0, total - free)
        return min(100, (Double(used) / Double(total)) * 100.0)
    }

    nonisolated static func formatBytes(_ bytes: Int64) -> String {
        let gb = Double(bytes) / 1_073_741_824.0
        if gb >= 1.0 {
            return String(format: "%.1f GB", gb)
        }
        let mb = Double(bytes) / 1_048_576.0
        return String(format: "%.0f MB", mb)
    }
}

struct HostPressureModel: Equatable, Sendable {
    let memory: String
    let cpu: String
    let io: String
    let disk: String
    let diskFreeBytes: Int64?
    let heaviestAgentNames: [String]

    var worstLevel: String {
        let all = [memory, cpu, io, disk]
        if all.contains("severe") { return "severe" }
        if all.contains("elevated") { return "elevated" }
        return "none"
    }

    var isWarningVisible: Bool {
        worstLevel != "none"
    }

    var summaryText: String {
        var reasons: [String] = []
        if memory != "none" { reasons.append("内存\(memory == "severe" ? "严重不足" : "偏高")") }
        if disk != "none" {
            if let free = diskFreeBytes {
                reasons.append("磁盘剩余 \(HostResourcesModel.formatBytes(free))")
            } else {
                reasons.append("磁盘空间紧张")
            }
        }
        if cpu != "none" { reasons.append("CPU 负载\(cpu == "severe" ? "过载" : "偏高")") }
        if io != "none" { reasons.append("磁盘 I/O 繁忙") }
        let base = "远程主机资源告警：" + reasons.joined(separator: " · ")
        if !heaviestAgentNames.isEmpty {
            return base + "（主要占用：\(heaviestAgentNames.prefix(2).joined(separator: "、"))）"
        }
        return base
    }
}

// MARK: - Scheduled Tasks

enum ScheduledTaskScheduleKind: String, CaseIterable, Identifiable, Sendable {
    case interval
    case fixedTime = "fixed_time"
    case once
    case webhook

    var id: String { rawValue }

    var label: String {
        switch self {
        case .interval: "按间隔循环"
        case .fixedTime: "每日定时"
        case .once: "单次定时"
        case .webhook: "Webhook 触发"
        }
    }
}

struct ScheduledTaskModel: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let prompt: String
    var enabled: Bool
    let scheduleKind: ScheduledTaskScheduleKind
    let intervalMinutes: Int?
    let timeOfDay: String?
    let weekdays: [Int]
    let runAtISO: String?
    let webhookURL: String?
    let projectId: ProjectID
    let modelSelection: ModelSelection
    let runtimeMode: RuntimeMode
    let interactionMode: ProviderInteractionMode
    let nextRunAt: Date?
    let lastRunAt: Date?
    let lastRunStatus: String
    let lastRunError: String?
    let runCount: Int

    var scheduleSummary: String {
        switch scheduleKind {
        case .interval:
            let mins = intervalMinutes ?? 60
            if mins % 60 == 0 {
                return "每 \(mins / 60) 小时运行"
            }
            return "每 \(mins) 分钟运行"
        case .fixedTime:
            let time = timeOfDay ?? "09:00"
            if weekdays.isEmpty || weekdays.count == 7 {
                return "每天 \(time)"
            }
            let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
            let days = weekdays.sorted().compactMap { (0..<7).contains($0) ? names[$0] : nil }
            return "\(days.joined(separator: "、")) \(time)"
        case .once:
            if let raw = runAtISO, let date = ISO8601Decoder.parse(raw) {
                let f = DateFormatter()
                f.locale = Locale(identifier: "zh_Hans_CN")
                f.dateFormat = "yyyy-MM-dd HH:mm"
                return "单次：\(f.string(from: date))"
            }
            return "单次执行"
        case .webhook:
            return "Webhook 触发"
        }
    }
}

// MARK: - Markdown Image Extraction & Path Normalization

struct MarkdownImageDescriptor: Identifiable, Hashable, Sendable {
    let alt: String
    let rawSource: String

    var id: String { "\(alt)|\(rawSource)" }
}

nonisolated enum MarkdownImageExtractor {
    /// Parses a standalone Markdown image line (`![alt](src)` or `[![alt](src)](href)`).
    static func parseStandaloneLine(_ trimmed: String) -> MarkdownImageDescriptor? {
        let extracted = extractAll(from: trimmed)
        guard extracted.count == 1 else { return nil }
        let remainder = stripImageTokens(from: trimmed)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "[]()")))
        return remainder.isEmpty ? extracted[0] : nil
    }

    /// Extracts all Markdown image occurrences `![alt](src)` from arbitrary Markdown text.
    static func extractAll(from text: String) -> [MarkdownImageDescriptor] {
        guard text.contains("![") else { return [] }
        var results: [MarkdownImageDescriptor] = []
        var seen: Set<String> = []
        var index = text.startIndex

        while index < text.endIndex {
            guard let bangRange = text.range(of: "![", range: index..<text.endIndex) else { break }
            // Ensure not escaped `\![`
            if bangRange.lowerBound > text.startIndex {
                let prev = text[text.index(before: bangRange.lowerBound)]
                if prev == "\\" {
                    index = bangRange.upperBound
                    continue
                }
            }
            guard let parsed = consumeImage(in: text, from: bangRange.lowerBound) else {
                index = bangRange.upperBound
                continue
            }
            if !parsed.descriptor.rawSource.isEmpty, seen.insert(parsed.descriptor.id).inserted {
                results.append(parsed.descriptor)
            }
            index = parsed.nextIndex
        }
        return results
    }

    /// Removes `![alt](src)` tokens from inline text so `AttributedString(markdown:)` does not render broken image alt text twice.
    static func stripImageTokens(from text: String) -> String {
        guard text.contains("![") else { return text }
        var output = ""
        var index = text.startIndex
        while index < text.endIndex {
            guard let bangRange = text.range(of: "![", range: index..<text.endIndex) else {
                output.append(contentsOf: text[index..<text.endIndex])
                break
            }
            if bangRange.lowerBound > text.startIndex, text[text.index(before: bangRange.lowerBound)] == "\\" {
                output.append(contentsOf: text[index..<bangRange.upperBound])
                index = bangRange.upperBound
                continue
            }
            output.append(contentsOf: text[index..<bangRange.lowerBound])
            if let parsed = consumeImage(in: text, from: bangRange.lowerBound) {
                index = parsed.nextIndex
            } else {
                output.append("![")
                index = bangRange.upperBound
            }
        }
        return output
    }

    /// Normalizes a Markdown image `src` into a host/workspace file path when it is not an external HTTP/data/server-asset URL.
    static func normalizeWorkspacePath(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://")
            || lower.hasPrefix("https://")
            || lower.hasPrefix("data:")
            || lower.hasPrefix("/api/assets/")
            || lower.hasPrefix("/attachments/") {
            return nil
        }

        // Strip fragment / query
        var clean = trimmed
        if let hashIdx = clean.firstIndex(of: "#") {
            clean = String(clean[..<hashIdx])
        }
        if let queryIdx = clean.firstIndex(of: "?") {
            clean = String(clean[..<queryIdx])
        }

        if lower.hasPrefix("file://") {
            if let fileURL = URL(string: clean), fileURL.isFileURL, !fileURL.path.isEmpty {
                return fileURL.path
            }
            let dropped = String(clean.dropFirst("file://".count))
            return dropped.removingPercentEncoding ?? dropped
        }

        var decoded = clean.removingPercentEncoding ?? clean
        while decoded.hasPrefix("./") {
            decoded = String(decoded.dropFirst(2))
        }
        return decoded.isEmpty ? nil : decoded
    }

    private static func consumeImage(in text: String, from start: String.Index) -> (descriptor: MarkdownImageDescriptor, nextIndex: String.Index)? {
        let altStart = text.index(start, offsetBy: 2)
        var cursor = altStart
        var bracketDepth = 1
        while cursor < text.endIndex && bracketDepth > 0 {
            let ch = text[cursor]
            if ch == "\\" {
                cursor = text.index(after: cursor)
                if cursor < text.endIndex { cursor = text.index(after: cursor) }
                continue
            }
            if ch == "[" { bracketDepth += 1 }
            else if ch == "]" { bracketDepth -= 1 }
            if bracketDepth > 0 {
                cursor = text.index(after: cursor)
            }
        }
        guard bracketDepth == 0, cursor < text.endIndex else { return nil }
        let alt = String(text[altStart..<cursor]).trimmingCharacters(in: .whitespacesAndNewlines)
        let afterCloseBracket = text.index(after: cursor)
        guard afterCloseBracket < text.endIndex, text[afterCloseBracket] == "(" else { return nil }

        let rawInsideStart = text.index(after: afterCloseBracket)
        var pCursor = rawInsideStart
        if pCursor < text.endIndex && text[pCursor] == "<" {
            let angleStart = text.index(after: pCursor)
            guard let angleEnd = text[angleStart..<text.endIndex].firstIndex(of: ">") else { return nil }
            let src = String(text[angleStart..<angleEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
            var closeParen = text.index(after: angleEnd)
            while closeParen < text.endIndex && text[closeParen] != ")" {
                closeParen = text.index(after: closeParen)
            }
            guard closeParen < text.endIndex else { return nil }
            return (MarkdownImageDescriptor(alt: alt, rawSource: src), text.index(after: closeParen))
        }

        var parenDepth = 1
        while pCursor < text.endIndex && parenDepth > 0 {
            let ch = text[pCursor]
            if ch == "\\" {
                pCursor = text.index(after: pCursor)
                if pCursor < text.endIndex { pCursor = text.index(after: pCursor) }
                continue
            }
            if ch == "(" { parenDepth += 1 }
            else if ch == ")" { parenDepth -= 1 }
            if parenDepth > 0 {
                pCursor = text.index(after: pCursor)
            }
        }
        guard parenDepth == 0, pCursor < text.endIndex else { return nil }
        let inside = String(text[rawInsideStart..<pCursor]).trimmingCharacters(in: .whitespacesAndNewlines)
        let src: String
        if let quoteSpace = inside.range(of: #" +["']"#, options: .regularExpression) {
            src = String(inside[..<quoteSpace.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            src = inside
        }
        return (MarkdownImageDescriptor(alt: alt, rawSource: src), text.index(after: pCursor))
    }
}
