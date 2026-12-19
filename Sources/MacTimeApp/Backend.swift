import Foundation
import ServiceKit
import TimeCore
import Darwin

private final class ReplyGate {
    let lock = NSLock(); var finished = false
    func once(_ body: () -> Void) { lock.lock(); defer { lock.unlock() }; guard !finished else { return }; finished = true; body() }
}

@MainActor final class Backend {
    let preview: Bool
    private let local: ServiceHost?
    private var connection: NSXPCConnection?
    private let peer = UUID().uuidString
    init(preview: Bool, directory: URL? = nil) throws {
        self.preview = preview
        local = preview ? try ServiceHost(preview: true, directory: directory) : nil
    }
    func start() { local?.start() }
    func send(_ request: Request) async throws -> Response {
        let data = try JSONEncoder().encode(request)
        let result: Data = try await withCheckedThrowingContinuation { continuation in
            let gate = ReplyGate()
            let reply: (Data) -> Void = { data in gate.once { continuation.resume(returning: data) } }
            let fail: (Error) -> Void = { error in gate.once { continuation.resume(throwing: error) } }
            if let local { local.request(data, peer: peer, uid: getuid(), reply: reply) }
            else {
                if connection == nil {
                    let requirement: String
                    do { requirement = try Signing.installedRequirement(executable: "MacTimeDaemon") }
                    catch { fail(error); return }
                    let c = NSXPCConnection(machServiceName: Identity.daemon, options: .privileged)
                    c.remoteObjectInterface = NSXPCInterface(with: MacTimeServiceProtocol.self)
                    c.setCodeSigningRequirement(requirement)
                    c.invalidationHandler = { [weak self] in Task { @MainActor in self?.connection = nil } }
                    c.resume(); connection = c
                }
                guard let proxy = connection?.remoteObjectProxyWithErrorHandler({ _ in fail(CoreError.invalid("系统服务未连接，请检查安装与后台授权")) }) as? MacTimeServiceProtocol else {
                    fail(CoreError.invalid("无法连接系统服务")); return
                }
                proxy.request(data, withReply: reply)
            }
            let timeout: TimeInterval
            switch request.operation {
            case "telegramSetup": timeout = 90
            case "sendTelegramMessage": timeout = 50
            default: timeout = 12
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
                fail(CoreError.invalid("服务响应超时，请重试；操作结果请先查看当前状态"))
            }
        }
        let response = try JSONDecoder().decode(Response.self, from: result)
        guard response.ok else { throw CoreError.invalid(response.message) }
        return response
    }
}
