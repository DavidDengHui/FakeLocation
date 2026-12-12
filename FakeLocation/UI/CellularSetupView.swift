import SwiftUI

struct CellularSetupView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("蜂窝数据开启会覆盖隧道路由，App 以“关数据-下发-开数据”循环保持模拟。")
                    Text("开关数据需一个内置已签名快捷指令，安装后全自动；不装则手动模式。")
                } header: {
                    Text("蜂窝数据模拟")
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
                            Label("分享安装（备用）", systemImage: "square.and.arrow.up")
                        }
                    }
                    Button("暂不安装，手动模式") {
                        UserDefaults.standard.set("manual", forKey: CellularDataSwitch.modeKey)
                        dismiss()
                    }
                } footer: {
                    Text("安装时在快捷指令页点一次“添加”；Wi-Fi 下不需要。")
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
