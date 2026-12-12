import UIKit

// LocalDevVPN handles localdevvpn://enable?scheme=X by starting its tunnel and
// reopening X:// afterwards, which lets this app resume without user steps.
enum LoopbackVPNLink {
    static let providerScheme = "localdevvpn"
    static let callbackScheme = "fakelocation"

    static var isProviderInstalled: Bool {
        guard let url = URL(string: "\(providerScheme)://enable") else { return false }
        return UIApplication.shared.canOpenURL(url)
    }

    @MainActor
    static func enable() async -> Bool {
        guard let url = URL(string: "\(providerScheme)://enable?scheme=\(callbackScheme)") else { return false }
        return await UIApplication.shared.open(url)
    }
}
