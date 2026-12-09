# Valkyrie For Mac Control

[![版本](https://img.shields.io/badge/version-1.3.3-blue.svg)](https://github.com/ARMINCHEN789/Valkyrie-Control-For-macOS/releases/latest)
[![macOS](https://img.shields.io/badge/macOS-12%2B-lightgrey.svg)](https://github.com/ARMINCHEN789/Valkyrie-Control-For-macOS/releases/latest)

**当前版本：v1.3.3**（[下载 / 更新日志](https://github.com/ARMINCHEN789/Valkyrie-Control-For-macOS/releases/latest)）

> 为 **VALKYRIE VK AL125 / AQ125 / CQ125**（240 × 240 USB 副屏）打造的 macOS 原生控制台与动态仪表盘推流软件。
> 纯 Swift / SwiftUI / AppKit / IOKit 实现，不依赖任何第三方库，直接通过 USB 把 16 套动态主题推送到机箱副屏。

---

## 目录

- [它是什么](#它是什么)
- [支持硬件与实测环境](#支持硬件与实测环境)
- [功能特性](#功能特性)
- [软件界面截图](#软件界面截图)
- [16 套主题预览](#16-套主题预览)
- [⚠️ 关于「赛博 HUD」主题（本机专用）](#️-关于赛博-hud主题本机专用)
- [驱动总成与协议原理](#驱动总成与协议原理)
- [数据来源](#数据来源)
- [安装](#安装)
- [从源码编译](#从源码编译)
- [使用说明](#使用说明)
- [故障排查](#故障排查)
- [已知限制](#已知限制)
- [参考项目与致谢](#参考项目与致谢)
- [许可与免责声明](#许可与免责声明)

---

## 它是什么

VALKYRIE AL125 是瓦尔基里散热器上盖的一块 **240 × 240 圆形/方形 USB 副屏**，官方只提供 Windows 端 Myth.Cool 软件。本项目在 macOS（含黑苹果）上完整复刻了它的驱动链路与控制台：

- **驱动层**：直接操作 `IOUSBDeviceInterface` / `IOUSBHostInterface`，用设备级控制请求 + 一次性整帧 Bulk 写入，把 UYVY 图像送进屏幕；
- **监控层**：从 AppleSMC、IOAccelerator、`sysctl`、`getifaddrs`、`statfs`、CoreAudio 采集本机真实传感器数据；
- **渲染层**：纯 CoreGraphics 绘制 16 套主题，3× 超采样后降采样到 240 × 240，文字锐利、无重影；
- **控制台**：SwiftUI 现代化界面，支持主题切换、帧率、动态注入、开机自启，并以「菜单栏图标模式」常驻。

界面风格参考 Windows 端 Myth.Cool / MythCool-Lite，但所有代码均为 macOS 原生重写。

---

## 支持硬件与实测环境

| 项目 | 值 |
| --- | --- |
| 屏幕型号 | VALKYRIE VK AL125 / AQ125 / CQ125（同方案通用） |
| 主控 | MS912C（USB Display 方案） |
| 分辨率 | 240 × 240，UYVY 4:2:2 |
| USB VID / PID | `0x345F` / `0x9132` |
| USB 速率 | 480 Mb/s（USB 2.0 High-Speed） |
| 实测序列号 | `2019BA7160B0`，Location `0x14a10000` |
| 像素接口 | `MI_03`，Bulk OUT Endpoint `0x04`（MPS 512） |
| 系统要求 | macOS 12.0 Monterey 及以上 |
| 编译工具 | Xcode Command Line Tools（Swift 5 + clang） |

**本机（作者）实测配置** —— 主题里的硬件名称即来自这台机器：

| 部件 | 型号 |
| --- | --- |
| CPU | Intel Core **i5-12600K** |
| GPU | AMD Radeon **RX 6600 XT** |
| 主板 | **ROG STRIX Z690-E GAMING** |
| 内存 | **32 GB** |
| 硬盘 | WD_BLACK **SN850X** |

---

## 功能特性

- ✅ **16 套动态主题**：4 套仪表盘、2 套截图复刻、9 套官方风格、1 套视频复刻（见下方预览）
- ✅ **真实传感器**：CPU 占用 / 温度 / 频率、GPU 占用 / 温度 / 显存、内存、风扇转速、磁盘占用与温度、网络上下行、音量、日期时间
- ✅ **动态注入**：可导入图片 / GIF / 视频作为副屏动态背景，并叠加实时 CPU / GPU / 内存数据
- ✅ **3× 超采样锐化**：内部 720 × 720 绘制再降采样，小字笔画完整、无灰雾、无重影
- ✅ **菜单栏常驻**：`LSUIElement` 模式，启动只在菜单栏显示图标，左键点开才显示界面
- ✅ **开机自启 + 自动推流**：检测到副屏即自动开始，无需手动点「开始」
- ✅ **可调帧率**：10 / 15 / 20 / 24 / 30 FPS（动态主题建议 20–30）
- ✅ **自动重连**：USB 热拔插后自动恢复，不调用 USB reset（避免设备掉线）
- ✅ **单实例锁**：防止多个进程同时抢设备
- ✅ **完整日志**：`~/Library/Logs/vk-maccontrol.log` 与 `/tmp/vk_usb_trace.log`

---

## 软件界面截图

控制台左侧是 240 × 240 实时画面预览与设置区，右侧是推流控制、实时运行指标与设备信息。以下 6 张为真实运行截图（截屏时间 2026-12-03）。

### 深蓝罗盘主题 + 完整控制台

![深蓝罗盘主题控制台](docs/screenshots/01-console-compass-hud.jpg)

*NETWORK / RAM STATUS / GPU RAM 三环仪表，中央 CPU 占用，底部 CPU 型号；右侧显示推流中 · 30 FPS、VID/PID 345F:9132、CPU 19% / GPU 61% / 内存 26.2 G / 风扇 1223 RPM。*

### 蓝色科技主题

![蓝色科技主题控制台](docs/screenshots/02-console-tech-arcs.jpg)

*CPU / GPU / Memory 三段圆弧仪表 + 右侧温度竖条，底部日期时间。*

### 卡片仪表主题

![卡片仪表主题控制台](docs/screenshots/03-console-card-dashboard.jpg)

*CPU MOD / GPU MOD / RAM / HDD / NETWORK / DATE 六宫格，外圈流动彩虹描边。*

### ROG 分割主题

![ROG 分割主题控制台](docs/screenshots/04-console-rog-split.jpg)

*上下双卡分割，顶部显示显卡型号 RX 6600 XT 与 CPU 频率，底部 RAM / NETWORK / HARD DRIVER。*

### 英雄红主题

![英雄红主题控制台](docs/screenshots/05-console-hero-red.jpg)

*VALKYRIE Z690-E 红色卡片风格，显卡占用 / 温度、CPU 占用 / 温度、内存占用 / 分区占用。*

### 太空地球主题

![太空地球主题控制台](docs/screenshots/06-console-earth-blue.jpg)

*蓝色地球与轨道光点，左侧 CPU 温度、CPU/GPU/内存占用三条等距进度条，左上角日期时间。*

---

## 16 套主题预览

以下为 720 × 720 超采样原图；`docs/themes-screen240/` 内另有 16 张 **240 × 240 送屏等效图**，与副屏真实显示一致。

### 仪表盘（自建 4 款，顶部品牌栏已统一为 Valkyrie For Mac Control）

| 极光青 | 星云紫 | 熔岩橙 | 极简白 |
| :---: | :---: | :---: | :---: |
| ![极光青](docs/themes/00-cyan-aurora.png) | ![星云紫](docs/themes/01-violet-nebula.png) | ![熔岩橙](docs/themes/02-amber-lava.png) | ![极简白](docs/themes/03-mono-minimal.png) |

### 截图复刻（2 款）

| 时钟仪表 | 能量球 |
| :---: | :---: |
| ![时钟仪表](docs/themes/04-clock-gauge.png) | ![能量球](docs/themes/05-plasma-orb.png) |

*时钟仪表：大时钟 + 自适应秒数（不会重叠）；能量球：48 条能量丝 + 中心脉动核心，四角为 CPU LOAD / GPU LOAD / DATE / TIME，顶部为随负载变化的实时 CPU 频率。*

### 官方风格（9 款，按官方截图主题复刻并全部改为本机真实数据 + 实时动画）

| 卡片仪表 | ROG 分割 | 英雄红 |
| :---: | :---: | :---: |
| ![卡片仪表](docs/themes/06-card-dashboard.png) | ![ROG 分割](docs/themes/07-rog-split.png) | ![英雄红](docs/themes/08-hero-red.png) |

| 太空地球 | 赛博 HUD | 霓虹描边 |
| :---: | :---: | :---: |
| ![太空地球](docs/themes/09-earth-blue.png) | ![赛博 HUD](docs/themes/10-cyber-hud.png) | ![霓虹描边](docs/themes/11-neon-cards.png) |

| 紫霓虹 | 蓝色科技 | 深蓝罗盘 |
| :---: | :---: | :---: |
| ![紫霓虹](docs/themes/12-purple-rings.png) | ![蓝色科技](docs/themes/13-tech-arcs.png) | ![深蓝罗盘](docs/themes/14-compass-hud.png) |

### 双向波纹（1 款，按用户提供的实拍视频复刻）

| 双向波纹 · GPU 页 | 双向波纹 · CPU 页 |
| :---: | :---: |
| ![双向波纹](docs/themes/15-dual-wave.png) | ![双向波纹 CPU 页](docs/themes/15-dual-wave-cpu.png) |

按用户提供的副屏实拍视频逐帧复刻，是该主题最讲究细节的一款，结构自上而下分为五层：

| 元素 | 说明 |
| :--- | :--- |
| 外侧白圆线 | 3→6→9→12 点走主半径，12 点处向内凹一个直角台阶，右上象限 12→3 点以更细的半径继续走线，3 点再外扩回主半径——是完整闭合的一圈 |
| 粉红数据弧 | 起点略偏 3 点上方，向上延伸到 12 点，长度 = **GPU 占用率**（起点不动，只有末端随占用率伸缩） |
| 青色数据弧 | 起点略偏 3 点下方，向下延伸到 6 点，长度 = **CPU 占用率**；半径比波形线更靠圆心，不压住波形。两条弧起点错开留出可见空隙 |
| 锯齿波形线 | 紧贴白圆线内侧，约 22 枚高低不齐的尖三角齿，随时间缓慢流动：同一段弧有时平、有时尖（6 点方向齿最尖、12 点方向最平，并叠加缓慢的呼吸起伏） |
| 中央文字 | 每 5 秒在「GPU 温度/风扇」与「CPU 占用/频率」两页之间轮换，即上表两页预览 |

两条数据弧的长度实时跟随各自占用率，是纯动态指标；波形与呼吸为慢速动效，避免高频闪烁。配色与几何（半径、凹口台阶、弧间隙）均按实拍图测量还原。

---

## ⚠️ 关于「赛博 HUD」主题（本机专用）

**「赛博 HUD」主题是作者这台电脑专用的定制主题，不建议直接用于其他机器。**

- 该主题最顶部信息框固定显示 **`ROG STRIX Z690-E GAMING` + CPU 温度**，即作者机器的主板型号（见「本机实测配置」）；
- 主题内的 CPU / GPU 型号、内存容量、硬盘型号、主板名称全部来自本机硬件档案，其它电脑上会出现型号对不上的情况；
- 其余 15 套主题只显示通用指标（占用率、温度、频率、日期时间等），换机可直接使用。

**如果你要在自己的电脑上使用赛博 HUD**，请修改 `Sources/SystemMonitor.swift` 中的 `HardwareProfile`（默认值 `cpu = "i5-12600K"`、`gpu = "RX 6600 XT"`、`motherboard = "Z690-E"`、`disk = "SN850X"`），把顶部拼接的主板名改成你的实际型号。程序也会优先尝试读取 OpCore-Simplify 的 Windows 硬件报告 `/Volumes/Win11Pro/Users/Admin/Desktop/OpCore-Simplify-main/SysReport/Report.json` 以及 macOS 侧 `sysctl` / IOKit 检测结果来自动识别。

赛博 HUD 主题画面（`docs/themes/10-cyber-hud.png`）：

![赛博 HUD 本机专用主题](docs/themes/10-cyber-hud.png)

---

## 驱动总成与协议原理

这部分是本项目最关键、也最容易踩坑的地方。附带说明供二次开发参考。

### 帧格式

```
┌──────────────┬────────────────────────────┬──────────────┐
│ 8 字节帧头    │ 240 × 240 × 2 = 115200 B    │ 8 字节帧尾    │
│ VIC 156/0x9C │ UYVY (0x22) 像素数据         │              │
└──────────────┴────────────────────────────┴──────────────┘
                 合计 115216 字节 / 帧
```

- 视频格式标识 **VIC = 156 (`0x9C`)**，像素格式 **UYVY = `0x22`**；
- UYVY 4:2:2：每 2 个水平像素共用一组 Cb/Cr，亮度 Y 为全分辨率。

### 驱动链路（缺一不可）

1. **设备级控制请求**：`IOUSBDeviceInterface300.DeviceRequestTO`，`wValue = 0x0300`，完成固件初始化；
2. **`poll_zero` 同步**：关键命令发出后轮询响应 `rsp[3] == 0`，确认固件状态机推进完毕，**不能只判断 SetReport 返回成功**；
3. **打开像素接口**：经典 `IOServiceMatching("IOUSBHostInterface")` 匹配 `MI_03`，用 `IOUSBInterfaceInterface245/300` 打开接口，取 Bulk OUT `EP 0x04`（MPS 512）；
4. **一次性整帧写入**：`WritePipeTO` 一次写入完整 115216 字节；
5. **首帧后「打开显示」**：`B5 F5 07` / `B6 F5 07 00` / `A6 05 01 00` 配合 `poll_zero`，屏幕才真正从蓝色 VALKYRIE logo 切到推流画面。

### 踩过的坑（务必避免）

- ❌ **把大帧拆成 512 字节分包**：`WritePipeTO` 每包返回成功、但副屏始终黑屏，且每包 `ClearPipeStall` 会把固件状态机打乱。必须整帧一次写入。
- ❌ **只做 HID `IOHIDDeviceSetReport`**：返回值 OK 不等于固件已就绪，缺少 `poll_zero` 会导致「图标出现但副屏黑」。
- ❌ **缺少首帧后的 display enable 命令**：像素写进去了，屏幕仍停在待机 logo。
- ❌ **调用 USB reset / 密集反复重连**：设备会从 USB 总线掉线，此时只能**物理热拔插**副屏 USB 口恢复。

自检日志中出现 `first_frame DONE (display enabled)` 即代表整条链路打通。

### 3× 超采样渲染

副屏物理分辨率与协议帧固定 240 × 240，无法提高输出尺寸，因此改为**提高渲染采样像素**：所有主题内部按 720 × 720 绘制（逻辑坐标仍为 0..240，版式代码无需改动），再高质量降采样 + 轻度整数定点锐化 `(39*orig - 3×3sum)/30`。实测高清 13.6 ms/帧、送屏 15.3 ms/帧，30 FPS 推流无压力。文字渲染关闭 LCD 平滑与亚像素定位、整像素对齐、小字向白提亮，以抵消 UYVY 色度抽样对小字的影响。

---

## 数据来源

| 指标 | 来源 |
| --- | --- |
| CPU 温度 / 风扇 | AppleSMC（`Sensors.m`，`vk_cpu_temp_any()` 等） |
| GPU 占用 / 显存 / 型号 | IOAccelerator / IOKit |
| CPU 占用 | `host_processor_info` tick 差分 |
| 内存 | `vm_statistics` / `sysctl` |
| 网络 | `getifaddrs` 字节数差分 |
| 磁盘 | `statfs` |
| 音量 | CoreAudio（`vmvc`） |
| 主板 / CPU / GPU / 硬盘型号 | `HardwareProfile`（OpCore-Simplify 报告 + sysctl + IOKit 回退） |

另提供 `MetricsBridge.swift` JSON 桥接（读取 `~/Library/Application Support/Stats/VK03Panel/*.json`，30 秒新鲜度校验），可对接其它能导出真实传感器数据的监控软件。实测 `AppleMonitorCenter.app` 的 Helper XPC 拒绝外部连接且不导出数据，因此本项目改为本机 IOKit / AppleSMC 等效采集，未硬接其后台。

---

## 安装

### 方式一：直接使用预编译 App

1. 从 Releases 下载 `Valkyrie-For-Mac-Control.app.zip`，解压；
2. 把 **Valkyrie For Mac Control.app** 拖进 `/Applications`；
3. 首次运行如被 Gatekeeper 拦截：右键 → 打开，或执行
   ```bash
   xattr -cr "/Applications/Valkyrie For Mac Control.app"
   ```
4. 插好副屏 USB，启动后菜单栏出现图标并自动开始推流。

> 作者本机已安装到 `/Applications/Valkyrie For Mac Control.app`，开机自动推流，`ioreg` 可确认设备 `2019BA7160B0` 在位。

### 方式二：从源码编译（见下一节）

---

## 从源码编译

需要 Xcode Command Line Tools：

```bash
xcode-select --install   # 如尚未安装
bash build.sh
```

`build.sh` 会依次：

1. 用 `Assets/make_icon.swift` 生成图标源图，并用 `sips` / `iconutil` 生成 `AppIcon.icns`；
2. 把 `Sources/*.m`（USB 驱动 `ValkyrieUSB.m`、传感器 `Sensors.m`）用 clang 编成 `.o`；
3. 用 `swiftc -O` 链接全部 Swift 源码与 `.o`，链接 SwiftUI / AppKit / IOKit / IOUSBHost / CoreText / Combine / CoreAudio；
4. 写入 `Info.plist`，做 ad-hoc 代码签名，产出 `build/Valkyrie For Mac Control.app`。

导出全部主题预览图（用于检查版式）：

```bash
./build/Valkyrie\ For\ Mac\ Control.app/Contents/MacOS/ValkyrieForMacControl \
    --preview-themes ./previews
```

USB 自检：

```bash
./build/Valkyrie\ For\ Mac\ Control.app/Contents/MacOS/ValkyrieForMacControl \
    --usb-selftest
```

`Tools/vkdiag.m` 是独立的 USB 诊断工具源码，可单独编译排查设备枚举问题。

---

## 使用说明

| 操作 | 效果 |
| --- | --- |
| 启动 | 菜单栏出现图标，主窗口保持隐藏，检测到副屏自动推流 |
| **左键**菜单栏图标 | 显示 / 隐藏控制台主窗口 |
| **右键**菜单栏图标 | 推流开关、退出 |
| 主题区点选 | 立即切换副屏主题 |
| 刷新帧率 | 10 / 15 / 20 / 24 / 30 FPS |
| 动态注入 → 导入素材 | 选图片 / GIF / 视频作为动态背景，叠加实时数据 |
| 开机自启开关 | 登录后自动启动 |
| 停止推流并释放设备 | 主动释放 USB 接口，屏幕保留最后一帧画面 |

日志位置：

- `~/Library/Logs/vk-maccontrol.log` —— 运行与数据源日志
- `/tmp/vk_usb_trace.log` —— USB 控制传输 / 首帧 trace

---

## 故障排查

| 现象 | 处理 |
| --- | --- |
| 菜单栏图标出现但副屏黑屏 | 看 `/tmp/vk_usb_trace.log` 是否有 `first_frame DONE (display enabled)`；若缺，检查整帧写入与首帧 display enable 命令 |
| 设备「未连接」 | `ioreg -p IOUSB -l -w 0 \| grep -i 345f` 确认枚举；必要时物理热拔插副屏 USB 口 |
| 副屏停在蓝色 VALKYRIE logo | 固件状态机未推进，确认 `poll_zero` 生效，勿用 512 分包 |
| 设备从总线掉线 | **不要**反复软重置，物理热拔插 USB 后重启 App |
| 小字发虚 / 重影 | 确认使用 3× 超采样渲染版本；勿在 `label()` 主体文字上叠加 shadow |
| App 打不开 | 执行 `xattr -cr "/Applications/Valkyrie For Mac Control.app"` |

---

## 已知限制

- **CPU 频率为等效估算**：macOS 的 `hw.cpufrequency` 是标称固定值，黑苹果 SMC 不暴露实时倍频。当前按「实时占用 + 系统负载在 3.7–4.9 GHz 睿频区间插值 + 平滑」给出动态等效频率（两位小数），并预留 `cpu-frequency.json` 外部真实值优先通道。
- 副屏物理分辨率固定 240 × 240，无法通过软件提升输出像素；本项目通过超采样改善的是渲染清晰度。
- 部分传感器（显存占用、GPU 温度、硬盘温度）依赖机型与驱动，读不到时显示 `--`。
- 本项目为非官方第三方实现，与 VALKYRIE 官方无关联。

---

## 参考项目与致谢

协议与驱动总成参考了以下开源项目的研究思路（本项目为 macOS 原生重写，未直接引用其代码）：

- `traxy111/valkyrie-hud-macos` —— `DeviceRequestTO` + `poll_zero` + 整帧 `WritePipeTO` + 首帧 display enable，是打通黑屏的最终校准依据
- `Archibald-Lewis/vk03-panel` —— 本地 Stats/VK03Panel JSON 数据源桥接思路
- `hogancv/valkyrie-240-lcd` —— 240 × 240 协议 / PITFALLS / UYVY 帧结构
- `itsmylife44/LcdFusion`、`Vince-0906/valkyrie-linux-driver`、`zsgdyf/Valkyrie_AL125_CloseScreen` —— 设备枚举与屏幕开关命令
- `ZGMFX01A/MythCool-Lite` —— Windows 端界面与主题风格参考

感谢以上作者公开协议细节。界面主题风格版权归原设计者所有，本项目仅作个人设备适配用途。

---

## 许可与免责声明

- 本项目代码以 MIT License 开源（见 [LICENSE](LICENSE)）；界面主题设计、品牌名称与截图版权归各自权利人。
- 软件按「现状」提供，不保证在所有硬件/系统组合上可用。直接操作 USB 设备存在风险，请自行评估；因使用本软件造成的设备异常，作者不承担责任。
- 非 VALKYRIE 官方产品，与瓦尔基里官方无任何关联。

---

<sub>Valkyrie For Mac Control · 为 VALKYRIE AL125 240×240 副屏适配 · 2026</sub>
