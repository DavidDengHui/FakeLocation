import SwiftUI

@main
struct FakeLocationApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            MapScreen()
                .environmentObject(model)
                .tint(Theme.accent)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { model.refresh() }
                }
                .onOpenURL { url in model.handleOpenURL(url) }
        }
    }
}