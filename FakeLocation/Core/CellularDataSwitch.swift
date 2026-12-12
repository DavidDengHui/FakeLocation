import UIKit

// iOS exposes no API for toggling cellular data. One bundled, Apple-signed
// shortcut ("Set Cellular Data" driven by its text input off/on) provides full
// automation via x-callback-url; without it the flow guides manual toggles and
// detects the change through NWPathMonitor.
enum CellularDataSwitch {
    static let modeKey = "fakeLocation.cellularMode"
    static let onboardedKey = "fakeLocation.cellularOnboarded"
    static let shortcutName = "FakeLocationCellular"

    static var automationEnabled: Bool {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: modeKey) != nil else { return true }
        return defaults.string(forKey: modeKey) != "manual"
    }

    static var bundledShortcutURL: URL? {
        Bundle.main.url(forResource: "CellularData", withExtension: "shortcut")
    }

    // Inside LiveContainer the guest scheme is not registered system-wide, so
    // the return trip must ride the host's livecontainer-launch deep link.
    private static var successURL: String {
        LoopbackVPNLink.isLiveContainer ? LoopbackVPNLink.callbackSchemeValue : "fakelocation://cellular"
    }

    @MainActor
    static func run(turnOn: Bool) async -> Bool {
        guard automationEnabled else { return false }
        let input = turnOn ? "on" : "off"
        guard let encodedSuccess = successURL.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "shortcuts://x-callback-url/run-shortcut?name=\(shortcutName)&input=\(input)&x-success=\(encodedSuccess)&x-cancel=\(encodedSuccess)&x-error=\(encodedSuccess)")
        else { return false }
        return await UIApplication.shared.open(url)
    }

    @MainActor
    static func installShortcut() async -> Bool {
        guard let url = bundledShortcutURL else { return false }
        return await UIApplication.shared.open(url)
    }
}
