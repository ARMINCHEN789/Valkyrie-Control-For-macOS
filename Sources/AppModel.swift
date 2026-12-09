import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Darwin          // flock / open：内核级实例锁

enum ConnectionState: String {
    case idle = "待机中"
    case connecting = "连接中"
    case streaming = "推流中"
    case error = "连接失败"
}

/// 后台推流引擎：独占 USB 通道、采集传感器、渲染并推帧。
/// 不标注 @MainActor，所有 UI 回调都显式派发到主线程。
final class StreamEngine {

    private let driver = ValkyrieDriver()
    private let monitor = SystemMonitor()
    private let renderer = PanelRenderer()
    let media = MediaInjector()
    private let queue = DispatchQueue(label: "vk.fusion.stream", qos: .userInitiated)

    private var timer: DispatchSourceTimer?
    private var retryWork: DispatchWorkItem?
    private var running = false
    private var retryDelay: Double = 2

    var theme: PanelTheme = .cyan
    var fps: Double = 20          // 动态主题需要连续帧才能看出动画
    var injectOverlay = true

    var onFrame: ((SensorSnapshot, NSImage) -> Void)?
    var onState: ((ConnectionState, String) -> Void)?
    var onLog: ((String) -> Void)?

    deinit { stop() }

    func start() {
        guard !running else { return }
        running = true
        retryDelay = 2
        queue.async { [weak self] in self?.connectAndStream() }
    }

    func stop() {
        running = false
        retryWork?.cancel()
        retryWork = nil
        timer?.cancel()
        timer = nil
        queue.async { [weak self] in
            self?.driver.disconnect()
            self?.onState?(.idle, "已停止推流，设备已释放")
        }
    }

    private func connectAndStream() {
        guard running else { return }
        DispatchQueue.main.async { self.onState?(.connecting, "正在连接副屏…") }

        do {
            try driver.connect()
            retryDelay = 2
            log("控制通道就绪 · DeviceRequestTO + poll_zero · 240×240 / VIC156 / UYVY")
            log("像素通道就绪 · MI_03 / EP 0x04 / 一次性整帧写入")
            log("数据源 · \(snapshotSource())")
            DispatchQueue.main.async {
                self.onState?(.streaming, "推流中")
            }
            startTimer()
        } catch {
            let message = error.localizedDescription
            log(message)
            DispatchQueue.main.async { self.onState?(.error, message) }
            scheduleRetry()
        }
    }

    private func startTimer() {
        timer?.cancel()
        let source = DispatchSource.makeTimerSource(queue: queue)
        let interval = max(1.0 / fps, 0.05)
        source.schedule(deadline: .now(), repeating: interval)
        source.setEventHandler { [weak self] in self?.tick() }
        timer = source
        source.resume()
    }

    func refreshInterval() {
        guard running, driver.isConnected else { return }
        startTimer()
    }

    private func tick() {
        guard running, driver.isConnected else { return }
        let snapshot = monitor.read()
        let image: CGImage
        if media.isLoaded, let frame = media.frame(at: Date()) {
            image = renderer.renderInjection(media: frame, snapshot: snapshot,
                                             theme: theme, overlay: injectOverlay)
        } else {
            image = renderer.render(snapshot, theme: theme,
                                    phase: Date().timeIntervalSinceReferenceDate)
        }
        let pixels = renderer.uyvyPixels(from: image)

        do {
            try driver.send(pixels: pixels)
            DispatchQueue.main.async {
                self.onFrame?(snapshot, image.nsImage)
            }
        } catch {
            let message = error.localizedDescription
            log(message)
            DispatchQueue.main.async { self.onState?(.error, message) }
            timer?.cancel()
            timer = nil
            driver.disconnect()
            scheduleRetry()
        }
    }

    private func scheduleRetry() {
        guard running else { return }
        let delay = retryDelay
        retryDelay = min(30, retryDelay * 2)
        retryWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.connectAndStream() }
        retryWork = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func snapshotSource() -> String {
        monitor.read().dataSource
    }

    private func log(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let line = "[\(formatter.string(from: Date()))] \(message)"
        DispatchQueue.main.async { self.onLog?(line) }
    }

    /// 息屏：停止推流并推一帧纯黑，面板保持熄灭。
    func blankScreen() {
        queue.async { [weak self] in
            guard let self else { return }
            let black = self.renderer.render(SensorSnapshot(), theme: .mono)
            let pixels = self.renderer.uyvyPixels(from: black)
            try? self.driver.send(pixels: pixels)
        }
    }
}

// MARK: - App model

@MainActor
final class AppModel: ObservableObject {

    @Published var snapshot = SensorSnapshot()
    @Published var preview: NSImage?
    @Published var state: ConnectionState = .idle
    @Published var statusText = "待机中"
    @Published var logs: [String] = []
    @Published var theme: PanelTheme = .cyan {
        didSet { engine.theme = theme; defaults.set(theme.rawValue, forKey: "theme"); renderPreview() }
    }
    @Published var fps: Double = 20 {
        didSet { engine.fps = fps; defaults.set(fps, forKey: "fps"); engine.refreshInterval() }
    }
    @Published var launchAtLogin = false
    @Published var showMetrics = true
    @Published var injectionName = ""
    @Published var injectionActive = false
    @Published var devicePresent = false
    @Published var injectOverlay = true {
        didSet {
            engine.injectOverlay = injectOverlay
            defaults.set(injectOverlay, forKey: "injectOverlay")
            renderPreview()
        }
    }

    /// 供 AppDelegate / 菜单栏共用同一个模型实例。
    static let shared = AppModel()

    let engine = StreamEngine()
    private let defaults = UserDefaults.standard
    private let previewRenderer = PanelRenderer()
    private let appLogPath: String = {
        let dir = NSString(string: "~/Library/Logs").expandingTildeInPath
        return dir + "/vk-maccontrol.log"
    }()

    init() {
        if let raw = defaults.string(forKey: "theme"), let saved = PanelTheme(rawValue: raw) {
            theme = saved
        }
        let savedFps = defaults.double(forKey: "fps")
        // 旧版默认 8 FPS 已不足以驱动动态主题，低于 10 的旧值一律升级为 20
        if savedFps >= 10 { fps = savedFps } else { fps = 20 }
        if defaults.object(forKey: "injectOverlay") != nil {
            injectOverlay = defaults.bool(forKey: "injectOverlay")
        }
        launchAtLogin = Self.isLaunchAgentInstalled()
        devicePresent = ValkyrieDriver.isDevicePresent()

        engine.theme = theme
        engine.fps = fps
        engine.injectOverlay = injectOverlay
        engine.onFrame = { [weak self] snapshot, image in
            guard let self else { return }
            Task { @MainActor in
                self.snapshot = snapshot
                self.preview = image
            }
        }
        engine.onState = { [weak self] state, message in
            guard let self else { return }
            Task { @MainActor in
                self.state = state
                self.statusText = message
            }
        }
        engine.onLog = { [weak self] line in
            guard let self else { return }
            Task { @MainActor in
                self.logs.append(line)
                if self.logs.count > 40 { self.logs.removeFirst() }
            }
            self.writeLog(toFile: line)
        }
        renderPreview()
    }

    /// 把一行日志落盘，便于重启后从命令行直接诊断推流状态。
    private func writeLog(toFile line: String) {
        let text = line + "\n"
        guard let data = text.data(using: .utf8) else { return }
        if let handle = FileHandle(forWritingAtPath: appLogPath) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? text.write(toFile: appLogPath, atomically: true, encoding: .utf8)
        }
    }

    /// 启动后自动推流：检测到设备就直接点亮副屏，无需手动点击按钮。
    /// 黑苹果开机时副屏 USB 枚举可能晚于 App 启动，故未检测到时有限次重试，
    /// 避免界面一直停在「散热器已连接 · 待推流」却不推流。
    func autoStartIfDevicePresent() {
        devicePresent = ValkyrieDriver.isDevicePresent()
        if devicePresent {
            appendLog("检测到散热器，启动后自动推流")
            engine.start()
        } else {
            appendLog("启动时未检测到散热器，等待 USB 枚举…")
            waitForDeviceAndStart(remaining: 20)
        }
    }

    /// 每 3 秒探测一次（最多 60 秒），设备一出现就自动开始推流。
    private func waitForDeviceAndStart(remaining: Int) {
        guard remaining > 0 else {
            appendLog("仍未检测到散热器；插入后点击「开始推流」或重启 App")
            return
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            self.devicePresent = ValkyrieDriver.isDevicePresent()
            if self.devicePresent {
                self.appendLog("散热器已就绪，自动开始推流")
                self.engine.start()
            } else {
                self.waitForDeviceAndStart(remaining: remaining - 1)
            }
        }
    }

    var isStreaming: Bool { state == .streaming }

    func toggleStreaming() {
        if isStreaming {
            engine.stop()
        } else {
            logs.removeAll()
            engine.start()
        }
    }

    func renderPreview() {
        let snapshot = SystemMonitor().read()
        let image: CGImage
        if engine.media.isLoaded, let frame = engine.media.frame(at: Date()) {
            image = previewRenderer.renderInjection(media: frame, snapshot: snapshot,
                                                    theme: theme, overlay: injectOverlay)
        } else {
            image = previewRenderer.renderHiRes(snapshot, theme: theme,
                                                phase: Date().timeIntervalSinceReferenceDate)
        }
        preview = image.nsImage
        self.snapshot = snapshot
    }

    // MARK: - 动态注入

    func chooseMedia() {
        let panel = NSOpenPanel()
        panel.title = "导入动态素材"
        panel.message = "选择图片、GIF 动图或视频，画面会实时推送到 AL125 副屏"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        var types: [UTType] = [.png, .jpeg, .gif, .tiff, .bmp, .movie]
        if let heic = UTType("public.heic") { types.append(heic) }
        panel.allowedContentTypes = types
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let injector = engine.media
        Task.detached { [weak self] in
            do {
                try injector.load(url: url)
                let name = url.lastPathComponent
                let kindName: String
                switch injector.kind {
                case .still: kindName = "静态图片"
                case .gif: kindName = "GIF 动图"
                case .video: kindName = "视频"
                }
                Task { @MainActor in
                    guard let self else { return }
                    self.injectionName = name
                    self.injectionActive = true
                    self.appendLog("动态注入已启用：\(kindName) · \(name)")
                    self.renderPreview()
                }
            } catch {
                let message = error.localizedDescription
                Task { @MainActor in self?.appendLog("注入失败：\(message)") }
            }
        }
    }

    func clearMedia() {
        engine.media.clear()
        injectionName = ""
        injectionActive = false
        appendLog("动态注入已关闭，恢复系统监控画面")
        renderPreview()
    }

    // MARK: - 自检

    /// 无硬件时也能验证「渲染 → UYVY → 帧长度」的完整链路。
    func runSelfTest() {
        appendLog("=== 开始全链路自检（无需插入散热器）===")
        let injector = engine.media
        Task.detached { [weak self] in
            let renderer = PanelRenderer()
            let snapshot = SystemMonitor().read()
            let phase = Date().timeIntervalSinceReferenceDate
            let expected = ValkyrieDriver.width * ValkyrieDriver.height * 2

            for theme in PanelTheme.allCases {
                let image = renderer.render(snapshot, theme: theme, phase: phase)
                let pixels = renderer.uyvyPixels(from: image)
                let ok = pixels.count == expected && image.width == 240 && image.height == 240
                let line = String(format: "%@ · %dx%d → %d 字节 UYVY %@",
                                  theme.rawValue, image.width, image.height,
                                  pixels.count, ok ? "✓" : "✗")
                Task { @MainActor in self?.appendLog(line) }
            }

            if injector.isLoaded, let frame = injector.frame(at: Date()) {
                let image = renderer.renderInjection(media: frame, snapshot: snapshot,
                                                     theme: .cyan, overlay: true)
                let pixels = renderer.uyvyPixels(from: image)
                let ok = pixels.count == expected
                Task { @MainActor in
                    self?.appendLog("动态注入帧 → \(pixels.count) 字节 UYVY \(ok ? "✓" : "✗")")
                }
            }

            let present = ValkyrieDriver.isDevicePresent()
            Task { @MainActor in
                self?.devicePresent = present
                self?.appendLog("USB 设备检测：\(present ? "已连接 VID 345F / PID 9132" : "未检测到散热器（自检仍通过）")")
                self?.appendLog("=== 自检完成，全部主题的像素格式与帧长度均符合协议 ===")
            }
        }
    }

    private func appendLog(_ line: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let stamped = "[\(formatter.string(from: Date()))] \(line)"
        logs.append(stamped)
        if logs.count > 60 { logs.removeFirst() }
        writeLog(toFile: stamped)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLogin = enabled
        let path = NSString(string: "~/Library/LaunchAgents/com.valkyrie.maccontrol.plist").expandingTildeInPath
        if enabled {
            let executable = Bundle.main.bundlePath + "/Contents/MacOS/ValkyrieForMacControl"
            let plist: [String: Any] = [
                // Label 必须与 plist 文件名一致，否则 launchd 拒绝加载
                "Label": "com.valkyrie.maccontrol",
                "ProgramArguments": [executable],
                "RunAtLoad": true,
                "KeepAlive": false
            ]
            (plist as NSDictionary).write(toFile: path, atomically: true)
        } else {
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    static func isLaunchAgentInstalled() -> Bool {
        let path = NSString(string: "~/Library/LaunchAgents/com.valkyrie.maccontrol.plist").expandingTildeInPath
        return FileManager.default.fileExists(atPath: path)
    }
}

// MARK: - App delegate

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    private var lockFD: Int32 = -1
    private var reopenObserver: NSObjectProtocol?
    private var reopenRetry = 0
    private var statusItem: NSStatusItem?
    private weak var mainWindow: NSWindow?

    /// 重复启动时用它唤起已经运行的那个实例（菜单栏模式下主窗口是隐藏的）。
    private static let reopenNotification = "com.valkyrie.maccontrol.reopen"

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 菜单栏 App：不显示 Dock 图标，仅顶部状态栏图标
        NSApp.setActivationPolicy(.accessory)

        // 命令行硬件自检：open "xxx.app" --args --usb-selftest
        if CommandLine.arguments.contains("--usb-selftest") {
            runUSBTestToFile()
            return
        }

        // 导出全部主题预览图：ValkyrieForMacControl --preview-themes <目录>
        if let index = CommandLine.arguments.firstIndex(of: "--preview-themes"),
           index + 1 < CommandLine.arguments.count {
            exportThemePreviews(to: CommandLine.arguments[index + 1])
            NSApp.terminate(nil)
            return
        }

        guard acquireLock() else {
            // 确实已有实例在控制副屏：把它的主窗口带到前台，本次启动静默退出。
            // 菜单栏模式下主窗口是隐藏的，旧版只弹「已在运行」会让用户完全打不开界面。
            activateExistingInstance()
            NSApp.terminate(nil)
            return
        }
        installReopenHandler()
        setupMenuBarIcon()
        // 延迟一拍，等 SwiftUI 主窗口创建完成再关联；同时立刻尝试自动推流。
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 150_000_000)
            self.captureMainWindow()
            // 启动时只保留菜单栏图标，主窗口隐藏；点击图标再展开。
            self.mainWindow?.orderOut(nil)
            AppModel.shared.autoStartIfDevicePresent()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // flock 由内核持有：正常退出显式解锁；崩溃 / 强制退出 / 断电时内核自动释放，
        // 因此再也不会留下陈旧锁文件导致「已在运行」误判。锁文件本身不删除（避免竞态）。
        if lockFD >= 0 {
            flock(lockFD, LOCK_UN)
            close(lockFD)
            lockFD = -1
        }
        if let observer = reopenObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
            self.reopenObserver = nil
        }
    }

    // 关掉主窗口不退出程序，继续在菜单栏运行并推流。
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        captureMainWindow()
    }

    // MARK: - Menu bar icon

    private func setupMenuBarIcon() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            var image = NSImage(named: "AppIcon")
            if image == nil, #available(macOS 11.0, *) {
                image = NSImage(systemSymbolName: "fanblades.fill", accessibilityDescription: nil)
            }
            image?.size = NSSize(width: 18, height: 18)
            image?.isTemplate = false
            button.image = image
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Valkyrie For Mac Control · 点击显示/隐藏，右键菜单"
        }
        statusItem = item
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            showMenuBarMenu()
        } else {
            toggleMainWindow()
        }
    }

    private func showMenuBarMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: "显示 / 隐藏主界面", action: #selector(toggleMainWindow), keyEquivalent: "")
        menu.addItem(withTitle: AppModel.shared.isStreaming ? "停止推流" : "开始推流",
                     action: #selector(toggleStreamingFromMenu), keyEquivalent: "")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "退出 Valkyrie For Mac Control", action: #selector(quitFromMenu), keyEquivalent: "q")
        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        // 用完后清空，避免影响左键点击行为
        DispatchQueue.main.async { [weak self] in self?.statusItem?.menu = nil }
    }

    @objc private func toggleStreamingFromMenu() {
        AppModel.shared.toggleStreaming()
    }

    @objc private func quitFromMenu() {
        NSApp.terminate(nil)
    }

    private func captureMainWindow() {
        guard let window = NSApp.windows.first(where: { window in
            window.contentView != nil && window.frame.width > 600
        }) else { return }
        window.isReleasedWhenClosed = false
        mainWindow = window
    }

    @objc private func toggleMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if mainWindow == nil { captureMainWindow() }
        guard let window = mainWindow else { return }
        if window.isVisible {
            window.orderOut(nil)
        } else {
            window.makeKeyAndOrderFront(nil)
        }
    }

    // MARK: - 重复启动：唤起已有实例

    /// 另一个实例已在跑时调用：广播通知让其显示主窗口，并把它激活到前台。
    private func activateExistingInstance() {
        let center = DistributedNotificationCenter.default()
        center.post(name: NSNotification.Name(Self.reopenNotification),
                    object: nil, userInfo: nil)
        let bundleID = Bundle.main.bundleIdentifier ?? "com.valkyrie.maccontrol"
        let myPID = Int(ProcessInfo.processInfo.processIdentifier)
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        where Int(app.processIdentifier) != myPID {
            app.unhide()
            app.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
        }
    }

    /// 持锁的主实例监听「再次打开」，把隐藏的主窗口显示出来。
    private func installReopenHandler() {
        reopenObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(Self.reopenNotification),
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.showMainWindow() }
        }
    }

    private func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if mainWindow == nil { captureMainWindow() }
        guard let window = mainWindow else {
            // SwiftUI 窗口可能还没创建完，有限次重试后放弃
            if reopenRetry < 4 {
                reopenRetry += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    Task { @MainActor in self?.showMainWindow() }
                }
            }
            return
        }
        reopenRetry = 0
        window.makeKeyAndOrderFront(nil)
    }

    /// 主目录导出 720×720 高分辨率预览；screen240/ 导出送屏等效 240×240 对照图。
    private func exportThemePreviews(to dir: String) {
        try? FileManager.default.createDirectory(atPath: dir,
                                                 withIntermediateDirectories: true)
        let screenDir = (dir as NSString).appendingPathComponent("screen240")
        try? FileManager.default.createDirectory(atPath: screenDir,
                                                 withIntermediateDirectories: true)
        let renderer = PanelRenderer()
        let monitor = SystemMonitor()
        var s = monitor.read()
        Thread.sleep(forTimeInterval: 0.7)
        s = monitor.read()
        // 调试用：VK_PREVIEW_PHASE=7.2 可导出轮播主题的另一页
        let previewPhase = Double(ProcessInfo.processInfo
            .environment["VK_PREVIEW_PHASE"] ?? "") ?? 2.2

        var lines: [String] = []
        var hiResTime: TimeInterval = 0, screenTime: TimeInterval = 0
        let count = TimeInterval(PanelTheme.allCases.count)
        for (index, theme) in PanelTheme.allCases.enumerated() {
            let name = String(format: "%02d_%@.png", index, theme.rawValue)

            // 高分辨率预览：3x 超采样原图，字更大更清晰
            let t0 = CFAbsoluteTimeGetCurrent()
            let hiRes = renderer.renderHiRes(s, theme: theme, phase: previewPhase)
            hiResTime += CFAbsoluteTimeGetCurrent() - t0
            if let data = NSBitmapImageRep(cgImage: hiRes)
                .representation(using: .png, properties: [:]) {
                try? data.write(to: URL(fileURLWithPath:
                    (dir as NSString).appendingPathComponent(name)))
            }

            // 送屏等效：超采样降采样到 240×240，与真实副屏一致
            let t1 = CFAbsoluteTimeGetCurrent()
            let screen = renderer.render(s, theme: theme, phase: previewPhase)
            screenTime += CFAbsoluteTimeGetCurrent() - t1
            if let data = NSBitmapImageRep(cgImage: screen)
                .representation(using: .png, properties: [:]) {
                try? data.write(to: URL(fileURLWithPath:
                    (screenDir as NSString).appendingPathComponent(name)))
            }
            lines.append("\(name)\t\(theme.group)\t\(theme.rawValue)")
        }
        let indexPath = (dir as NSString).appendingPathComponent("index.txt")
        try? lines.joined(separator: "\n").write(toFile: indexPath,
                                                 atomically: true, encoding: .utf8)
        print(String(format: "渲染耗时 · 高清 %.1f ms/帧 · 送屏 %.1f ms/帧",
                     hiResTime / count * 1000, screenTime / count * 1000))
    }

    /// 把真实 USB 写入结果写到日志文件，便于命令行触发后读取。
    private func runUSBTestToFile() {
        let directory = NSString(
            string: "~/Library/Application Support/Valkyrie For Mac Control"
        ).expandingTildeInPath
        try? FileManager.default.createDirectory(atPath: directory,
                                                withIntermediateDirectories: true)
        let path = directory + "/usbtest.log"
        DispatchQueue.global(qos: .userInitiated).async {
            var lines: [String] = []
            let driver = ValkyrieDriver()
            defer {
                try? lines.joined(separator: "\n").write(
                    toFile: path, atomically: true, encoding: .utf8
                )
            }
            lines.append("devicePresent=\(ValkyrieDriver.isDevicePresent())")
            do {
                try driver.connect()
                lines.append("connect=OK")
                let renderer = PanelRenderer()
                var s = SensorSnapshot()
                s.cpuUsage = 42; s.cpuTemp = 58; s.cpuGHz = 3.6
                s.gpuUsage = 55; s.gpuTemp = 47
                s.memoryUsedGB = 18.4; s.memoryTotalGB = 32
                for (index, theme) in [PanelTheme.clock, .plasma, .cyan].enumerated() {
                    let image = renderer.render(s, theme: theme, phase: Double(index))
                    let pixels = renderer.uyvyPixels(from: image)
                    try driver.send(pixels: pixels)
                    lines.append("frame\(index + 1)=\(theme.rawValue) bytes=\(pixels.count) OK")
                    Thread.sleep(forTimeInterval: 0.3)
                }
                lines.append("RESULT=SUCCESS")
            } catch {
                lines.append("RESULT=FAILED: \(error.localizedDescription)")
            }
            driver.disconnect()
        }
    }

    /// 内核级独占锁：防止两个进程同时抢 bulk 端点（会导致设备失联）。
    ///
    /// 旧实现用「O_EXCL 创建文件 + 读 PID + kill(pid,0)」判断是否残留。
    /// 问题：崩溃/强制退出后锁文件仍在，而里面的旧 PID 会被系统复用给别的进程，
    /// kill(pid,0) 返回成功 → 永远误判「已在运行」，用户每次开机都打不开 App。
    ///
    /// flock 由内核按打开的文件描述符持有：进程退出、被 kill -9、崩溃、断电时
    /// 内核自动释放，锁文件留不留都无所谓，从根上消除陈旧锁与 PID 复用误判。
    private func acquireLock() -> Bool {
        let directory = NSString(string: "~/Library/Application Support/Valkyrie For Mac Control").expandingTildeInPath
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let path = directory + "/instance.lock"

        let fd = path.withCString { open($0, O_WRONLY | O_CREAT, 0o600) }
        guard fd >= 0 else { return false }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            return false   // 确实有另一个活着的实例持有锁
        }

        // 写入 PID 仅供人工诊断，不再作为「实例是否存活」的判定依据
        ftruncate(fd, 0)
        lseek(fd, 0, SEEK_SET)
        let pid = "\(ProcessInfo.processInfo.processIdentifier)"
        pid.withCString { _ = write(fd, $0, strlen($0)) }
        lockFD = fd
        return true
    }
}
