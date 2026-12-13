import SwiftUI
import UIKit

@main
struct FakeLocationApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme

    var body: some Scene {
        WindowGroup {
            MapScreen()
                .environmentObject(model)
                .tint(Theme.accent)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { model.refresh() }
                }
                .onChange(of: colorScheme) { _, scheme in
                    Self.syncIcon(scheme)
                }
                .onAppear { Self.syncIcon(colorScheme) }
                .onOpenURL { url in model.handleOpenURL(url) }
        }
    }

    // Home Screen icons do not follow appearance natively; alternate icons do
    // the switching when the system flips between light and dark.
    private static func syncIcon(_ scheme: ColorScheme) {
        let app = UIApplication.shared
        guard app.supportsAlternateIcons else { return }
        let wanted: String? = scheme == .dark ? "Dark" : nil
        guard app.alternateIconName != wanted else { return }
        app.setAlternateIconName(wanted) { _ in }
    }
}