# FakeLocation

一个独立实现的 iOS 位置模拟 App：Apple 地图选点，一键把本机开发者定位服务切换到指定坐标，支持恢复真实定位。界面采用 iOS 26 的 Liquid Glass 风格，功能保持简单。

- 显示名称：中文环境 `虚拟定位`，其他语言 `Fake Location`
- Bundle ID：`com.ddh.FakeLocation`
- 最低系统：iOS 18.0（Liquid Glass 外观在 iOS 26+ 生效，旧系统自动使用毛玻璃回退）
- 不包含授权、订阅、免费次数、账号、广告或统计
- 模拟中地图左下提供摇杆，可实时微调位置；微调速度用滑杆调节（0.05–100 米/秒，默认 0.2 米/秒），松手即停
- 路线模拟：选择起点、终点与最多 5 个途经点，支持步行 / 骑行 / 驾车规划真实路径，按合理速度沿路径实时移动，速度带随机漂移（不会机械恒定）
- 不包含 Network Extension；依赖外部本机回环 VPN（StosVPN / LocalDevVPN 等）
- 定位协议基于 MIT 许可的 [Aurora Location](https://github.com/auroralabs/aurora-location) 与 `idevice`，见 `THIRD_PARTY_NOTICES.md`

> 仅用于你自己的设备上的开发与测试。请遵守当地法律和目标服务的使用条款。本项目与 Mirage 无关联，未使用其二进制、代码或授权逻辑。

## 工作原理

```
FakeLocation
  │  TCP 本机接口地址（en0 / pdp_ip0，优先）／10.7.0.1:49152（回环 VPN 隧道，回退）／127.0.0.1:49152（回环，回退）
  ▼
RemotePairing（RPPairing，pair-verify / pair-setup）
  ▼
CDTunnel（TLS-PSK）→ RSD → DTX
  ▼
com.apple.dt.simulatelocation
  setLocation(lat, lon) / clearLocation()
```

配对文件（RPPairing）是 FakeLocation 作为“主机”与设备之间的长期凭据，保存在 App 沙盒的 Application Support 中（文件保护 + 排除备份）。模拟期间每 5 秒重发一次坐标并保持 DVT 会话；切换到其他 App 后，依靠“始终”定位权限与后台定位模式让进程继续运行。

坐标系：地图点选、搜索与界面显示使用 GCJ-02（苹果/高德/腾讯中国地图）。发送给开发者服务前自动转换为 WGS-84，因为 iOS 定位服务在输出时会再叠加一次 GCJ 偏移，不转换会产生约 500–1000 米偏差。手动输入坐标时可在“输入坐标”页选择 GCJ-02 或 WGS-84；搜索框支持 `wgs:纬度,经度` 前缀直接输入 WGS-84。境外坐标不做转换。

## 前置条件

1. **一台安装 Xcode 的 Mac（用于构建）**
   - Xcode 26.4 或更新版本，需包含 iOS 26 SDK；推荐 Xcode 27。
   - 必须完成一次 Xcode 首次启动并同意许可；`xcode-select -p` 应指向 `Xcode.app/Contents/Developer`。
2. **回环 VPN（Wi-Fi 回退路径，蜂窝下通常不需要）**
   - 设备上安装 LocalDevVPN（App Store 免费，[id6755608044](https://apps.apple.com/app/id6755608044)；无法下载时可从 [jkcoxson/LocalDevVPN](https://github.com/jkcoxson/LocalDevVPN) 侧载）使 `10.7.0.1:49152` 可达（StosVPN 已下架，见下）。
   - FakeLocation 自身不创建 VPN（自带 VPN 扩展需要付费证书）。App **优先直连本机接口地址**（Wi-Fi 的 `en0`、蜂窝的 `pdp_ip0`），隧道 `10.7.0.1:49152` 与回环 `127.0.0.1:49152` 仅作回退。
   - **蜂窝网络**：LocalDevVPN 的 `/32` 隧道路由在蜂窝下会被系统路由覆盖（上游 [issue #31](https://github.com/jkcoxson/LocalDevVPN/issues/31)，Apple 限制），表现为 `10.7.0.1` 连接被拒绝；借用 LocalDevVPN 的第三方 App 在蜂窝下同样受限。1.2.2 起改走本机接口地址，不依赖隧道路由，因此**无 Wi-Fi 也能用**。
   - **回环端口开放 ≠ 可用**：`127.0.0.1:49152` 的 TCP 握手成功只代表配对端口开放，CDTunnel 的动态监听并不在回环上应答。1.2.2 起“检测”会完成一次完整开发者握手再判定可达，失败时给出具体阶段；1.2.3 起检测结果有横幅与震动反馈。
   - **蜂窝修复（无需换 App）**：LocalDevVPN 设置支持自定义两个隧道地址及掩码。把设备（peer）地址写成 `10.7.0.1/24`（掩码 255.255.255.0）、iface 保持 `10.7.0.2/24`，重连 VPN：`includedRoutes` 随之变为 `10.7.0.0/24` 整段路由，蜂窝下不被系统覆盖（StosVPN 同款配置，社区实测移动数据可用）。默认 `/32` 单地址路由才会被覆盖。
   - **StosVPN 已下架**：[SideStore/StosVPN](https://github.com/SideStore/StosVPN) 曾上架 App Store，2025-11 起下架（[SideStore issue #1093](https://github.com/SideStore/SideStore/issues/1093)），官方替代即 LocalDevVPN；侧载其 IPA 需要付费证书（NetworkExtension entitlement），免费签名不可用。
   - **自动启用/断开**：点“传送到此处”时若回环与隧道都不可达，App 会通过 `localdevvpn://enable?scheme=fakelocation` 自动唤起 LocalDevVPN 启动隧道，界面显示“正在启用调试组件…”，就绪后自动继续传送；点“恢复”还原真实定位后，App 会通过 `localdevvpn://disable?scheme=fakelocation` 立即断开 LocalDevVPN。
   - 未安装 LocalDevVPN 时，首次启动与横幅点按都会提示并提供“去 App Store 安装”按钮。StosVPN 无此接口，需手动开启。
   - **LiveContainer 兼容**：在 LiveContainer 内运行时不依赖 `canOpenURL` 判断安装（宿主白名单不含 guest 声明），改用实际唤起结果判断；回调通过宿主的 `livecontainer-launch` 深链把本 App 重新拉起并送达回调，启用/断开后自动跳回。
3. **开发者模式**
   - 设置 → 隐私与安全性 → 开发者模式 → 打开并重启。
4. **开发者镜像（首次使用可能需要）**
   - 若 App 提示 “DDI 尚未挂载”，用 StikDebug 挂载开发者镜像，或用 Xcode 连接设备一次。
5. **侧载工具**
   - SideStore / AltStore（推荐），用于给未签名 IPA 签名并安装。

## 构建未签名 IPA

```bash
cd FakeLocation
./scripts/build_unsigned_ipa.sh
```

产物：`build/FakeLocation-<版本>-<构建号>.ipa`（例如 `FakeLocation-1.0.7-8.ipa`），旧版本产物保留以便区分。

脚本会：

1. 用项目内置的 `Tools/xcodegen/bin/xcodegen` 生成 `FakeLocation.xcodeproj`；
2. 用 `xcodebuild` 以 `Release` / `iphoneos` 构建，显式关闭代码签名；
3. 将 `FakeLocation.app` 放入 `Payload/` 并压缩为 IPA。

如需在 Xcode 中直接运行，打开生成的工程，选择自己的 Team（免费 Apple ID 也可以），连接设备运行即可。免费签名 7 天有效，SideStore 会自动续签。

## 安装与首次使用

1. 用 SideStore/AltStore 导入最新的 `FakeLocation-<版本>-<构建号>.ipa` 并安装。
2. 在 App Store 安装 LocalDevVPN（免费）并允许其添加 VPN 配置。首次启动 FakeLocation 时会直接给出安装入口。
3. 打开 FakeLocation：
   - 首次启动会自动打开设置页。
   - 点“检测”，确认“开发者服务可达”（完整握手，而非仅 TCP 端口）。
4. 完成配对，二选一：
   - **iOS 27+**：点“开始本机配对”，保持 Wi-Fi；然后到 **设置 → 隐私与安全性 → 开发者模式 → 与主机配对**，选择 FakeLocation，输入锁屏密码；App 会显示 6 位验证码，填入系统提示。
   - **iOS 26**：在电脑上用 RemotePairing 工具（如 `idevice_pair`）生成 RPPairing 文件，传到设备后点“导入 RPPairing 文件…”。本机配对在 iOS 26 不可用。
5. 回到地图：搜索地点、点按地图或输入坐标，点“传送到此处”。隧道未连接时会自动启用 LocalDevVPN（显示“正在启用调试组件…”），随后自动传送。
6. 首次传送时允许定位权限；建议选择“始终”，否则切换到其他 App 后模拟可能中断。
7. 模拟中可推动左下摇杆实时微调位置，滑杆调节微调速度（默认极慢 0.2 米/秒），松手回中即停止。
8. **路线模拟**：点地图右侧的路线按钮，确认起点（默认当前模拟位置）、终点与途经点，选择步行/骑行/驾车后点“规划”，再点“开始模拟”。定位会沿规划路径实时移动，速度按交通方式在合理范围内随机漂移；界面可暂停/继续或停止。到达终点后停在终点继续模拟，可随时“恢复”。
   - 路线来自苹果地图 MKDirections；骑行因苹果未开放骑行路径接口，按步行路网规划、以骑行速度模拟。
   - 规划中的路线会画在地图上（起点绿色、终点红色）；模拟期间地图自动跟随。
9. 需要还原时点“恢复”，定位恢复后会立即断开 LocalDevVPN。

## 常见问题

| 现象 | 处理 |
| --- | --- |
| 隧道不可达 | 点“传送到此处”会自动唤起 LocalDevVPN；也可点横幅或设置里的“一键连接 LocalDevVPN”。若仍失败，确认 LocalDevVPN 已连接、关闭其他占用 VPN 的工具后重新检测。 |
| 蜂窝/无 Wi-Fi 下不可达 | 先在 LocalDevVPN 设置中把设备地址掩码改为 `/24`（`10.7.0.1/24`）并重连 VPN；或依赖 1.2.2 起的本机接口地址直连（蜂窝为 `pdp_ip0`，无需 VPN）。LocalDevVPN 默认 `/32` 路由在蜂窝下有上游已知限制（issue #31）。 |
| 检测显示可达但传送失败 | 1.2.1 及以前的检测只探测 TCP 端口，回环端口开放会造成误报。1.2.2 起检测完成完整握手；若仍失败，弹窗与设置页“诊断”会给出失败阶段（pairing-tcp / pairing-verify / tunnel-tcp / tls-psk / rsd 等）。 |
| 未安装 LocalDevVPN | 首次启动或点横幅时会提示“去 App Store 安装”（免费）。若所在地区无法下载，可从 [GitHub](https://github.com/jkcoxson/LocalDevVPN) 侧载（需要付费证书）。 |
| 配对页一直等待 | 确认 Wi-Fi 与本地网络权限；确认 Developer Mode 已开启；重新开始配对。 |
| 配对文件无效 | 必须是 RPPairing（XML/Binary plist）文件；普通 lockdown 配对记录不能导入。 |
| DDI 尚未挂载 | 用 StikDebug 挂载开发者镜像，或用 Xcode 连接设备一次。 |
| 切换 App 后定位恢复 | 把定位权限改为“始终”；不要手动划掉 FakeLocation；保持回环 VPN 连接。 |
| 免费签名过期 | 用 SideStore 刷新签名。 |
| 中国地图里模拟位置偏移几百米 | 使用 1.0.3 及以上版本（自动 GCJ-02/WGS-84 换算）。手动输入坐标时选对坐标系：GPS 设备/Google 地球为 WGS-84，高德/腾讯/苹果中国地图为 GCJ-02。 |

## 目录

```
FakeLocation/
├── FakeLocation/
│   ├── App/              # 入口与状态模型
│   ├── Core/             # 配对、隧道、定位引擎、后台保持
│   ├── Models/           # 坐标与错误
│   ├── Storage/          # 配对文件安全存储
│   ├── UI/               # 地图与 Liquid Glass 界面
│   └── Resources/        # Info.plist、AppIcon
├── Vendor/idevice/       # 预编译 idevice FFI（MIT）
├── Tools/xcodegen/       # 项目生成器（无需系统安装）
├── scripts/              # 未签名 IPA 构建脚本
├── project.yml
├── LICENSE
└── THIRD_PARTY_NOTICES.md
```

## 许可

本项目沿用 MIT 许可发布。定位协议实现的部分代码与静态库来自 Aurora Location / Locus / idevice，均为 MIT 许可；完整声明见 `LICENSE` 与 `THIRD_PARTY_NOTICES.md`。
