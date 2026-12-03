import Foundation
import Observation

enum ThreadShelfCategory: String, CaseIterable, Identifiable {
    case working
    case pinned
    case active
    case snoozed
    case settled

    var id: String { rawValue }

    var title: String {
        switch self {
        case .working: "运行中"
        case .pinned: "已置顶"
        case .active: "进行中"
        case .snoozed: "已暂缓"
        case .settled: "已结项"
        }
    }

    var systemImage: String {
        switch self {
        case .working: "bolt.horizontal.circle.fill"
        case .pinned: "pin.fill"
        case .active: "bubble.left.and.bubble.right"
        case .snoozed: "moon.zzz.fill"
        case .settled: "checkmark.circle.fill"
        }
    }
}

struct UndoableThreadAction: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let undoTitle: String
    private let undoClosure: @Sendable () async -> Void

    init(message: String, undoTitle: String = "撤销", undo: @escaping @Sendable () async -> Void) {
        self.message = message
        self.undoTitle = undoTitle
        self.undoClosure = undo
    }

    func performUndo() async {
        await undoClosure()
    }

    static func == (lhs: UndoableThreadAction, rhs: UndoableThreadAction) -> Bool {
        lhs.id == rhs.id
    }
}

@Observable
final class ThreadListStore {
    var projects: [ProjectShell] = []
    var threads: [ThreadShell] = []
    var hasReceivedSnapshot: Bool = false
    var lastError: String?
    var searchResults: [ThreadSearchHit] = []
    var isSearching: Bool = false

    private var subscription: StreamSubscription?
    private weak var client: T3Client?

    func start(client: T3Client) async {
        self.client = client
        subscription = try? await client.subscribeShell { item in
            Task { @MainActor [weak self] in
                self?.handle(item: item)
            }
        }
    }

    func stop() async {
        if let sub = subscription { await sub.cancel() }
        subscription = nil
    }

    @MainActor
    private func handle(item: ShellStreamItem) {
        switch item {
        case .snapshot(let snap):
            hasReceivedSnapshot = true
            projects = snap.projects
            threads = snap.threads.sorted(by: Self.recencyOrder)
        case .projectUpserted(_, let project):
            if let i = projects.firstIndex(where: { $0.id == project.id }) {
                projects[i] = project
            } else {
                projects.append(project)
            }
        case .projectRemoved(_, let id):
            projects.removeAll { $0.id == id }
            threads.removeAll { $0.projectId == id }
        case .threadUpserted(_, let thread):
            if let i = threads.firstIndex(where: { $0.id == thread.id }) {
                threads[i] = thread
            } else {
                threads.insert(thread, at: 0)
            }
            threads.sort(by: Self.recencyOrder)
        case .threadRemoved(_, let id):
            threads.removeAll { $0.id == id }
        }
    }

    private static func recencyOrder(lhs: ThreadShell, rhs: ThreadShell) -> Bool {
        let l = lhs.latestUserMessageAt ?? lhs.updatedAt
        let r = rhs.latestUserMessageAt ?? rhs.updatedAt
        return l > r
    }

    func threads(in projectId: ProjectID) -> [ThreadShell] {
        threads.filter { $0.projectId == projectId && $0.archivedAt == nil }
    }

    func project(for thread: ThreadShell) -> ProjectShell? {
        projects.first { $0.id == thread.projectId }
    }

    func project(id: ProjectID) -> ProjectShell? {
        projects.first { $0.id == id }
    }

    func shelfThreads(_ category: ThreadShelfCategory, projectFilter: ProjectID? = nil) -> [ThreadShell] {
        let pool = threads.filter { thread in
            guard thread.archivedAt == nil else { return false }
            if let projectFilter, thread.projectId != projectFilter { return false }
            return true
        }
        switch category {
        case .working:
            return pool.filter { $0.isWorking && !$0.isSnoozed }
        case .pinned:
            return pool.filter { $0.isPinned && !$0.isWorking && !$0.isSnoozed && !$0.isSettled }
        case .active:
            return pool.filter { !$0.isWorking && !$0.isPinned && !$0.isSnoozed && !$0.isSettled }
        case .snoozed:
            return pool.filter { $0.isSnoozed }
        case .settled:
            return pool.filter { $0.isSettled && !$0.isSnoozed && !$0.isWorking }
        }
    }
}
