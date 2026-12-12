import Combine
import Foundation
import UIKit

enum TunnelState: Equatable {
    case unknown
    case checking
    case online
    case offline
}

@MainActor
final class AppModel: ObservableObject {
    @Published var selected: Coordinate
    @Published var selectedName: String
    @Published private(set) var favorites: [Place]
    @Published private(set) var isSimulating = false
    @Published private(set) var appliedCoordinate: Coordinate?
    @Published private(set) var isBusy = false
    @Published var showSettings = false
    @Published private(set) var tunnelState: TunnelState = .unknown
    @Published private(set) var isLinkingVPN = false
    @Published private(set) var activityText: String?
    @Published var showVPNInstallPrompt = false
    @Published var joystickVector: CGSize = .zero {
        didSet { updateJoystickLoop() }
    }
    @Published var joystickSpeed: Double = UserDefaults.standard.double(forKey: "fakeLocation.joystickSpeed") > 0
        ? UserDefaults.standard.double(forKey: "fakeLocation.joystickSpeed") : 0.2 {
        didSet { UserDefaults.standard.set(joystickSpeed, forKey: "fakeLocation.joystickSpeed") }
    }
    @Published private(set) var lastProbeDetail = ""
    @Published private(set) var lastDiagnostic = ""
    @Published var errorMessage: String?

    let pairing = PairingService()
    let monitor = BackgroundKeeper()

    private var keepalive: Task<Void, Never>?
    private var joystickTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()
    private let defaults = UserDefaults.standard

    private enum Keys {
        static let lastCoordinate = "fakeLocation.lastCoordinate"
        static let lastName = "fakeLocation.lastName"
        static let favorites = "fakeLocation.favorites"
    }

    init() {
        selected = Self.storedCoordinate() ?? .beijing
        selectedName = UserDefaults.standard.string(forKey: Keys.lastName) ?? "北京"
        favorites = Self.storedFavorites()

        pairing.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        monitor.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        if !pairing.hasPairing { showSettings = true }
        Task { await checkTunnel() }
    }

    var isFavorite: Bool {
        favorites.contains { $0.coordinate == selected }
    }

    var tunnelTitle: String {
        switch tunnelState {
        case .unknown: return "尚未检测"
        case .checking: return "正在检测…"
        case .online: return "隧道可达"
        case .offline: return "隧道不可达"
        }
    }

    var backgroundDescription: String { monitor.descriptionText }

    func refresh() {
        pairing.refresh()
        guard !isBusy else { return }
        Task { await checkTunnel() }
    }

    func select(_ coordinate: Coordinate, name: String? = nil) {
        guard coordinate.isValid else { return }
        selected = coordinate
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        selectedName = trimmed.isEmpty ? coordinate.label : trimmed
    }

    func toggleFavorite() {
        if let index = favorites.firstIndex(where: { $0.coordinate == selected }) {
            favorites.remove(at: index)
        } else {
            favorites.insert(Place(name: selectedName, coordinate: selected), at: 0)
            if favorites.count > 40 { favorites.removeLast() }
        }
        persistFavorites()
    }

    func removeFavorite(id: UUID) {
        favorites.removeAll { $0.id == id }
        persistFavorites()
    }

    func apply() {
        guard !isBusy, !pairing.isBusy else { return }
        let target = selected
        let name = selectedName
        Task { await apply(target: target, name: name) }
    }

    func restore() {
        guard !isBusy, !pairing.isBusy else { return }
        let wasSimulating = isSimulating
        Task {
            isBusy = true
            errorMessage = nil
            lastDiagnostic = ""
            keepalive?.cancel()
            keepalive = nil
            defer { isBusy = false }
            do {
                try ensurePairing()
                try await LocationEngine.perform(.clear, pairingPath: try PairingStore.fileURL().path)
                isSimulating = false
                appliedCoordinate = nil
                monitor.stop()
                updateJoystickLoop()
                disconnectLocalDevVPN()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch {
                lastDiagnostic = await LocationEngine.lastFailureDetails()
                if wasSimulating {
                    // The device may still be simulating; keep the session flag and retry
                    // the restore instead of silently dropping the UI state.
                    startKeepalive()
                }
                handle(error)
            }
        }
    }

    func connectLoopbackVPN() {
        guard !isLinkingVPN, !isBusy else { return }
        Task { _ = await enableVPNAndWait() }
    }

    func openLocalDevVPNStore() {
        Task { await LoopbackVPNLink.openAppStore() }
    }

    func handleOpenURL(_ url: URL) {
        guard url.scheme == LoopbackVPNLink.callbackScheme else { return }
        Task {
            // Apply and connect flows poll the tunnel themselves while the
            // LocalDevVPN callback lands; only refresh when idle.
            guard !isBusy, !isLinkingVPN else { return }
            let probe = await NetworkStatus.probe()
            lastProbeDetail = probe.detail
            tunnelState = probe.reachable ? .online : .offline
        }
    }

    private func enableVPNAndWait() async -> Bool {
        isLinkingVPN = true
        activityText = "正在启用调试组件…"
        tunnelState = .checking
        lastProbeDetail = "正在唤起 LocalDevVPN 启动调试组件…"
        defer {
            isLinkingVPN = false
            if !isBusy { activityText = nil }
        }
        guard await LoopbackVPNLink.enable() else {
            tunnelState = .offline
            showVPNInstallPrompt = true
            return false
        }
        // LocalDevVPN starts the tunnel, then reopens fakelocation:// after
        // about a second. Poll until the loopback port answers.
        for _ in 0..<20 {
            let probe = await NetworkStatus.probe(timeout: 1.5)
            lastProbeDetail = probe.detail
            if probe.reachable {
                tunnelState = .online
                return true
            }
            try? await Task.sleep(for: .milliseconds(700))
        }
        tunnelState = .offline
        errorMessage = FakeLocationError.tunnelUnavailable.localizedDescription
            + "\n请确认已在 LocalDevVPN 中允许 VPN 配置后重新尝试。"
        return false
    }

    private func ensureTunnelReady() async -> Bool {
        if tunnelState != .online {
            let probe = await NetworkStatus.probe()
            lastProbeDetail = probe.detail
            tunnelState = probe.reachable ? .online : .offline
        }
        if tunnelState == .online { return true }
        return await enableVPNAndWait()
    }

    private func disconnectLocalDevVPN() {
        Task {
            lastProbeDetail = "正在断开 LocalDevVPN…"
            guard await LoopbackVPNLink.disable() else { return }
            try? await Task.sleep(for: .seconds(1.2))
            tunnelState = .offline
            lastProbeDetail = "已断开 LocalDevVPN"
        }
    }

    func checkTunnel() async {
        if tunnelState == .checking { return }
        tunnelState = .checking
        let result = await NetworkStatus.probe()
        lastProbeDetail = result.detail
        tunnelState = result.reachable ? .online : .offline
    }

    func testConnection() {
        guard !isBusy, !pairing.isBusy, !isSimulating else { return }
        Task {
            isBusy = true
            errorMessage = nil
            lastDiagnostic = ""
            defer { isBusy = false }
            do {
                try ensurePairing()
                let probe = await NetworkStatus.probe()
                lastProbeDetail = probe.detail
                tunnelState = probe.reachable ? .online : .offline
                guard probe.reachable else { throw FakeLocationError.tunnelUnavailable }
                try await LocationEngine.perform(nil, pairingPath: try PairingStore.fileURL().path)
                lastDiagnostic = "隧道与开发者握手均成功"
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch {
                lastDiagnostic = await LocationEngine.lastFailureDetails()
                handle(error)
            }
        }
    }

    private func apply(target: Coordinate, name: String) async {
        guard target.isValid else {
            errorMessage = FakeLocationError.invalidCoordinate.localizedDescription
            return
        }
        isBusy = true
        errorMessage = nil
        lastDiagnostic = ""
        keepalive?.cancel()
        keepalive = nil
        defer {
            isBusy = false
            activityText = nil
        }
        do {
            try ensurePairing()
            guard await ensureTunnelReady() else { return }
            activityText = "正在传送位置…"
            try await LocationEngine.perform(.set(target), pairingPath: try PairingStore.fileURL().path)
            activityText = nil
            appliedCoordinate = target
            isSimulating = true
            monitor.start()
            updateJoystickLoop()
            remember(target: target, name: name)
            startKeepalive()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            lastDiagnostic = await LocationEngine.lastFailureDetails()
            await failSession()
            handle(error)
        }
    }

    private func startKeepalive() {
        keepalive?.cancel()
        keepalive = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                guard self.isSimulating, !self.isBusy, let target = self.appliedCoordinate else { continue }
                do {
                    try await LocationEngine.perform(.set(target),
                                                    pairingPath: try PairingStore.fileURL().path)
                    failures = 0
                } catch {
                    failures += 1
                    if failures >= 3 {
                        self.lastDiagnostic = await LocationEngine.lastFailureDetails()
                        await self.failSession()
                        self.errorMessage = "定位会话已中断：\(error.localizedDescription)\n请确认回环 VPN 仍在运行，然后重新传送。"
                        return
                    }
                }
            }
        }
    }

    private func failSession() async {
        keepalive?.cancel()
        keepalive = nil
        isSimulating = false
        appliedCoordinate = nil
        monitor.stop()
        updateJoystickLoop()
        await LocationEngine.disconnect()
    }

    private func updateJoystickLoop() {
        let deflected = hypot(joystickVector.width, joystickVector.height) > 0.08
        guard isSimulating, deflected else {
            joystickTask?.cancel()
            joystickTask = nil
            if let applied = appliedCoordinate {
                remember(target: applied, name: selectedName)
            }
            return
        }
        guard joystickTask == nil else { return }
        joystickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                guard let self else { return }
                let vector = self.joystickVector
                let magnitude = hypot(vector.width, vector.height)
                guard self.isSimulating, magnitude > 0.08 else {
                    self.joystickTask = nil
                    return
                }
                guard !self.isBusy else { continue }
                let step = self.joystickSpeed * 0.4 * min(magnitude, 1)
                await self.nudge(east: vector.width / magnitude * step,
                                 north: -vector.height / magnitude * step)
            }
        }
    }

    private func nudge(east: Double, north: Double) async {
        guard let current = appliedCoordinate else { return }
        let next = Coordinate(
            latitude: current.latitude + north / 111_320,
            longitude: current.longitude + east / (111_320 * cos(current.latitude * .pi / 180))
        )
        guard next.isValid else { return }
        appliedCoordinate = next
        selected = next
        do {
            try await LocationEngine.perform(.set(next), pairingPath: try PairingStore.fileURL().path)
        } catch {
            lastDiagnostic = await LocationEngine.lastFailureDetails()
            await failSession()
            errorMessage = "位置微调中断：\(error.localizedDescription)"
        }
    }

    private func ensurePairing() throws {
        guard pairing.hasPairing else {
            showSettings = true
            throw FakeLocationError.pairingMissing
        }
    }

    private func handle(_ error: Error) {
        if let error = error as? FakeLocationError, error == .pairingMissing {
            showSettings = true
        }
        errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    private func remember(target: Coordinate, name: String) {
        if let data = try? JSONEncoder().encode(target) {
            defaults.set(data, forKey: Keys.lastCoordinate)
        }
        defaults.set(name, forKey: Keys.lastName)
    }

    private func persistFavorites() {
        if let data = try? JSONEncoder().encode(favorites) {
            defaults.set(data, forKey: Keys.favorites)
        }
    }

    private static func storedCoordinate() -> Coordinate? {
        guard let data = UserDefaults.standard.data(forKey: Keys.lastCoordinate),
              let coordinate = try? JSONDecoder().decode(Coordinate.self, from: data),
              coordinate.isValid else { return nil }
        return coordinate
    }

    private static func storedFavorites() -> [Place] {
        guard let data = UserDefaults.standard.data(forKey: Keys.favorites),
              let places = try? JSONDecoder().decode([Place].self, from: data) else { return [] }
        return places.filter { $0.coordinate.isValid }
    }
}