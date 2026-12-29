import SwiftUI

@main
struct NCTSimulatorApp: App {
    @StateObject private var sim = NCTSimulatorViewModel()
    @AppStorage("nc_sim_appearance") private var appearanceRaw: Int = AppAppearance.dark.rawValue
    @Environment(\.scenePhase) private var scenePhase

    private var appearance: AppAppearance {
        AppAppearance(rawValue: appearanceRaw) ?? .dark
    }

    var body: some Scene {
        WindowGroup {
            StandaloneSimulatorView(appearanceRaw: $appearanceRaw)
                .environmentObject(sim)
                .preferredColorScheme(appearance.preferredColorScheme)
                .tint(CockpitTheme.accent)
                .onOpenURL { url in
                    sim.loadTheme(from: url)
                    Haptics.light()
                }
                .onChange(of: scenePhase) { phase in
                    if phase == .active {
                        sim.handleAppDidBecomeActive()
                    }
                    sim.setViewportActive(phase == .active)
                }
#if DEBUG
                .onAppear {
                    sim.applyDebugDemoThemeArgIfPresent()
                }
#endif
        }
    }
}
