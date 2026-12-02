import SwiftUI
import AppKit

// MARK: - App entry

@main
struct ValkyrieForMacControlApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ObservedObject private var model = AppModel.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 940, minHeight: 660)
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) { }
            CommandMenu("推流") {
                Button(model.isStreaming ? "停止推流" : "开始推流") {
                    model.toggleStreaming()
                }
                Button("刷新预览") { model.renderPreview() }
                Button("导入动态素材…") { model.chooseMedia() }
                Button("运行全链路自检") { model.runSelfTest() }
            }
        }
    }
}

// MARK: - Colors

extension Color {
    static let vkBackground = Color(red: 0.055, green: 0.075, blue: 0.12)
    static let vkCard = Color(red: 0.078, green: 0.10, blue: 0.16)
    static let vkTile = Color(red: 0.10, green: 0.13, blue: 0.20)
    static let vkBorder = Color(red: 0.15, green: 0.19, blue: 0.27)
    static let vkAccent = Color(red: 0.22, green: 0.82, blue: 0.91)
    static let vkSecondary = Color(red: 0.38, green: 0.58, blue: 1.0)
    static let vkDim = Color(red: 0.53, green: 0.60, blue: 0.71)
    static let vkText = Color(red: 0.93, green: 0.95, blue: 0.99)
}

// MARK: - Root

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HeaderView()
            Rectangle().fill(Color.vkBorder).frame(height: 1)

            HSplitView {
                LeftPane()
                    .frame(minWidth: 470, idealWidth: 560, maxWidth: .infinity)
                RightPane()
                    .frame(width: 340)
            }
        }
        .background(Color.vkBackground)
        .foregroundColor(.vkText)
        .preferredColorScheme(.dark)
    }
}

// MARK: - Header

private struct HeaderView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(LinearGradient(colors: [.vkAccent, .vkSecondary], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 36, height: 36)
                Image(systemName: "fanblades.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundColor(.black.opacity(0.8))
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("Valkyrie For Mac Control")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                Text("AL125 副屏控制台")
                    .font(.system(size: 10))
                    .foregroundColor(.vkDim)
            }

            Spacer()

            StatusBadge(
                title: model.isStreaming ? "面板已就绪 (240×240)"
                    : (model.devicePresent ? "散热器已连接 · 待推流" : "散热器未连接"),
                color: model.isStreaming ? Color(red: 0.30, green: 0.80, blue: 0.50)
                    : (model.devicePresent ? Color(red: 0.95, green: 0.72, blue: 0.28)
                        : Color(red: 0.85, green: 0.35, blue: 0.35))
            )
            StatusBadge(
                title: model.isStreaming ? "推流中 · \(Int(model.fps)) FPS" : "待机中",
                color: model.isStreaming ? .vkAccent : .vkDim
            )

            Toggle("开机自启", isOn: Binding(
                get: { model.launchAtLogin },
                set: { model.setLaunchAtLogin($0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .font(.system(size: 11))
            .foregroundColor(.vkDim)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color(red: 0.045, green: 0.062, blue: 0.10))
    }
}

private struct StatusBadge: View {
    let title: String
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title).font(.system(size: 11, weight: .medium))
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(color.opacity(0.12))
        .cornerRadius(14)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(color.opacity(0.28), lineWidth: 1))
    }
}

// MARK: - Left pane

private struct LeftPane: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SectionHeader(title: "画面预览与设置", badge: "240 × 240")

                VStack(spacing: 14) {
                    if let preview = model.preview {
                        Image(nsImage: preview)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 340, height: 340)
                            .cornerRadius(12)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(Color.vkBorder, lineWidth: 1)
                            )
                            .shadow(color: Color.vkAccent.opacity(0.12), radius: 18, y: 4)
                    } else {
                        ProgressView()
                            .frame(width: 340, height: 340)
                    }

                    HStack(spacing: 8) {
                        Image(systemName: model.isStreaming ? "waveform.path.ecg" : "pause.circle")
                            .foregroundColor(model.isStreaming ? .vkAccent : .vkDim)
                        Text(model.statusText)
                            .font(.system(size: 11))
                            .foregroundColor(.vkDim)
                        Spacer()
                        Button("刷新预览") { model.renderPreview() }
                            .font(.system(size: 11))
                            .buttonStyle(.plain)
                            .foregroundColor(.vkAccent)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(18)
                .background(Color.vkCard)
                .cornerRadius(14)

                // 主题和帧率
                VStack(alignment: .leading, spacing: 14) {
                    Text("面板主题")
                        .font(.system(size: 12, weight: .semibold))

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 10)],
                              spacing: 10) {
                        ForEach(PanelTheme.allCases) { theme in
                            ThemeSwatch(theme: theme, selected: model.theme == theme) {
                                model.theme = theme
                            }
                        }
                    }

                    Divider().background(Color.vkBorder)

                    HStack {
                        Text("刷新帧率")
                            .font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Text("动态主题推荐 20–30 FPS")
                            .font(.system(size: 10))
                            .foregroundColor(.vkDim)
                    }
                    HStack(spacing: 8) {
                        ForEach([10.0, 15.0, 20.0, 24.0, 30.0], id: \.self) { value in
                            Button(action: { model.fps = value }) {
                                Text("\(Int(value))")
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background(model.fps == value ? Color.vkAccent.opacity(0.22) : Color.vkTile)
                                    .foregroundColor(model.fps == value ? .vkAccent : .vkDim)
                                    .cornerRadius(8)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .stroke(model.fps == value ? Color.vkAccent.opacity(0.6) : Color.clear, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
                .background(Color.vkCard)
                .cornerRadius(14)

                // 动态注入
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("动态注入")
                            .font(.system(size: 12, weight: .semibold))
                        Spacer()
                        if model.injectionActive {
                            Text("已启用")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(.vkAccent)
                        }
                    }
                    Text("导入图片、GIF 或视频作为副屏背景，循环播放；可叠加实时 CPU / GPU / 内存数据。")
                        .font(.system(size: 10))
                        .foregroundColor(.vkDim)

                    HStack(spacing: 8) {
                        Button(action: { model.chooseMedia() }) {
                            HStack(spacing: 5) {
                                Image(systemName: "photo.on.rectangle")
                                Text("导入素材…")
                            }
                            .font(.system(size: 11, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(Color.vkAccent.opacity(0.16))
                            .foregroundColor(.vkAccent)
                            .cornerRadius(8)
                        }
                        .buttonStyle(.plain)
                        if model.injectionActive {
                            Button("清除") { model.clearMedia() }
                                .font(.system(size: 11))
                                .foregroundColor(.vkDim)
                                .buttonStyle(.plain)
                        }
                    }

                    if model.injectionActive {
                        HStack(spacing: 6) {
                            Image(systemName: "film")
                                .font(.system(size: 10))
                                .foregroundColor(.vkAccent)
                            Text(model.injectionName)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(.vkText)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Toggle("叠加实时监控数据", isOn: Binding(
                            get: { model.injectOverlay },
                            set: { model.injectOverlay = $0 }
                        ))
                        .font(.system(size: 11))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    }
                }
                .padding(16)
                .background(Color.vkCard)
                .cornerRadius(14)

                // 日志
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        SectionHeader(title: "运行日志", badge: nil)
                        Button(action: { model.runSelfTest() }) {
                            HStack(spacing: 4) {
                                Image(systemName: "stethoscope")
                                Text("运行自检")
                            }
                            .font(.system(size: 10))
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(.vkAccent)
                    }
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(model.logs, id: \.self) { line in
                                Text(line)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(.vkDim)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            if model.logs.isEmpty {
                                Text(" hints: 启动后点击右侧「开始推流至副屏」即可点亮屏幕")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(.vkDim.opacity(0.7))
                            }
                        }
                    }
                    .frame(height: 92)
                }
                .padding(16)
                .background(Color.vkCard)
                .cornerRadius(14)
            }
            .padding(20)
        }
    }
}

private struct SectionHeader: View {
    let title: String
    let badge: String?

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            if let badge {
                Text(badge)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundColor(.vkAccent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.vkAccent.opacity(0.12))
                    .cornerRadius(8)
            }
            Spacer()
        }
    }
}

private struct ThemeSwatch: View {
    let theme: PanelTheme
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Circle()
                    .fill(Color(red: Double(theme.accent.0)/255,
                                green: Double(theme.accent.1)/255,
                                blue: Double(theme.accent.2)/255))
                    .frame(width: 22, height: 22)
                    .overlay(
                        Circle().stroke(.white.opacity(selected ? 0.9 : 0), lineWidth: 2)
                            .padding(2)
                    )
                Text(theme.rawValue)
                    .font(.system(size: 10))
                    .foregroundColor(selected ? .vkText : .vkDim)
                Text(theme.group)
                    .font(.system(size: 8))
                    .foregroundColor(.vkDim.opacity(0.65))
            }
            .frame(width: 68, height: 64)
            .background(selected ? Color.vkAccent.opacity(0.10) : Color.vkTile)
            .cornerRadius(9)
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .stroke(selected ? Color.vkAccent.opacity(0.6) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Right pane

private struct RightPane: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Button(action: { model.toggleStreaming() }) {
                    HStack(spacing: 8) {
                        Image(systemName: model.isStreaming ? "stop.fill" : "play.fill")
                        Text(model.isStreaming ? "停止推流并释放设备" : "开始推流至副屏")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(model.isStreaming ? Color(red: 0.78, green: 0.25, blue: 0.22) : Color.vkAccent)
                    .foregroundColor(model.isStreaming ? .white : .black.opacity(0.85))
                    .cornerRadius(10)
                }
                .buttonStyle(.plain)

                Text("停止推流将释放 USB 设备；面板保持最后一帧画面。")
                    .font(.system(size: 10))
                    .foregroundColor(.vkDim)
                    .multilineTextAlignment(.center)

                ControlCard(title: "推流参数设定") {
                    HStack {
                        Text("目标面板").font(.system(size: 11)).foregroundColor(.vkDim)
                        Spacer()
                        Text("240 × 240").font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundColor(.vkAccent)
                    }
                    HStack {
                        Text("像素格式").font(.system(size: 11)).foregroundColor(.vkDim)
                        Spacer()
                        Text("UYVY 4:2:2").font(.system(size: 11)).foregroundColor(.vkText)
                    }
                    HStack {
                        Text("设备 VID / PID").font(.system(size: 11)).foregroundColor(.vkDim)
                        Spacer()
                        Text("345F : 9132").font(.system(size: 11, design: .monospaced)).foregroundColor(.vkText)
                    }
                    Divider().background(Color.vkBorder)
                    Toggle("开机自启", isOn: Binding(
                        get: { model.launchAtLogin },
                        set: { model.setLaunchAtLogin($0) }
                    ))
                    .font(.system(size: 11))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                ControlCard(title: "实时运行指标") {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        MetricTile(
                            label: "CPU 使用率",
                            value: String(format: "%.0f%%", model.snapshot.cpuUsage),
                            detail: model.snapshot.cpuTemp.map { String(format: "%.0f°C", $0) } ?? String(format: "load %.2f", model.snapshot.loadAverage),
                            color: .vkAccent
                        )
                        MetricTile(
                            label: "GPU 使用率",
                            value: model.snapshot.gpuUsage.map { String(format: "%.0f%%", $0) } ?? "--",
                            detail: model.snapshot.gpuName,
                            color: .vkSecondary
                        )
                        MetricTile(
                            label: "内存占用",
                            value: String(format: "%.1f G", model.snapshot.memoryUsedGB),
                            detail: String(format: "/ %.0f GB", model.snapshot.memoryTotalGB),
                            color: Color(red: 0.55, green: 0.82, blue: 0.48)
                        )
                        MetricTile(
                            label: "风扇转速",
                            value: model.snapshot.fanRPM.map { String(format: "%.0f", $0) } ?? "--",
                            detail: model.snapshot.fanRPM == nil ? "SMC 不可用" : "RPM",
                            color: Color(red: 1.0, green: 0.68, blue: 0.32)
                        )
                    }
                }

                ControlCard(title: "设备信息") {
                    InfoRow(key: "产品", value: "VALKYRIE AL125")
                    InfoRow(key: "屏幕", value: "MS9132 · 240×240")
                    InfoRow(key: "连接类型", value: "Removable USB 2.0")
                    InfoRow(key: "序列号", value: "2019BA7160B0")
                    InfoRow(key: "供电", value: "2.5 W (500 mA)")
                }

                Text("Valkyrie For Mac Control · 为黑苹果 AL125 副屏适配")
                    .font(.system(size: 10))
                    .foregroundColor(.vkDim.opacity(0.7))
                    .padding(.bottom, 8)
            }
            .padding(16)
        }
    }
}

private struct ControlCard<Content: View>: View {
    let title: String
    let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.vkCard)
        .cornerRadius(13)
    }
}

private struct MetricTile: View {
    let label: String
    let value: String
    let detail: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 10)).foregroundColor(.vkDim)
            Text(value)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(detail)
                .font(.system(size: 9))
                .foregroundColor(.vkDim)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.vkTile)
        .cornerRadius(9)
    }
}

private struct InfoRow: View {
    let key: String
    let value: String

    var body: some View {
        HStack {
            Text(key).font(.system(size: 10)).foregroundColor(.vkDim)
            Spacer()
            Text(value).font(.system(size: 10, design: .monospaced)).foregroundColor(.vkText)
        }
    }
}
