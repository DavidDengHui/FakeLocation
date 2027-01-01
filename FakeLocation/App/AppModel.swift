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
    @Published private(set) var isPreparingLoopback = false
    @Published private(set) var activityText: String?
    @Published var joystickVector: CGSize = .zero {
        didSet { updateJoystickLoop() }
    }
    @Published var joystickSpeed: Double = UserDefaults.standard.double(forKey: "fakeLocation.joystickSpeed") > 0
        ? UserDefaults.standard.double(forKey: "fakeLocation.joystickSpeed") : 0.2 {
        didSet { UserDefaults.standard.set(joystickSpeed, forKey: "fakeLocation.joystickSpeed") }
    }
    @Published private(set) var lastProbeDetail = ""
    @Published private(set) var lastDiagnostic = ""
    @Published private(set) var checkFeedback: String?
    @Published private(set) var checkFeedbackOK = false
    private var checkFeedbackTask: Task<Void, Never>?
    @Published private(set) var activeRoute: PlannedRoute?
    @Published private(set) var isNavigating = false
    @Published private(set) var isNavigationPaused = false
    @Published private(set) var navigationTraveled: Double = 0
    @Published private(set) var navigationSpeed: Double = 0
    @Published var navigationBaseSpeed: Double = TravelMode.walking.baseSpeed
    @Published private(set) var cellularFlow = false
    @Published private(set) var cellularPrompt: String?
    @Published private(set) var cellularPromptOff = false
    @Published var cellularCycleSeconds: Double = UserDefaults.standard.double(forKey: "fakeLocation.cellularCycle") > 0
        ? UserDefaults.standard.double(forKey: "fakeLocation.cellularCycle") : 30 {
        didSet { UserDefaults.standard.set(cellularCycleSeconds, forKey: "fakeLocation.cellularCycle") }
    }
    @Published var routeTransmitSeconds: Double = UserDefaults.standard.double(forKey: "fakeLocation.routeTransmit") > 0
        ? UserDefaults.standard.double(forKey: "fakeLocation.routeTransmit") : 10 {
        didSet { UserDefaults.standard.set(routeTransmitSeconds, forKey: "fakeLocation.routeTransmit") }
    }
    @Published var errorMessage: String?
    @Published var showCellularSetup = false

    let pairing = PairingService()
    let monitor = BackgroundKeeper()

    private var keepalive: Task<Void, Never>?
    private var joystickTask: Task<Void, Never>?
    private var navigationTask: Task<Void, Never>?
    private var navigationTransmitTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()
    private let defaults = UserDefaults.standard
    private var hotspotFlow = false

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
    }

    var isFavorite: Bool {
        favorites.contains { $0.coordinate == selected }
    }

    var tunnelTitle: String {
        switch tunnelState {
        case .unknown: return "尚未检测"
        case .checking: return "正在检测…"
        case .online: return "开发者服务可达"
        case .offline: return "开发者服务不可达"
        }
    }

    var backgroundDescription: String { monitor.descriptionText }

    var cellularManual: Bool { !CellularDataSwitch.automationEnabled }

    var navigationRemaining: Double {
        max(0, (activeRoute?.distance ?? 0) - navigationTraveled)
    }

    var navigationProgress: Double {
        guard let route = activeRoute, route.distance > 0 else { return 0 }
        return min(max(navigationTraveled / route.distance, 0), 1)
    }

    func refresh() {
        pairing.refresh()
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
        Task { _ = await apply(target: target, name: name) }
    }

    func restore() {
        guard !isBusy, !pairing.isBusy else { return }
        let wasSimulating = isSimulating
        Task {
            isBusy = true
            errorMessage = nil
            lastDiagnostic = ""
            cancelNavigation()
            keepalive?.cancel()
            keepalive = nil
            defer {
                isBusy = false
                activityText = nil
            }
            do {
                try ensurePairing()
                if cellularFlow && cellularManual {
                    guard await prepareCellularLink() else {
                        throw FakeLocationError.clearSimulationFailed
                    }
                } else if cellularFlow {
                    guard await switchCellularData(off: false) else {
                        throw FakeLocationError.clearSimulationFailed
                    }
                    let pre = await NetworkStatus.probe(timeout: 2)
                    if !pre.reachable {
                        guard await ensureLoopbackReady(force: true) else {
                            throw FakeLocationError.tunnelUnavailable
                        }
                    }
                    guard await switchCellularData(off: true) else {
                        throw FakeLocationError.clearSimulationFailed
                    }
                }
                try await LocationEngine.perform(.clear, pairingPath: try PairingStore.fileURL().path)
                isSimulating = false
                appliedCoordinate = nil
                monitor.stop()
                updateJoystickLoop()
                let wasManualCellular = cellularFlow && cellularManual
                let wasAutoCellular = cellularFlow && !cellularManual
                if wasAutoCellular {
                    disconnectLoopbackSession()
                    _ = await switchCellularData(off: false)
                }
                cellularFlow = false
                cellularPrompt = nil
                if wasManualCellular {
                    finishManualCellularSession()
                } else if !wasAutoCellular {
                    disconnectLoopbackSession()
                }
                await closeHotspotAfterSession(always: true)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch {
                lastDiagnostic = await LocationEngine.lastFailureDetails()
                let cellular = cellularFlow
                if cellular { await recoverCellularState() }
                if wasSimulating && !cellular {
                    // The device may still be simulating; keep the session flag and retry
                    // the restore instead of silently dropping the UI state.
                    startKeepalive()
                }
                handle(error)
                if cellular {
                    errorMessage = "已中断并恢复数据与连接。"
                }
            }
        }
    }

    func checkLoopback() {
        guard !isPreparingLoopback, !isBusy else { return }
        Task { _ = await prepareLoopbackAndWait() }
    }

    func handleOpenURL(_ url: URL) {
        guard url.scheme?.lowercased() == "blink" else { return }
        let action = (url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
        if action == "pairingfile" {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ names: [String]) -> String? {
                for name in names {
                    if let found = items.first(where: { $0.name.lowercased() == name })?.value, !found.isEmpty {
                        return found
                    }
                }
                return nil
            }
            if let raw = value(["data", "pairing"]) {
                if let data = Self.decodePairingBase64Flexible(raw) {
                    let type = value(["type", "kind"])
                    let filename = value(["filename", "file", "name"])
                    _ = pairing.acceptExportedPairing(data: data, type: type, filename: filename)
                } else {
                    pairing.notePairingLinkError("配对数据解码失败，请重试。")
                }
            } else if let error = value(["message", "error-message", "error_message", "error"]) {
                pairing.notePairingLinkError(error == "pairing_export_failed" ? "通广铁导出配对失败，请检查是否已有可导出的配对。" : error)
            } else {
                pairing.notePairingLinkError("配对回调参数无效，请重试。")
            }
            showSettings = true
        }
    }

    nonisolated static func decodePairingBase64Flexible(_ text: String) -> Data? {
        // 标准 base64 与 URL-safe 变体、空白与缺失 padding 都兼容。
        var cleaned = text.removingPercentEncoding ?? text
        cleaned = cleaned.replacingOccurrences(of: " ", with: "+")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            .filter { !$0.isWhitespace }
        guard !cleaned.isEmpty else { return nil }
        let remainder = cleaned.count % 4
        if remainder != 0 { cleaned += String(repeating: "=", count: 4 - remainder) }
        return Data(base64Encoded: cleaned)
    }

    private var loopbackUnavailableMessage: String {
        LocalLoopback.hasUsableInterface
            ? "本地回环不可用，请重试。"
            : "请连接 Wi-Fi 或开启热点。"
    }

    private func prepareLoopbackAndWait() async -> Bool {
        isPreparingLoopback = true
        activityText = "正在检测回环…"
        tunnelState = .checking
        lastProbeDetail = ""
        defer {
            isPreparingLoopback = false
            if !isBusy { activityText = nil }
        }
        let probe = await NetworkStatus.probe(timeout: 2.5)
        lastProbeDetail = probe.detail
        if probe.reachable {
            tunnelState = .online
            return true
        }
        tunnelState = .offline
        errorMessage = loopbackUnavailableMessage
        return false
    }

    // MARK: - Legacy cellular helpers (工作流已停用，仅保留给旧 UI/路径编译)

    private func switchCellularData(off: Bool) async -> Bool {
        let satisfied: () -> Bool = off
            ? { !NetworkStatus.cellularDataOn }
            : { NetworkStatus.cellularDataOn }
        if await CellularDataSwitch.run(turnOn: !off),
           await NetworkStatus.waitForCondition(timeout: 20, satisfied) {
            cellularPrompt = nil
            return true
        }
        cellularPromptOff = off
        if CellularDataSwitch.automationEnabled {
            cellularPrompt = off
                ? "快捷指令未生效：请在设置添加指令；本轮请手动关闭蜂窝数据"
                : "快捷指令未生效：请手动开回蜂窝数据"
        } else {
            cellularPrompt = off
                ? "请手动关闭蜂窝数据，关闭后自动下发"
                : "请开回蜂窝数据，检测到后自动继续"
        }
        let ok = await NetworkStatus.waitForCondition(timeout: 90, satisfied)
        cellularPrompt = nil
        if !ok {
            errorMessage = off
                ? "未检测到蜂窝数据关闭，已暂停本轮传送。请关闭蜂窝数据后重试。"
                : "位置已下发，但未检测到蜂窝数据开启；请手动开回蜂窝数据。"
            return false
        }
        if off {
            let probe = await NetworkStatus.probe(timeout: 2)
            if !probe.reachable {
                errorMessage = "关闭数据后回环仍不可达：请确认 Wi-Fi 或热点可用后重试。"
                return false
            }
        }
        return true
    }

    private func ensureLoopbackReady(force: Bool = false) async -> Bool {
        if !force && NetworkStatus.hasTunnelInterface { return true }
        isPreparingLoopback = true
        activityText = "正在检测回环…"
        defer {
            isPreparingLoopback = false
            if !isBusy { activityText = nil }
        }
        let probe = await NetworkStatus.probe(timeout: 2.5)
        lastProbeDetail = probe.detail
        if probe.reachable {
            tunnelState = .online
            return true
        }
        tunnelState = .offline
        errorMessage = loopbackUnavailableMessage
        return false
    }

    private func prepareCellularLink() async -> Bool {
        if !NetworkStatus.cellularDataOn {
            let probe = await NetworkStatus.probe(timeout: 2)
            if probe.reachable { return true }
        }
        if NetworkStatus.cellularDataOn {
            if !NetworkStatus.hasTunnelInterface {
                guard await ensureLoopbackReady(force: true) else { return false }
            }
            guard await switchCellularData(off: true) else { return false }
            return await verifyCellularLink()
        }
        guard await switchCellularData(off: false) else { return false }
        guard await ensureLoopbackReady(force: true) else { return false }
        guard await switchCellularData(off: true) else { return false }
        return await verifyCellularLink()
    }

    private func verifyCellularLink() async -> Bool {
        let probe = await NetworkStatus.probe(timeout: 3)
        if probe.reachable { return true }
        errorMessage = loopbackUnavailableMessage
        return false
    }

    private func recoverCellularState() async {
        if CellularDataSwitch.automationEnabled {
            _ = await CellularDataSwitch.run(turnOn: true)
        } else {
            cellularPromptOff = false
            cellularPrompt = "请开启蜂窝数据，恢复正常网络"
        }
        let on = await NetworkStatus.waitForCondition(timeout: 60) {
            NetworkStatus.cellularDataOn
        }
        cellularPrompt = nil
        disconnectLoopbackSession()
        if !on {
            cellularPromptOff = false
            cellularPrompt = "请开启蜂窝数据，恢复正常网络"
            Task { [weak self] in
                _ = await NetworkStatus.waitForCondition(timeout: 120) {
                    NetworkStatus.cellularDataOn
                }
                if self?.cellularPrompt == "请开启蜂窝数据，恢复正常网络" {
                    self?.cellularPrompt = nil
                }
            }
        }
    }

    private func finishManualCellularSession() {
        cellularPromptOff = false
        cellularPrompt = "可以开启蜂窝数据了"
        disconnectLoopbackSession()
        Task { [weak self] in
            _ = await NetworkStatus.waitForCondition(timeout: 120) {
                NetworkStatus.cellularDataOn
            }
            if self?.cellularPrompt == "可以开启蜂窝数据了" { self?.cellularPrompt = nil }
        }
    }

    private func startManualRouteTransmitter() {
        navigationTransmitTask?.cancel()
        navigationTransmitTask = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                let interval = self?.routeTransmitSeconds ?? 10
                do { try await Task.sleep(for: .seconds(interval)) } catch { return }
                guard let self, !Task.isCancelled, self.isNavigating,
                      self.cellularFlow, self.cellularManual,
                      !NetworkStatus.cellularDataOn, !self.isBusy,
                      let target = self.appliedCoordinate else { continue }
                do {
                    try await LocationEngine.perform(.set(target),
                                                    pairingPath: try PairingStore.fileURL().path)
                    failures = 0
                } catch {
                    failures += 1
                    if failures >= 3 {
                        self.lastDiagnostic = await LocationEngine.lastFailureDetails()
                        let cellular = self.cellularFlow
                        await self.failSession()
                        if cellular { await self.recoverCellularState() }
                        self.errorMessage = "路线模拟中断：\(error.localizedDescription)"
                        if cellular {
                            self.errorMessage = (self.errorMessage ?? "") + "\n已恢复数据与回环连接。"
                        }
                        return
                    }
                }
            }
        }
    }

    // MARK: - Hotspot fallback

    private func ensureHotspotForTransmit() async -> Bool {
        guard !LocalLoopback.hasUsableInterface else { return true }
        guard HotspotSwitch.autoEnabled, HotspotSwitch.shortcutPrepared else { return true }
        activityText = "正在开启热点…"
        let opened = await HotspotSwitch.run()
        guard opened else {
            activityText = nil
            errorMessage = "无法打开热点快捷指令。"
            return false
        }
        let ready = await NetworkStatus.waitForCondition(timeout: 25) {
            LocalLoopback.hasUsableInterface
        }
        activityText = nil
        if ready {
            hotspotFlow = true
            HotspotSwitch.ownsHotspot = true
            return true
        }
        errorMessage = "开启热点失败，请连接 Wi-Fi 或手动开启热点。"
        return false
    }

    private func closeHotspotAfterSession(always: Bool) async {
        let owned = hotspotFlow || HotspotSwitch.ownsHotspot
        hotspotFlow = false
        HotspotSwitch.ownsHotspot = false
        guard HotspotSwitch.shortcutPrepared,
              (owned || (always && HotspotSwitch.autoEnabled)),
              HotspotSwitch.hasHotspotInterface else { return }
        _ = await HotspotSwitch.run()
    }

    private func ensureTunnelReady() async -> Bool {
        // Never trust a cached .online: re-probe before every teleport so a
        // stale green state cannot hide a broken path.
        let probe = await NetworkStatus.probe()
        lastProbeDetail = probe.detail
        tunnelState = probe.reachable ? .online : .offline
        if tunnelState == .online { return true }
        return await prepareLoopbackAndWait()
    }

    private func disconnectLoopbackSession() {
        Task {
            // 只释放本 App 的 DVT 会话；本地回环接口由系统管理。
            await LocationEngine.disconnect()
            tunnelState = .unknown
            lastProbeDetail = ""
        }
    }

    func checkTunnel() async {
        if tunnelState == .checking { return }
        tunnelState = .checking
        let result = await NetworkStatus.probe()
        lastProbeDetail = result.detail
        guard result.reachable else {
            tunnelState = .offline
            announceCheck("检测失败：\(result.detail)", ok: false)
            return
        }
        if isSimulating {
            tunnelState = .online
            lastProbeDetail = "模拟会话保持中，未重复验证"
            announceCheck("服务可达，会话保持中", ok: true)
            return
        }
        guard pairing.supportsDirectLink else {
            lastDiagnostic = FakeLocationError.classicPairingRequired.localizedDescription
            lastProbeDetail = lastDiagnostic
            tunnelState = .offline
            announceCheck("需要经典配对文件", ok: false)
            return
        }
        do {
            try await LocationEngine.perform(nil, pairingPath: try PairingStore.fileURL().path)
            let host = await LocationEngine.lastConnectedHost() ?? result.host ?? "?"
            lastProbeDetail = "握手成功 via \(host)"
            lastDiagnostic = "隧道与开发者握手均成功"
            tunnelState = .online
            announceCheck("握手成功 via \(host)", ok: true)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            let detail = await LocationEngine.lastFailureDetails()
            lastDiagnostic = detail.isEmpty ? message : detail
            lastProbeDetail = lastDiagnostic
            tunnelState = .offline
            announceCheck("握手失败：\(message)", ok: false)
        }
    }

    private func announceCheck(_ text: String, ok: Bool) {
        checkFeedback = text
        checkFeedbackOK = ok
        checkFeedbackTask?.cancel()
        checkFeedbackTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.checkFeedback = nil
        }
    }

    @discardableResult
    private func apply(target: Coordinate, name: String) async -> Bool {
        guard target.isValid else {
            errorMessage = FakeLocationError.invalidCoordinate.localizedDescription
            return false
        }
        isBusy = true
        errorMessage = nil
        lastDiagnostic = ""
        cancelNavigation()
        keepalive?.cancel()
        keepalive = nil
        defer {
            isBusy = false
            activityText = nil
        }
        do {
            try ensurePairing()
            cellularFlow = false
            guard await ensureHotspotForTransmit() else { return false }
            guard await ensureTunnelReady() else { return false }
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
            return true
        } catch {
            lastDiagnostic = await LocationEngine.lastFailureDetails()
            let cellular = cellularFlow
            await failSession()
            if cellular { await recoverCellularState() }
            handle(error)
            if cellular {
                errorMessage = (errorMessage ?? "") + "\n已恢复数据与回环连接。"
            }
            return false
        }
    }

    func startNavigation(_ route: PlannedRoute) {
        guard !isBusy, !pairing.isBusy, !route.points.isEmpty else { return }
        Task { await beginNavigation(route) }
    }

    func toggleNavigationPause() {
        guard isNavigating else { return }
        isNavigationPaused.toggle()
        if isNavigationPaused { navigationSpeed = 0 }
    }

    func stopNavigation() {
        guard isNavigating else { return }
        cancelNavigation()
        startKeepalive()
    }

    private func beginNavigation(_ route: PlannedRoute) async {
        cancelNavigation()
        isBusy = true
        errorMessage = nil
        lastDiagnostic = ""
        keepalive?.cancel()
        keepalive = nil
        joystickVector = .zero
        defer {
            isBusy = false
            activityText = nil
        }
        do {
            try ensurePairing()
            cellularFlow = false
            let start = route.points[0]
            guard await ensureHotspotForTransmit() else { return }
            guard await ensureTunnelReady() else { return }
            activityText = "正在启动路线模拟…"
            try await LocationEngine.perform(.set(start), pairingPath: try PairingStore.fileURL().path)
            appliedCoordinate = start
            selected = start
            activeRoute = route
            navigationTraveled = 0
            navigationSpeed = 0
            isNavigationPaused = false
            isNavigating = true
            isSimulating = true
            monitor.start()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            runNavigationLoop(route)
        } catch {
            lastDiagnostic = await LocationEngine.lastFailureDetails()
            let cellular = cellularFlow
            await failSession()
            if cellular { await recoverCellularState() }
            handle(error)
            if cellular {
                errorMessage = (errorMessage ?? "") + "\n已恢复数据与回环连接。"
            }
        }
    }

    private func runNavigationLoop(_ route: PlannedRoute) {
        navigationTask?.cancel()
        navigationTask = Task { [weak self] in
            var speed = (self?.navigationBaseSpeed ?? route.mode.baseSpeed) * 0.75
            var failures = 0
            var last = ContinuousClock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(450))
                guard let self, !Task.isCancelled, self.isNavigating else { return }
                let now = ContinuousClock.now
                let elapsed = last.duration(to: now)
                last = now
                let seconds = Double(elapsed.components.seconds)
                    + Double(elapsed.components.attoseconds) / 1e18
                let dt = min(max(seconds, 0.05), 2.0)
                guard !self.isNavigationPaused else {
                    self.navigationSpeed = 0
                    continue
                }
                let mu = self.navigationBaseSpeed
                speed += (mu - speed) * 0.6 * dt + mu * 0.09 * sqrt(dt) * Self.gaussian()
                speed = min(max(speed, mu * 0.55), mu * 1.45)
                self.navigationSpeed = speed
                self.navigationTraveled += min(speed * dt, route.distance - self.navigationTraveled)
                let coordinate = route.coordinate(at: self.navigationTraveled)
                self.appliedCoordinate = coordinate
                self.selected = coordinate
                do {
                    try await LocationEngine.perform(.set(coordinate),
                                                    pairingPath: try PairingStore.fileURL().path)
                    failures = 0
                } catch {
                    failures += 1
                    if failures >= 3 {
                        self.lastDiagnostic = await LocationEngine.lastFailureDetails()
                        self.cancelNavigation()
                        await self.failSession()
                        self.errorMessage = "路线模拟中断：\(error.localizedDescription)\n请检查回环后重新开始。"
                        return
                    }
                }
                if self.navigationTraveled >= route.distance - 0.2 {
                    self.completeNavigation()
                    return
                }
            }
        }
    }

    private func completeNavigation() {
        navigationTask = nil
        isNavigating = false
        isNavigationPaused = false
        navigationSpeed = 0
        navigationTraveled = activeRoute?.distance ?? navigationTraveled
        if let coordinate = appliedCoordinate {
            remember(target: coordinate, name: selectedName)
        }
        activityText = "已到达终点"
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        startKeepalive()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if self?.activityText == "已到达终点" { self?.activityText = nil }
        }
    }

    private func cancelNavigation() {
        navigationTask?.cancel()
        navigationTask = nil
        navigationTransmitTask?.cancel()
        navigationTransmitTask = nil
        isNavigating = false
        isNavigationPaused = false
        navigationSpeed = 0
        navigationTraveled = 0
        activeRoute = nil
    }

    private static nonisolated func gaussian() -> Double {
        let u1 = Double.random(in: 0.0001...1)
        let u2 = Double.random(in: 0...1)
        return sqrt(-2 * log(u1)) * cos(2 * .pi * u2)
    }

    private func startKeepalive() {
        keepalive?.cancel()
        if cellularFlow && cellularManual {
            keepalive = Task { [weak self] in
                var failures = 0
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(self?.cellularCycleSeconds ?? 30)) } catch { return }
                    guard let self, !Task.isCancelled, self.isSimulating, !self.isBusy,
                          !self.isNavigating, !NetworkStatus.cellularDataOn,
                          let target = self.appliedCoordinate else { continue }
                    do {
                        try await LocationEngine.perform(.set(target),
                                                        pairingPath: try PairingStore.fileURL().path)
                        failures = 0
                    } catch {
                        failures += 1
                        if failures >= 3 {
                            self.lastDiagnostic = await LocationEngine.lastFailureDetails()
                            await self.failSession()
                            await self.recoverCellularState()
                            self.errorMessage = "定位会话已中断：\(error.localizedDescription)\n已恢复数据与回环连接。"
                            return
                        }
                    }
                }
            }
            return
        }
        if cellularFlow {
            keepalive = Task { [weak self] in
                var failures = 0
                while !Task.isCancelled {
                    guard let self else { return }
                    let interval = self.isNavigating ? self.routeTransmitSeconds : self.cellularCycleSeconds
                    do { try await Task.sleep(for: .seconds(interval)) } catch { return }
                    guard !Task.isCancelled, self.isSimulating, !self.isBusy,
                          let target = self.appliedCoordinate else { continue }
                    guard await self.switchCellularData(off: true) else {
                        failures += 1
                        if failures >= 3 {
                            let cellular = self.cellularFlow
                            await self.failSession()
                            if cellular { await self.recoverCellularState() }
                            self.errorMessage = "定位会话已中断：请检查网络后重新传送。"
                            return
                        }
                        continue
                    }
                    do {
                        try await LocationEngine.perform(.set(target),
                                                        pairingPath: try PairingStore.fileURL().path)
                        failures = 0
                    } catch {
                        failures += 1
                        if failures >= 3 {
                            self.lastDiagnostic = await LocationEngine.lastFailureDetails()
                            let cellular = self.cellularFlow
                            await self.failSession()
                            if cellular { await self.recoverCellularState() }
                            self.errorMessage = "定位会话已中断：\(error.localizedDescription)\n请关闭蜂窝数据后重新传送。"
                            return
                        }
                    }
                    guard !Task.isCancelled, !self.isBusy else { return }
                    _ = await self.switchCellularData(off: false)
                }
            }
            return
        }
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
                        self.errorMessage = "定位会话已中断：\(error.localizedDescription)\n请检查回环后重新传送。"
                        return
                    }
                }
            }
        }
    }

    private func failSession() async {
        cancelNavigation()
        keepalive?.cancel()
        keepalive = nil
        cellularFlow = false
        cellularPrompt = nil
        cellularPromptOff = false
        isSimulating = false
        appliedCoordinate = nil
        monitor.stop()
        updateJoystickLoop()
        await LocationEngine.disconnect()
        await closeHotspotAfterSession(always: false)
    }

    private func updateJoystickLoop() {
        let deflected = hypot(joystickVector.width, joystickVector.height) > 0.08
        guard isSimulating, !isNavigating, deflected else {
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
        if cellularFlow && NetworkStatus.cellularDataOn { return }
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
        guard pairing.pairingKind.hasLockdown else {
            showSettings = true
            throw FakeLocationError.classicPairingRequired
        }
    }

    private func handle(_ error: Error) {
        if let error = error as? FakeLocationError,
           error == .pairingMissing || error == .classicPairingRequired {
            showSettings = true
        }
        let description = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        errorMessage = lastDiagnostic.isEmpty ? description : description + "\n" + lastDiagnostic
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
