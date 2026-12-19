import SwiftUI
import AppKit
import ServiceManagement
import ServiceKit
import TimeCore
import Darwin

@MainActor final class AppModel: ObservableObject {
    @Published var status: ServiceStatus?
    @Published var draft = Configuration()
    @Published var message = ""
    @Published var busy = false
    @Published var session: String?
    @Published var showAuthentication = false
    @Published var selectedPage = "概览"
    @Published var recordingKey = false
    @Published var preview: Bool
    private let backend: Backend
    private let observer = SessionObserver()
    private var task: Task<Void, Never>?
    private var draftBase: Configuration?
    var statusChanged: ((ServiceStatus) -> Void)?
    var displayNotice: ((String, Bool) -> Void)?
    var displayTelegramNote: ((TelegramNote) -> Void)?
    var updateRestriction: ((ServiceStatus) -> Void)?
    var restrictionVisible: () -> Bool = { false }
    var isManager: Bool { session != nil }
    var settingsChangedExternally: Bool {
        guard let draftBase, let status else { return false }
        return draftBase != status.configuration
    }
    init(preview: Bool, directory: URL? = nil) throws {
        self.preview = preview; backend = try Backend(preview: preview, directory: directory)
        observer.onWake = { [weak self] in
            do { try HotKeyManager.shared.restoreRegistration() }
            catch { self?.message = error.localizedDescription }
        }
    }
    func start() {
        backend.start()
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }
    private func request(_ operation: String) -> Request { Request(operation, session: session) }
    private func accept(_ response: Response) {
        if let status = response.status {
            self.status = status
            statusChanged?(status)
            if !status.managementAuthorized { session = nil }
            if draftBase != status.configuration && (draftBase == nil || draftBase == draft) {
                loadSettings(status.configuration)
            }
            do { try HotKeyManager.shared.replace(status.configuration.hotKey) } catch { message = error.localizedDescription }
            if status.configuration.targetUID == getuid() { updateRestriction?(status) }
            for notice in status.evaluation.notices { displayNotice?(notice, status.configuration.sound) }
            if let note = status.telegramNotes?.last, let displayTelegramNote {
                let key = preview ? "previewTelegramNote" : "lastTelegramNote"
                if UserDefaults.standard.string(forKey: key) != note.id.uuidString {
                    UserDefaults.standard.set(note.id.uuidString, forKey: key)
                    displayTelegramNote(note)
                }
            }
        }
        if let session = response.session { self.session = session }
    }
    private func loadSettings(_ configuration: Configuration) {
        draftBase = configuration
        draft = configuration
    }
    func reloadSettings() {
        if let status { loadSettings(status.configuration); message = "已载入当前设置" }
    }
    func refresh() async {
        do {
            var r = request("status")
            if let status, status.configured, status.configuration.targetUID == getuid() {
                r.operation = "observe"; r.observation = observer.sample(restricted: restrictionVisible()); r.enforcementVisible = restrictionVisible()
            }
            accept(try await backend.send(r))
        } catch { message = error.localizedDescription }
    }
    @discardableResult func authenticate(password: String, confirmation: String) async -> Bool {
        await perform {
            var grant: SystemAuthorization.Grant?
            defer { withExtendedLifetime(grant) {} }
            var r = Request(self.status?.configured == true ? "login" : "setup")
            r.password = password
            if r.operation == "setup" {
                guard password == confirmation else { throw CoreError.invalid("两次密码不一致") }
                var config = self.draft; config.targetUID = getuid(); config.enabled = false; try config.validate()
                r.configuration = config
                if !self.preview { grant = try SystemAuthorization.obtain(); r.authorization = grant?.externalForm }
            }
            let response = try await self.backend.send(r)
            self.accept(response)
            if let saved = response.status { self.loadSettings(saved.configuration) }
            self.showAuthentication = false
            self.message = "管理验证成功"
        }
    }
    func lockManagement() {
        let r = request("logout"); session = nil
        Task { _ = try? await backend.send(r) }
    }
    func saveConfiguration() async {
        await perform {
            try self.draft.validate()
            let previous = self.status?.configuration.hotKey ?? HotKey()
            try HotKeyManager.shared.replace(self.draft.hotKey)
            do {
                var submitted = self.draft
                if let status = self.status { submitted.targetUID = status.configuration.targetUID }
                var r = self.request("configure"); r.configuration = submitted
                r.expectedConfiguration = self.draftBase
                let response = try await self.backend.send(r)
                self.accept(response)
                if let saved = response.status {
                    self.loadSettings(saved.configuration)
                    self.message = saved.configuration.enabled
                        ? "设置已保存。\(saved.todaySchedule.status)。当前轮次沿用原使用/休息时长。"
                        : "设置已保存，但时间管控尚未启用。请打开“启用时间管控”并保存。"
                }
            } catch { try? HotKeyManager.shared.replace(previous); throw error }
        }
    }
    func control(_ control: Control) async {
        await perform {
            var r = self.request("control"); r.control = control
            self.accept(try await self.backend.send(r)); self.message = "\(TimeEngine.controlName(control))已保存"
        }
    }
    @discardableResult func saveReminderMinutes(_ minutes: [Int]) async -> Bool {
        await perform {
            var request = self.request("configureReminders")
            request.reminderMinutes = minutes
            request.expectedConfiguration = self.status?.configuration
            let response = try await self.backend.send(request)
            self.accept(response)
            guard let saved = response.status else { return }
            self.draftBase?.reminderMinutes = saved.configuration.reminderMinutes
            self.draft.reminderMinutes = saved.configuration.reminderMinutes
            self.message = "提醒时间已生效。"
        }
    }
    func setupTelegram(token: String, dedicated: Bool) async -> Bool {
        await perform {
            var r = self.request("telegramSetup"); r.token = token; r.dedicatedBot = dedicated
            let response = try await self.backend.send(r); self.accept(response); self.message = response.message
        }
    }
    func sendTelegramMessage(_ text: String) async -> Bool {
        await perform {
            var request = self.request("sendTelegramMessage")
            request.messageText = text
            self.message = try await self.backend.send(request).message
        }
    }
    func bindingStart() async { await simple("bindingStart") }
    func bindingConfirm(_ id: Int64) async {
        await perform { var r = self.request("bindingConfirm"); r.candidateID = id; self.accept(try await self.backend.send(r)) }
    }
    func simple(_ operation: String) async {
        await perform { let response = try await self.backend.send(self.request(operation)); self.accept(response); self.message = response.message }
    }
    func resetPassword(_ password: String) async {
        await perform {
            var grant: SystemAuthorization.Grant?
            defer { withExtendedLifetime(grant) {} }
            var r = Request("resetPassword"); r.password = password
            if !self.preview { grant = try SystemAuthorization.obtain(); r.authorization = grant?.externalForm }
            let result = try await self.backend.send(r); self.session = nil; self.message = result.message
        }
    }
    func installServices() {
        do {
            if FileManager.default.fileExists(atPath: "/Library/LaunchDaemons/com.leo.mactime.daemon.plist") {
                message = "本地后台服务已安装。请检查系统登录项是否允许后台运行，退出登录后重新登录；仍无法连接时请重新运行本地安装包。"
                return
            }
            guard Signing.teamID() != nil else { throw CoreError.invalid("请先运行 MacTime-Local.pkg 本地安装包，无需付费证书；安装后退出登录并重新登录") }
            guard Bundle.main.bundleURL.path.hasPrefix("/Applications/") else { throw CoreError.invalid("请先把应用复制到“应用程序”目录") }
            try ProtectedInstallation.validate(Bundle.main.bundleURL)
            try SMAppService.daemon(plistName: Identity.daemonPlist).register()
            try SMAppService.agent(plistName: Identity.agentPlist).register()
            SMAppService.openSystemSettingsLoginItems()
            message = "请在系统设置批准 MacTime 后台项目，然后返回完成设置"
        } catch { message = error.localizedDescription }
    }
    func launchPreview() {
        let options = NSWorkspace.OpenConfiguration(); options.arguments = ["--preview"]; options.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: options) { _, error in
            Task { @MainActor in
                if let error { self.message = error.localizedDescription }
                else { NSApp.terminate(nil) }
            }
        }
    }
    func addApplication() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.application]; panel.allowsMultipleSelection = true; panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier, !Configuration.protectedApps.contains(id), !draft.apps.contains(where: { $0.id == id }) else { continue }
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? url.deletingPathExtension().lastPathComponent
            draft.apps.append(AppRule(id: id, name: name))
        }
    }
    func previewNotice() { displayNotice?("还有 3 分钟进入强制休息。请保存文件，本次需休息 15 分钟。", draft.sound) }
    @discardableResult private func perform(_ action: () async throws -> Void) async -> Bool {
        guard !busy else { return false }; busy = true; defer { busy = false }
        do { try await action(); return true } catch {
            message = error.localizedDescription
            if message.contains("重新输入管理密码") { session = nil; showAuthentication = true }
            return false
        }
    }
}
