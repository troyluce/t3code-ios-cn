import Foundation
import SwiftUI

struct ThreadRow: View {
    let thread: ThreadShell
    var showProjectName: Bool = false
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        HStack(alignment: .center, spacing: T3Spacing.md) {
            statusIndicator
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if thread.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(T3Color.primary)
                    }
                    Text(thread.title)
                        .font(.system(size: 15, weight: thread.isWorking ? .semibold : .medium))
                        .foregroundStyle(T3Color.textPrimary)
                        .lineLimit(1)
                }

                HStack(spacing: 5) {
                    if showProjectName, let proj = env.threadList.project(id: thread.projectId) {
                        Label(proj.title, systemImage: "folder")
                            .font(T3Typography.caption)
                            .foregroundStyle(T3Color.textSecondary)
                            .lineLimit(1)
                        Text("·")
                            .font(T3Typography.caption)
                            .foregroundStyle(T3Color.textTertiary)
                    }
                    Text(modelSubtitleLine)
                        .font(T3Typography.caption)
                        .foregroundStyle(T3Color.textSecondary)
                        .lineLimit(1)
                    if let branch = thread.branch, !branch.isEmpty {
                        Text("·")
                            .font(T3Typography.caption)
                            .foregroundStyle(T3Color.textTertiary)
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 9))
                            .foregroundStyle(T3Color.textTertiary)
                        Text(branch)
                            .font(T3Typography.caption)
                            .foregroundStyle(T3Color.textSecondary)
                            .lineLimit(1)
                    }
                }
            }
            .layoutPriority(1)

            Spacer(minLength: T3Spacing.sm)

            HStack(alignment: .center, spacing: 6) {
                if let prNum = thread.linkedPullRequestNumber {
                    Text("#\(prNum)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(T3Color.primary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(T3Color.primary.opacity(0.12), in: Capsule())
                }

                if thread.queuedCount > 0 {
                    Label("\(thread.queuedCount)", systemImage: "text.append")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(T3Color.textSecondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(T3Color.surfaceMuted, in: Capsule())
                }

                if thread.isSnoozed {
                    HStack(spacing: 3) {
                        Image(systemName: "moon.zzz.fill")
                            .font(.system(size: 9))
                        Text(IndefiniteSnooze.wakeBadgeLabel(snoozedUntil: thread.snoozedUntil))
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(T3Color.warning)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(T3Color.warning.opacity(0.14), in: Capsule())
                } else {
                    Text(relativeDate)
                        .font(T3Typography.caption)
                        .foregroundStyle(T3Color.textTertiary)
                        .monospacedDigit()
                        .fixedSize(horizontal: true, vertical: false)
                }

                if thread.hasPendingApprovals || thread.hasPendingUserInput || thread.hasPendingSecretRequest {
                    Image(systemName: thread.hasPendingSecretRequest ? "key.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(T3Color.warning)
                        .font(.caption)
                }
                if thread.hasActionableProposedPlan {
                    Image(systemName: "list.bullet.clipboard.fill")
                        .foregroundStyle(T3Color.primary)
                        .font(.caption)
                }
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var statusIndicator: some View {
        if thread.isWorking {
            ProgressView()
                .controlSize(.small)
                .tint(T3Color.warning)
        } else {
            Image(systemName: iconName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(stateColor)
        }
    }

    private var stateColor: Color {
        if thread.isSnoozed { return T3Color.warning }
        if thread.isSettled { return T3Color.success }
        switch thread.latestTurn?.state {
        case .running:     return T3Color.warning
        case .error:       return T3Color.danger
        case .interrupted: return T3Color.textTertiary
        case .completed:   return T3Color.success
        case .none:        return T3Color.textTertiary
        }
    }

    private var iconName: String {
        if thread.isSnoozed { return "moon.zzz.fill" }
        if thread.isSettled { return "checkmark.circle.fill" }
        switch thread.latestTurn?.state {
        case .running:     return "ellipsis.message"
        case .error:       return "exclamationmark.triangle"
        case .interrupted: return "pause.circle"
        case .completed:   return "bubble.left.and.text.bubble.right"
        case .none:        return "bubble.left"
        }
    }

    private var modelSubtitleLine: String {
        env.serverConfig?.modelDisplayLabel(selection: thread.modelSelection)
            ?? thread.modelSelection.model
    }

    private var relativeDate: String {
        let date = thread.latestUserMessageAt ?? thread.updatedAt
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}
