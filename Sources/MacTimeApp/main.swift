import AppKit
import SwiftUI
import TimeCore
import ServiceKit
import Darwin

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem?
    private var statusPopover = NSPopover()
    private var floatingPanel: NSPanel?
    private var initializedPresentation = false
    private var popEnabled = !UserDefaults.standard.bool(forKey: "hideUsagePop")
    private var model: AppModel?
    private var settings: NSWindow?
    private var restrictionWindows: [NSWindow] = []
    private var toastWindows: [NSWindow] = []
    private var telegramToastWindows: [NSWindow] = []
    private lazy var lockWarning = Bundle.main.url(forResource: "LockWarning", withExtension: "wav")
        .flatMap { NSSound(contentsOf: $0, byReference: false) }
    private var appTerminationRequests: [pid_t: Date] = [:]
    private var screenObserver: NSObjectProtocol?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        do {
            let preview = CommandLine.arguments.contains("--preview")
            let model = try AppModel(preview: preview); self.model = model
            HotKeyManager.shared.onFire = { [weak self] in self?.showSettings() }
            do { try HotKeyManager.shared.replace(HotKey()) } catch { model.message = error.localizedDescription }
            model.displayNotice = { [weak self] text, sound in self?.showNotice(text, sound: sound) }
            model.displayTelegramNote = { [weak self] note in self?.showTelegramNotice(note) }
            model.restrictionVisible = { [weak self] in self?.restrictionWindows.contains(where: \.isVisible) ?? false }
            model.updateRestriction = { [weak self] status in self?.applyRestrictions(status) }
            screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.clearRestrictions(); if let status = self?.model?.status { self?.applyRestrictions(status) } }
            }
            setupStatusItem(model)
            model.statusChanged = { [weak self] status in self?.updateUsagePresentation(status) }
            model.start()
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(showSettingsFromNotification), name: NSNotification.Name(preview ? "com.leo.mactime.preview.showSettings" : "com.leo.mactime.showSettings"), object: String(getuid()))
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                if self?.model?.status == nil { self?.showSettings() }
            }
        } catch {
            let alert = NSAlert(); alert.messageText = "MacTime 无法读取数据"; alert.informativeText = "未清空原有记录。请检查磁盘、权限或由管理员恢复。\n\(error.localizedDescription)"; alert.runModal()
            NSApp.terminate(nil)
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showStatusPopover(); return true }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    @objc private func showSettingsFromNotification() { showStatusPopover() }
    private func setupStatusItem(_ model: AppModel) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "hourglass", accessibilityDescription: "MacTime 时限")
        item.button?.target = self; item.button?.action = #selector(toggleStatusPopover)
        item.button?.toolTip = "MacTime · 正在连接"
        if let button = item.button {
            let hover = StatusHoverView(frame: button.bounds)
            hover.autoresizingMask = [.width, .height]
            hover.onEnter = { [weak self] in self?.showStatusPopover() }
            button.addSubview(hover)
        }
        statusItem = item
        statusPopover.behavior = .transient
        statusPopover.contentSize = NSSize(width: 260, height: 280)
        statusPopover.contentViewController = NSHostingController(rootView: UsagePopView(
            model: model, showToggle: true,
            popEnabled: { [weak self] in self?.popEnabled ?? false },
            toggle: { [weak self] in self?.toggleUsagePop() },
            openMainWindow: { [weak self] in self?.statusPopover.performClose(nil); self?.showSettings() },
            setOpacity: { [weak self] value in self?.floatingPanel?.alphaValue = value }
        ))
    }
    @objc private func toggleStatusPopover() {
        if statusPopover.isShown { statusPopover.performClose(nil) } else { showStatusPopover() }
    }
    private func showStatusPopover() {
        guard let button = statusItem?.button, !statusPopover.isShown else { return }
        statusPopover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }
    private func toggleUsagePop() {
        popEnabled.toggle()
        UserDefaults.standard.set(!popEnabled, forKey: "hideUsagePop")
        statusPopover.performClose(nil)
        if let status = model?.status { updateUsagePresentation(status) }
    }
    private func updateUsagePresentation(_ status: ServiceStatus) {
        statusItem?.button?.toolTip = UsagePopView.summary(status)
        if !initializedPresentation {
            initializedPresentation = true
            if !status.configured { showSettings() }
        }
        guard popEnabled, status.configured, !status.evaluation.blocked else {
            floatingPanel?.orderOut(nil); return
        }
        if floatingPanel == nil, let model {
            let contentRect = NSRect(origin: .zero, size: UsagePopView.floatingContentSize)
            let panel = NSPanel(contentRect: contentRect, styleMask: [.titled, .nonactivatingPanel, .utilityWindow], backing: .buffered, defer: false)
            panel.title = "MacTime"; panel.level = .floating
            panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false
            panel.isMovableByWindowBackground = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.alphaValue = UsagePopView.savedOpacity
            panel.contentView = NSHostingView(rootView: UsagePopView(model: model, showToggle: false, popEnabled: { true }, toggle: {}))
            let frameSize = panel.frameRect(forContentRect: contentRect).size
            if panel.setFrameUsingName("MacTimeUsagePop") {
                let topLeft = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
                panel.setFrame(NSRect(x: topLeft.x, y: topLeft.y - frameSize.height,
                                      width: frameSize.width, height: frameSize.height), display: false)
            } else if let screen = NSScreen.main {
                panel.setFrameTopLeftPoint(NSPoint(x: screen.visibleFrame.maxX - frameSize.width - 25,
                                                   y: screen.visibleFrame.maxY - 52))
            }
            panel.setFrameAutosaveName("MacTimeUsagePop")
            floatingPanel = panel
        }
        floatingPanel?.orderFrontRegardless()
    }
    func showSettings() {
        guard let model else { return }
        if settings == nil {
            let window = SettingsWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 740), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "MacTime · 时间管理"; window.isReleasedWhenClosed = false; window.delegate = self
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.contentView = NSHostingView(rootView: SettingsView(model: model)); window.center(); settings = window
        }
        settings?.level = restrictionWindows.isEmpty ? .normal : NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        NSApp.activate(ignoringOtherApps: true); settings?.makeKeyAndOrderFront(nil)
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { sender.orderOut(nil); model?.lockManagement(); return false }
    private func showMessages() {
        model?.selectedPage = "消息"
        showSettings()
    }
    private func applyRestrictions(_ status: ServiceStatus) {
        if status.evaluation.blocked {
            if restrictionWindows.isEmpty {
                for screen in NSScreen.screens {
                    let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                    window.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
                    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
                    window.isReleasedWhenClosed = false; window.backgroundColor = .black
                    if let model {
                        window.contentView = NSHostingView(rootView: RestrictionView(model: model,
                            openSettings: { [weak self] in self?.showSettings() },
                            openMessages: { [weak self] in self?.showMessages() }))
                    }
                    window.setFrame(screen.frame, display: true); window.orderFrontRegardless(); restrictionWindows.append(window)
                }
                if settings?.isVisible == true { settings?.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2) }
            }
        } else { clearRestrictions() }
        // Only explicitly configured apps owned by this user can be terminated by the session process.
        let blocked = Set(status.evaluation.blockedApps).subtracting(Configuration.protectedApps)
        let running = NSWorkspace.shared.runningApplications
        for app in running {
            guard let id = app.bundleIdentifier, blocked.contains(id), app.processIdentifier != getpid(), !app.isTerminated else { continue }
            if let started = appTerminationRequests[app.processIdentifier] {
                if Date().timeIntervalSince(started) > 5 { app.forceTerminate() }
            } else { appTerminationRequests[app.processIdentifier] = Date(); app.terminate(); showNotice("\(app.localizedName ?? "应用") 今日额度已用完，请保存后退出。", sound: status.configuration.sound) }
        }
        let ids = Set(running.filter { !$0.isTerminated && blocked.contains($0.bundleIdentifier ?? "") }.map(\.processIdentifier))
        appTerminationRequests = appTerminationRequests.filter { ids.contains($0.key) }
    }
    private func clearRestrictions() {
        for window in restrictionWindows { window.orderOut(nil) }; restrictionWindows.removeAll(); settings?.level = .normal
    }
    private func showNotice(_ text: String, sound: Bool) {
        for window in toastWindows { window.orderOut(nil) }; toastWindows.removeAll()
        if sound {
            if let lockWarning {
                if !lockWarning.isPlaying, !lockWarning.play() { NSSound.beep() }
            } else {
                NSSound.beep()
            }
        }
        let level = restrictionWindows.isEmpty ? .statusBar : NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        toastWindows = NSScreen.screens.map { screen in
            showToast(on: screen, offset: 140, level: level) {
                Image(systemName: "clock.badge.exclamationmark").font(.title).foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 7) { Text("MacTime · 时间提醒").font(.headline); Text(text).font(.callout) }
            }
        }
    }
    private func showTelegramNotice(_ note: TelegramNote) {
        if model?.selectedPage == "消息", settings?.isVisible == true { return }
        for window in telegramToastWindows { window.orderOut(nil) }
        telegramToastWindows = NSScreen.screens.map { screen in
            let level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
            return showToast(on: screen, offset: 265, level: level) {
                Image(systemName: "bubble.left.fill").font(.title).foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Telegram 消息").font(.headline)
                    Text(note.text).font(.callout).lineLimit(2)
                    Button("查看消息") { [weak self] in self?.showMessages() }.buttonStyle(.link)
                }
            }
        }
    }
    private func showToast<Content: View>(on screen: NSScreen, offset: CGFloat, level: NSWindow.Level,
                                          @ViewBuilder content: () -> Content) -> NSPanel {
        let frame = NSRect(x: screen.visibleFrame.maxX - 420, y: screen.visibleFrame.maxY - offset, width: 400, height: 120)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = level; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.contentView = NSHostingView(rootView: HStack(alignment: .top, spacing: 14) {
            content()
            Spacer(minLength: 0)
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16)))
        panel.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak panel] in panel?.orderOut(nil) }
        return panel
    }
}

final class SettingsWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

struct RestrictionView: View {
    @ObservedObject var model: AppModel
    let openSettings: () -> Void
    let openMessages: () -> Void
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.055, green: 0.10, blue: 0.19), Color(red: 0.025, green: 0.035, blue: 0.07)], startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 24) {
                Image(systemName: "moon.stars").font(.system(size: 64, weight: .light)).foregroundStyle(.blue.opacity(0.8))
                Text("让眼睛休息一下").font(.system(size: 36, weight: .medium))
                if let s = model.status {
                    ForEach(s.evaluation.reasons) { reason in
                        VStack(spacing: 8) { Text(reason.message).font(.title3); if let seconds = reason.seconds { Text(readableDuration(seconds)).font(.system(size: 42, weight: .light, design: .rounded)).monospacedDigit() } }
                    }
                    if s.state.voluntaryRest == true {
                        Button("结束主动休息，继续使用") { Task { await model.simple("endVoluntaryRest") } }
                            .buttonStyle(.borderedProminent)
                        Text("提前结束不会重置已用时间，仍需遵守额度与使用时段。")
                            .font(.caption).foregroundStyle(.white.opacity(0.6))
                    }
                    if s.state.awaitingContinuation == true {
                        Button("继续使用") { Task { await model.simple("continueUse") } }
                            .buttonStyle(.borderedProminent)
                            .disabled(s.evaluation.reasons.contains { $0.id != "continue" })
                    }
                    Text("\(s.preview ? "开发预览 · " : "")基础限制界面，严格防绕过尚未验收").font(.caption).foregroundStyle(.white.opacity(0.45))
                }
                HStack(spacing: 16) {
                    Button("申请放行 15 分钟") { Task { await model.simple("requestTime") } }
                    if model.status?.remoteAdmin != nil { Button("Telegram 消息", action: openMessages) }
                    Button("管理员设置 · \(model.status?.configuration.hotKey.label ?? "⌃⌥⌘T")", action: openSettings)
                }.buttonStyle(.bordered)
                Text(model.message).font(.caption).foregroundStyle(.white.opacity(0.6)).frame(maxWidth: 600)
            }.padding(50).foregroundStyle(.white)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

if let index = CommandLine.arguments.firstIndex(of: "--render-preview"), CommandLine.arguments.count > index + 1 {
    MainActor.assumeIsolated {
        let application = NSApplication.shared; application.setActivationPolicy(.accessory)
        application.appearance = NSAppearance(named: .aqua)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MacTime-Render-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        do {
            let model = try AppModel(preview: true, directory: directory)
            var configuration = Configuration(); configuration.enabled = true; configuration.targetUID = getuid()
            var state = MachineState(); var day = UsageDay(); day.used = 3720
            state.days[configuration.dayKey(Date())] = day; state.cycleUsed = 1320; state.cycleStarted = true
            model.status = ServiceStatus(configured: true, configuration: configuration, state: state,
                evaluation: TimeEngine(configuration: configuration, state: state).evaluate(at: Date()), now: Date(), preview: true,
                serviceMessage: "开发预览：本地运行，没有系统级防退出保护。", agentHealthy: true)
            model.draft = configuration
            let view = NSHostingView(rootView: SettingsView(model: model))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 740), styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = view; view.frame = NSRect(x: 0, y: 0, width: 1040, height: 740)
            view.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CoreError.invalid("无法渲染预览") }
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let png = rep.representation(using: .png, properties: [:]) else { throw CoreError.invalid("无法保存预览") }
            try png.write(to: URL(fileURLWithPath: CommandLine.arguments[index + 1]))
            print("Rendered settings preview without installing services or enabling control.")
        } catch { fputs("Preview render failed.\n", stderr); exit(1) }
    }
} else if CommandLine.arguments.contains("--diagnose") {
    print("MacTime 0.1.0")
    print("Bundle: \(Bundle.main.bundleIdentifier ?? "unbundled")")
    print("Agent UI: \((Bundle.main.object(forInfoDictionaryKey: "LSUIElement") as? Bool) == true)")
    print("Default hotkey: \(HotKey().label)")
    print("Team signing: \(Signing.teamID() == nil ? "ad-hoc / preview only" : "available")")
    print("Enforcement: basic restriction UI; login denial and tamper resistance require integration acceptance")
} else {
    let background = CommandLine.arguments.contains("--background")
    let lease: InstanceLease
    do { guard let acquired = try InstanceLease(background: background, preview: CommandLine.arguments.contains("--preview")) else { exit(0) }; lease = acquired }
    catch { fputs("MacTime could not open its session lock.\n", stderr); exit(78) }
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        let delegate = AppDelegate(); app.delegate = delegate; app.setActivationPolicy(.accessory); app.run()
        withExtendedLifetime(delegate) {}
    }
    withExtendedLifetime(lease) {}
}
