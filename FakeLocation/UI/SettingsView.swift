import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: AppModel
    @ObservedObject var pairing: PairingService
    @State private var importing = false
    @State private var confirmForget = false
    @State private var importError: String?
    @State private var isCheckingUpdate = false
    @State private var pendingUpdate: AppUpdateInfo?
    @State private var showUpdateAvailable = false
    @State private var updateNotice: String?
    @State private var showUpdateNotice = false
    @State private var safariUpdateURL: URL?
    @State private var installedSideloaders: [SideloaderApp] = []
    @State private var showSideloaderChooser = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("回环方式", value: "本地回环")
                    if !LocalLoopback.hasUsableInterface {
                        Label("未连接 Wi-Fi 或热点", systemImage: "wifi.slash")
                            .font(.caption)
                            .foregroundStyle(Theme.danger)
                    }
                } header: {
                    Text("回环方式")
                } footer: {
                    Text("Wi-Fi/热点直连，不占 VPN。")
                }

                Section {
                    Button {
                        Task { _ = await HotspotSwitch.install() }
                    } label: {
                        Label("添加热点快捷指令", systemImage: "personalhotspot")
                    }
                    Toggle("传送时自动开启热点", isOn: Binding(
                        get: { HotspotSwitch.autoEnabled },
                        set: { HotspotSwitch.autoEnabled = $0 }
                    ))
                } header: {
                    Text("自动热点")
                } footer: {
                    Text("先添加快捷指令；无回环通道时自动开启，恢复位置后关闭。")
                }

                Section {
                    if let feedback = model.checkFeedback {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: model.checkFeedbackOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(model.checkFeedbackOK ? Theme.success : Theme.danger)
                            Text(feedback)
                                .font(.caption)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    tunnelRow
                    backgroundRow
                } header: {
                    Text("连接状态")
                } footer: {
                    Text("本机直连不占用 VPN。")
                }

                Section {
                    pairingContent
                } header: {
                    Text("设备配对")
                } footer: {
                    if pairing.isBusy {
                        Text(pairing.status)
                    } else if pairing.hasPairing && pairing.pairingKind.hasLockdown {
                        Text("经典配对已就绪，免 VPN 直连。")
                    } else if pairing.hasPairing {
                        Text("导入经典配对以启用直连。")
                    } else {
                        Text(pairing.status)
                    }
                }

                Section {
                    VStack(alignment: .leading, spacing: 9) {
                        step(1, "连接 Wi-Fi 或热点。")
                        step(2, "在设备配对完成经典配对。")
                        step(3, "地图选点后传送到此处。")
                        step(4, "DDI 提示用 StikDebug/Xcode。")
                        step(5, "恢复后无需关 Wi-Fi。")
                    }
                    .padding(.vertical, 2)
                } header: {
                    Text("使用步骤")
                }

                if !model.lastDiagnostic.isEmpty {
                    Section("诊断") {
                        Text(model.lastDiagnostic)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                }

                Section {
                    LabeledContent("版本", value: appVersion)
                    Button {
                        Task { await checkForUpdate() }
                    } label: {
                        HStack {
                            Label("检查更新", systemImage: "arrow.triangle.2.circlepath")
                            Spacer()
                            if isCheckingUpdate {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(isCheckingUpdate)
                    LabeledContent("地图", value: "Apple MapKit")
                    LabeledContent("定位协议", value: "Aurora Location / idevice (MIT)")
                    Text("不收集数据，不包含授权、订阅或广告。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("关于")
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $importing) {
                DocumentPicker { url in
                    importing = false
                    do {
                        try pairing.importFile(url)
                    } catch {
                        importError = error.localizedDescription
                    }
                } onCancel: {
                    importing = false
                }
            }
            .alert("导入失败", isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(importError ?? "")
            }
            .confirmationDialog("删除配对文件？", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("删除配对", role: .destructive) { pairing.forget() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("删除后需要重新配对才能继续使用。")
            }
            .alert("发现新版本", isPresented: $showUpdateAvailable) {
                Button("立即更新") { startInstallingPendingUpdate() }
                Button("取消", role: .cancel) { pendingUpdate = nil }
            } message: {
                if let update = pendingUpdate {
                    Text("新版本 \(update.version) (\(update.build))\n\(update.notes)")
                }
            }
            .alert("检查更新", isPresented: $showUpdateNotice) {
                if let url = safariUpdateURL {
                    Button("用 Safari 打开") {
                        let target = url
                        safariUpdateURL = nil
                        UIApplication.shared.open(target)
                    }
                }
                Button("好", role: .cancel) { safariUpdateURL = nil }
            } message: {
                Text(updateNotice ?? "")
            }
            .confirmationDialog("选择侧载软件安装更新", isPresented: $showSideloaderChooser, titleVisibility: .visible) {
                ForEach(installedSideloaders) { app in
                    Button(app.name) { openInstaller(app) }
                }
                Button("取消", role: .cancel) { installedSideloaders = [] }
            } message: {
                Text("检测到多个侧载软件，请选择用于安装更新。")
            }
        }
    }

    private var tunnelRow: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(tunnelColor)
                .frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.tunnelTitle)
                if !model.lastProbeDetail.isEmpty {
                    Text(model.lastProbeDetail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Button("检测") {
                Task { await model.checkTunnel() }
            }
            .buttonStyle(.borderless)
            .disabled(model.tunnelState == .checking)
        }
    }

    private var backgroundRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Image(systemName: model.monitor.canRunInBackground ? "location.fill" : "location.slash")
                    .foregroundStyle(model.monitor.canRunInBackground ? Theme.success : .secondary)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text("后台保持")
                    Text("后台模拟需「始终」定位权限")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(model.backgroundDescription)
                    .foregroundStyle(.secondary)
            }
            if model.monitor.authorization != .authorizedAlways {
                Button("打开系统设置") { openSystemSettings() }
                    .buttonStyle(.borderless)
                    .font(.subheadline)
            }
        }
    }

    @ViewBuilder
    private var pairingContent: some View {
        if pairing.isBusy {
            if let pin = pairing.pin {
                VStack(spacing: 8) {
                    Text(pin)
                        .font(.system(size: 38, weight: .bold, design: .monospaced))
                        .tracking(10)
                    Text("在系统配对页输入上面的 6 位数字")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            } else {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(pairing.status)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Button("取消配对", role: .destructive) { pairing.cancel() }
        } else if pairing.hasPairing {
            Label(pairing.pairingKind.summary,
                  systemImage: pairing.pairingKind.hasLockdown
                    ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(pairing.pairingKind.hasLockdown ? Theme.success : Theme.warning)
            if !pairing.pairingKind.hasLockdown {
                Text("仅 RPPairing；可从通广铁或 SideStore 获取经典配对。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if pairing.gtgoInstalled {
                    Button { pairing.requestGTGoPairing() } label: {
                        Label("从通广铁获取经典配对", systemImage: "arrow.down.doc")
                    }
                }
                Button { pairing.requestSideStorePairing() } label: {
                    Label("从 SideStore 获取", systemImage: "arrow.down.doc")
                }
            }
            Button { importing = true } label: {
                Label("导入/替换配对文件…", systemImage: "doc.badge.plus")
            }
            if pairing.hasBackup {
                Button {
                    pairing.restoreBackup()
                } label: {
                    Label("还原上次配对备份", systemImage: "arrow.uturn.backward")
                }
            }
            Button("删除并重新配对", role: .destructive) { confirmForget = true }
                .disabled(model.isSimulating)
        } else {
            Button { pairing.startAutomatic() } label: {
                Label("自动配对", systemImage: "sparkles")
            }
            Button { importing = true } label: {
                Label("导入配对文件…", systemImage: "doc.badge.plus")
            }
            if pairing.hasBackup {
                Button {
                    pairing.restoreBackup()
                } label: {
                    Label("还原上次配对备份", systemImage: "arrow.uturn.backward")
                }
            }
            Button { pairing.startClassicPairing() } label: {
                Label("本机配对（需系统信任）", systemImage: "person.badge.key")
            }
            Text("直连需经典配对；iOS 27 本机配对仅生成 RPPairing。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func step(_ index: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Text("\(index)")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Theme.accent, in: Circle())
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(version) (\(build))"
    }

    private func checkForUpdate() async {
        isCheckingUpdate = true
        defer { isCheckingUpdate = false }
        do {
            if let update = try await UpdateChecker.fetchLatestUpdate() {
                pendingUpdate = update
                showUpdateAvailable = true
            } else {
                updateNotice = "当前已是最新版本 \(appVersion)。"
                safariUpdateURL = nil
                showUpdateNotice = true
            }
        } catch {
            updateNotice = (error as? LocalizedError)?.errorDescription ?? "检查更新失败：\(error.localizedDescription)"
            safariUpdateURL = nil
            showUpdateNotice = true
        }
    }

    private func startInstallingPendingUpdate() {
        guard let update = pendingUpdate else { return }
        let installed = SideloaderApp.installed()
        if installed.isEmpty {
            updateNotice = "未检测到已安装的侧载软件（AltStore / SideStore / Feather / LiveContainer / 通广铁 / TrollStore）。可用 Safari 打开下载链接手动安装。"
            safariUpdateURL = update.downloadURL
            showUpdateNotice = true
            pendingUpdate = nil
        } else if installed.count == 1 {
            openInstaller(installed[0])
        } else {
            installedSideloaders = installed
            showSideloaderChooser = true
        }
    }

    private func openInstaller(_ app: SideloaderApp) {
        guard let update = pendingUpdate else { return }
        guard let url = app.installURL(for: update.downloadURL) else {
            updateNotice = "无法生成 \(app.name) 安装链接。"
            safariUpdateURL = nil
            showUpdateNotice = true
            return
        }
        installedSideloaders = []
        UIApplication.shared.open(url) { opened in
            guard !opened else { return }
            DispatchQueue.main.async {
                updateNotice = "无法打开 \(app.name)，请确认已安装后重试。"
                safariUpdateURL = nil
                showUpdateNotice = true
            }
        }
    }

    private var tunnelColor: Color {
        switch model.tunnelState {
        case .online: return Theme.success
        case .checking: return Theme.warning
        case .offline: return Theme.danger
        case .unknown: return .secondary
        }
    }

    private func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
