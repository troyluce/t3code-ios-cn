import SwiftUI

struct MainTabView: View {
    @Environment(AppEnvironment.self) private var env
    @AppStorage("accent") private var accentRaw: String = AppAccent.blue.rawValue
    @AppStorage("mobileThemeId") private var mobileThemeRaw: String = MobileThemeID.t3Code.rawValue
    @AppStorage("tabBarStyle") private var tabBarStyleRaw: String = MobileTabBarStyle.floating.rawValue
    @AppStorage("workspaceTabsOrder") private var workspaceTabsCSV: String = WorkspaceTabItem.defaultCSV

    private var enabledTabs: [WorkspaceTabItem] {
        WorkspaceTabItem.enabledTabs(from: workspaceTabsCSV)
    }

    private var isBarHidden: Bool {
        env.activeWorkspaceTab == .threads && !env.threadNavigationPath.isEmpty
    }

    private var barStyle: MobileTabBarStyle {
        MobileTabBarStyle(rawValue: tabBarStyleRaw) ?? .floating
    }

    private var accentColor: Color {
        _ = mobileThemeRaw
        return AppAccent.color(for: accentRaw)
    }

    var body: some View {
        @Bindable var bindableEnv = env
        ZStack(alignment: .bottom) {
            Group {
                switch env.activeWorkspaceTab {
                case .threads:
                    ThreadsListView()
                case .pullRequests:
                    PullRequestsView()
                case .issues:
                    IssuesView()
                case .usage:
                    UsageView()
                case .settings:
                    SettingsTabView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !isBarHidden {
                workspaceBottomNavigation
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.30, dampingFraction: 0.86), value: isBarHidden)
        .tint(accentColor)
        .sheet(isPresented: $bindableEnv.showNewThreadSheet) {
            NewThreadView()
                .environment(env)
                .presentationDetents([.large])
        }
    }

    @ViewBuilder
    private var workspaceBottomNavigation: some View {
        if barStyle == .floating {
            HStack(spacing: T3Spacing.md) {
                HStack(spacing: 2) {
                    ForEach(enabledTabs) { tab in
                        floatingTabButton(tab)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                    Capsule(style: .continuous)
                        .fill(T3Color.surfaceElevated.opacity(0.96))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(T3Color.separator, lineWidth: 0.8)
                )
                .shadow(color: .black.opacity(0.20), radius: 14, y: 6)

                if env.activeWorkspaceTab == .threads {
                    Button {
                        env.showNewThreadSheet = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 52, height: 52)
                            .background(Circle().fill(accentColor))
                            .shadow(color: accentColor.opacity(0.38), radius: 10, y: 4)
                    }
                    .buttonStyle(.plain)
                    .disabled(env.connectionStatus != .connected)
                    .opacity(env.connectionStatus == .connected ? 1 : 0.5)
                    .accessibilityLabel("新建会话")
                }
            }
            .padding(.horizontal, T3Spacing.lg)
            .padding(.bottom, 6)
        } else {
            VStack(spacing: 0) {
                Rectangle()
                    .fill(T3Color.separator)
                    .frame(height: 0.5)
                HStack(spacing: 0) {
                    ForEach(enabledTabs) { tab in
                        dockedTabButton(tab)
                    }
                }
                .padding(.horizontal, T3Spacing.sm)
                .padding(.top, 8)
                .padding(.bottom, 4)
                .background(T3Color.surfaceElevated)
            }
        }
    }

    private func floatingTabButton(_ tab: WorkspaceTabItem) -> some View {
        let isSelected = env.activeWorkspaceTab == tab
        let runningCount = tab == .threads ? env.threadList.shelfThreads(.working).count : 0
        return Button {
            withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                env.activeWorkspaceTab = tab
            }
        } label: {
            VStack(spacing: 3) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: isSelected ? tab.activeSystemImage : tab.systemImage)
                        .font(.system(size: 16, weight: isSelected ? .semibold : .regular))
                    if runningCount > 0 {
                        Circle()
                            .fill(T3Color.warning)
                            .frame(width: 7, height: 7)
                            .offset(x: 5, y: -2)
                    }
                }
                Text(tab.label)
                    .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? accentColor : T3Color.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, 6)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelected ? accentColor.opacity(0.14) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func dockedTabButton(_ tab: WorkspaceTabItem) -> some View {
        let isSelected = env.activeWorkspaceTab == tab
        return Button {
            env.activeWorkspaceTab = tab
        } label: {
            VStack(spacing: 4) {
                Image(systemName: isSelected ? tab.activeSystemImage : tab.systemImage)
                    .font(.system(size: 18, weight: isSelected ? .semibold : .regular))
                Text(tab.label)
                    .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
            }
            .foregroundStyle(isSelected ? accentColor : T3Color.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct SettingsTabView: View {
    var body: some View {
        SettingsView(isModal: false)
    }
}
