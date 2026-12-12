import UIKit

// LocalDevVPN handles localdevvpn://enable|disable?scheme=X by starting or
// stopping its tunnel and reopening X:// afterwards, which lets this app
// resume without user steps. Its Shortcuts intents are user-triggered only;
// URL schemes are the supported cross-app interface.
enum LoopbackVPNLink {
    static let providerScheme = "localdevvpn"
    static let callbackScheme = "fakelocation"
    private static let appStoreLink = URL(string: "https://apps.apple.com/app/id6755608044")!

    static var isProviderInstalled: Bool {
        guard let url = URL(string: "\(providerScheme)://enable") else { return false }
        return UIApplication.shared.canOpenURL(url)
    }

    @MainActor
    static func enable() async -> Bool {
        guard let url = URL(string: "\(providerScheme)://enable?scheme=\(callbackScheme)") else { return false }
        return await UIApplication.shared.open(url)
    }

    @MainActor
    static func disable() async -> Bool {
        guard let url = URL(string: "\(providerScheme)://disable?scheme=\(callbackScheme)") else { return false }
        return await UIApplication.shared.open(url)
    }

    @MainActor
    static func openAppStore() async {
        _ = await UIApplication.shared.open(appStoreLink)
    }
}
