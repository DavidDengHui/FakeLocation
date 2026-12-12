import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: AppModel
    @ObservedObject var pairing: PairingService
    @State private var importing = false
    @State private var confirmForget = false
    @State private var importError: String?
    @AppStorage(CellularDataSwitch.modeKey) private var cellularMode = "auto"

    var body: some View {
        NavigationStack {
            List {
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
                    if NetworkStatus.isCellularOnlyWithData && model.tunnelState != .online {
                        Label("蜂窝数据挡住了隧道路由：关闭蜂窝数据（保持 LocalDevVPN 连接）后重试，传送成功后可再开回蜂窝数据。",
                              systemImage: "antenna.radiowaves.left.and.right.slash")
                            .font(.caption)
                            .foregroundStyle(Theme.warning)
                    }
                    Button { model.connectLoopbackVPN() } label: {
                        Label("一键连接 LocalDevVPN", systemImage: "arrow.triangle.2.circlepath.circle")
                    }
                    .disabled(model.isLinkingVPN || model.isBusy)
                    Button { model.openLocalDevVPNStore() } label: {
                        Label("安装 / 更新 LocalDevVPN（App Store）", systemImage: "arrow.down.circle")
                    }
                    backgroundRow
                } header: {
                    Text("连接状态")
                } footer: {
                    Text("FakeLocation 不包含 VPN 扩展。开发者服务只接受经回环 VPN 隧道（10.7.0.1:49152）换源后发起的配对；本机回环/网卡直连会在 pair-verify 被复位，因此隧道是唯一通道。“检测”会完成完整握手并给出结果横幅与逐地址诊断。蜂窝下 iOS 会覆盖隧道路由（/32 与 /24 均实测无效，上游已知限制），故蜂窝暂不可用，请改用 Wi-Fi。全部不可达时才自动启用 LocalDevVPN，恢复真实定位后自动断开。")
                }

                Section {
                    Picker("数据开关方式", selection: $cellularMode) {
                        Text("快捷指令自动").tag("auto")
                        Text("手动开关").tag("manual")
                    }
                    .pickerStyle(.segmented)
                    Button {
                        Task { _ = await CellularDataSwitch.installShortcut() }
                    } label: {
                        Label("一键添加快捷指令（\(CellularDataSwitch.shortcutName)）", systemImage: "square.and.arrow.down")
                    }
                    if let url = CellularDataSwitch.bundledShortcutURL {
                        ShareLink(item: url) {
                            Label("通过分享安装（备用）", systemImage: "square.and.arrow.up")
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("定位轮询间隔")
                            Spacer()
                            Text("\(Int(model.cellularCycleSeconds)) 秒")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $model.cellularCycleSeconds, in: 10...120, step: 5)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("线路发送间隔")
                            Spacer()
                            Text("\(Int(model.routeTransmitSeconds)) 秒")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $model.routeTransmitSeconds, in: 5...60, step: 5)
                    }
                } header: {
                    Text("蜂窝数据模拟")
                } footer: {
                    Text("iOS 未开放开关蜂窝数据的 API。默认自动模式调用内置并已签名的快捷指令 \(CellularDataSwitch.shortcutName)（一个指令按输入 off/on 开关数据），调用后自动跳回；未安装时点上面按钮一键添加。手动模式则由 App 提示你在控制中心开关，并检测状态变化后自动继续。轮询间隔为定点模拟的重发周期；线路发送间隔为路线模拟的位置下发周期。Wi-Fi 下不需要快捷指令。")
                }

                Section {
                    pairingContent
                } header: {
                    Text("设备配对")
                } footer: {
                    Text(pairing.hasPairing && model.isSimulating
                         ? "模拟中不能删除配对。请先恢复真实定位。"
                         : pairing.status)
                }

                Section {
                    VStack(alignment: .leading, spacing: 9) {
                        step(1, "从 App Store 安装 LocalDevVPN（免费），并允许其添加 VPN 配置。")
                        step(2, "完成设备配对，或导入 RPPairing 配对文件。")
                        step(3, "在地图上选点，点“传送到此处”，App 会自动启用调试组件。")
                        step(4, "首次使用若提示 DDI：用 StikDebug 挂载开发者镜像，或用 Xcode 连接设备一次。")
                        step(5, "点“恢复”还原真实定位后会自动断开 VPN；切换 App 继续模拟需“始终”定位权限。")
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
                        Task { await model.checkTunnel() }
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
                    Text("切换 App 后继续模拟需要“始终”定位权限")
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
                    Text("在系统验证码提示中输入上面的 6 位数字")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            Text(pairing.status)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("取消配对", role: .destructive) { pairing.cancel() }
        } else if pairing.hasPairing {
            Label("已保存配对文件", systemImage: "checkmark.seal.fill")
                .foregroundStyle(.green)
            Button { importing = true } label: {
                Label("导入其他配对文件…", systemImage: "doc.badge.plus")
            }
            Button("删除并重新配对", role: .destructive) { confirmForget = true }
                .disabled(model.isSimulating)
        } else {
            Button { pairing.start() } label: {
                Label("开始本机配对（iOS 27+）", systemImage: "pin.badge.checkmark")
            }
            Button { importing = true } label: {
                Label("导入 RPPairing 文件…", systemImage: "doc.badge.plus")
            }
            Text("本机配对：保持 Wi-Fi 与回环 VPN 连接，然后打开 设置 > 隐私与安全性 > 开发者模式 > 与主机配对，选择 FakeLocation。iOS 26 请导入由电脑生成的 RPPairing 文件。")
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