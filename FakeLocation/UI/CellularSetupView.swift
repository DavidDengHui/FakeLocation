import SwiftUI

struct CellularSetupView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("蜂窝数据开启时，iOS 会覆盖回环隧道路由，导致无法传送。FakeLocation 在蜂窝下会自动循环“关蜂窝数据 → 传送 → 开回蜂窝数据”来保持模拟。")
                    Text("开关蜂窝数据没有公开 API，需要一个快捷指令代为开关。指令已内置并完成 Apple 签名（名称 \(CellularDataSwitch.shortcutName)，按输入 off/on 动作），安装后全程自动；不安装则每次提示你在控制中心手动开关。")
                } header: {
                    Text("为什么需要快捷指令")
                }
                Section {
                    Button {
                        Task {
                            if await CellularDataSwitch.installShortcut() { dismiss() }
                        }
                    } label: {
                        Label("一键安装快捷指令", systemImage: "square.and.arrow.down")
                    }
                    if let url = CellularDataSwitch.bundledShortcutURL {
                        ShareLink(item: url) {
                            Label("通过分享安装（备用）", systemImage: "square.and.arrow.up")
                        }
                    }
                    Button("暂不安装，使用手动模式") {
                        UserDefaults.standard.set("manual", forKey: CellularDataSwitch.modeKey)
                        dismiss()
                    }
                } footer: {
                    Text("点安装后系统跳到“快捷指令”导入页，点“添加快捷指令”即可（仅首次）。Wi-Fi 下不需要此快捷指令。之后可在 设置 → 蜂窝数据模拟 中切换自动/手动或重新安装。")
                }
            }
            .navigationTitle("蜂窝数据模拟")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
