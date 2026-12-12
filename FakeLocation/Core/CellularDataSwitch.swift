import UIKit

// iOS exposes no API for toggling cellular data. Full automation therefore runs
// two user-created Shortcuts ("Set Cellular Data" off/on) via x-callback-url so
// control returns to this app; without them the flow guides manual toggles and
// detects the change through NWPathMonitor.
enum CellularDataSwitch {
    static let automationKey = "fakeLocation.cellularAutomation"
    static let offNameKey = "fakeLocation.cellularOffShortcut"
    static let onNameKey = "fakeLocation.cellularOnShortcut"

    static var automationEnabled: Bool {
        UserDefaults.standard.bool(forKey: automationKey)
    }

    static var offName: String {
        UserDefaults.standard.string(forKey: offNameKey) ?? "FakeLocationDataOff"
    }

    static var onName: String {
        UserDefaults.standard.string(forKey: onNameKey) ?? "FakeLocationDataOn"
    }

    @MainActor
    static func run(turnOn: Bool) async -> Bool {
        guard automationEnabled else { return false }
        let name = turnOn ? onName : offName
        guard !name.isEmpty,
              let encodedName = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let encodedSuccess = "fakelocation://cellular".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "shortcuts://x-callback-url/run-shortcut?name=\(encodedName)&x-success=\(encodedSuccess)&x-cancel=\(encodedSuccess)&x-error=\(encodedSuccess)")
        else { return false }
        return await UIApplication.shared.open(url)
    }
}
