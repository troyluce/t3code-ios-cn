import SwiftUI

struct AppRoot: View {
    @Environment(AppEnvironment.self) private var env
    @AppStorage("appearance") private var appearanceRaw: String = AppAppearance.system.rawValue
    @AppStorage("mobileThemeId") private var mobileThemeRaw: String = MobileThemeID.t3Code.rawValue

    var body: some View {
        Group {
            switch env.sessionState {
            case .unconfigured:
                ConnectionSetupView()
            case .configured:
                MainTabView()
            }
        }
        .id(mobileThemeRaw)
        .dynamicTypeSize(.small ... .large)
        .preferredColorScheme((AppAppearance(rawValue: appearanceRaw) ?? .system).colorScheme)
        .task {
            await env.resumeIfConfigured()
        }
    }
}
