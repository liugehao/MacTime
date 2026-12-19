import Foundation

@objc public protocol MacTimeServiceProtocol {
    func request(_ data: Data, withReply reply: @escaping (Data) -> Void)
}

public struct RemoteAdmin: Codable, Equatable, Sendable {
    public var userID: Int64
    public var chatID: Int64
    public var name: String
    public init(userID: Int64, chatID: Int64, name: String) { self.userID = userID; self.chatID = chatID; self.name = name }
}

public struct BindingCandidate: Codable, Sendable {
    public var admin: RemoteAdmin
    public var shortCode: String
    public init(admin: RemoteAdmin, shortCode: String) { self.admin = admin; self.shortCode = shortCode }
}

public struct TelegramNote: Codable, Identifiable, Sendable {
    public let id: UUID
    public let receivedAt: Date
    public let text: String
    public init(text: String, receivedAt: Date) {
        id = UUID()
        self.receivedAt = receivedAt
        self.text = text
    }
}

public struct Request: Codable, Sendable {
    public var operation: String
    public var session: String?
    public var password: String?
    public var configuration: Configuration?
    public var reminderMinutes: [Int]?
    public var expectedConfiguration: Configuration?
    public var control: Control?
    public var observation: Observation?
    public var authorization: Data?
    public var token: String?
    public var dedicatedBot: Bool?
    public var candidateID: Int64?
    public var enforcementVisible: Bool?
    public var messageText: String?
    public init(_ operation: String, session: String? = nil) { self.operation = operation; self.session = session }
}

public struct ServiceStatus: Codable, Sendable {
    public var configured: Bool
    public var configuration: Configuration
    public var state: MachineState
    public var evaluation: Evaluation
    public var now: Date
    public var preview: Bool
    public var serviceMessage: String
    public var telegramState: String
    public var botUsername: String?
    public var remoteAdmin: RemoteAdmin?
    public var bindingURL: String?
    public var candidate: BindingCandidate?
    public var agentHealthy: Bool
    public var restrictionVisible: Bool
    public var persistenceHealthy: Bool
    public var managementAuthorized: Bool
    public var telegramNotes: [TelegramNote]?
    public init(configured: Bool, configuration: Configuration, state: MachineState, evaluation: Evaluation, now: Date, preview: Bool,
                serviceMessage: String = "", telegramState: String = "未绑定", botUsername: String? = nil,
                remoteAdmin: RemoteAdmin? = nil, bindingURL: String? = nil, candidate: BindingCandidate? = nil,
                agentHealthy: Bool = false, restrictionVisible: Bool = false, persistenceHealthy: Bool = true, managementAuthorized: Bool = false,
                telegramNotes: [TelegramNote]? = nil) {
        self.configured = configured; self.configuration = configuration; self.state = state; self.evaluation = evaluation; self.now = now
        self.preview = preview; self.serviceMessage = serviceMessage; self.telegramState = telegramState; self.botUsername = botUsername
        self.remoteAdmin = remoteAdmin; self.bindingURL = bindingURL; self.candidate = candidate
        self.agentHealthy = agentHealthy; self.restrictionVisible = restrictionVisible; self.persistenceHealthy = persistenceHealthy
        self.managementAuthorized = managementAuthorized
        self.telegramNotes = telegramNotes
    }
}

public struct Response: Codable, Sendable {
    public var ok: Bool
    public var message: String
    public var status: ServiceStatus?
    public var session: String?
    public init(ok: Bool = true, message: String = "", status: ServiceStatus? = nil, session: String? = nil) {
        self.ok = ok; self.message = message; self.status = status; self.session = session
    }
}

public struct PasswordRecord: Codable, Sendable {
    public var salt: Data
    public var derived: Data
    public var iterations: UInt32
    public init(salt: Data, derived: Data, iterations: UInt32) { self.salt = salt; self.derived = derived; self.iterations = iterations }
}

public struct Snapshot: Codable, Sendable {
    public var version = 1
    public var configuration = Configuration()
    public var state = MachineState()
    public var password: PasswordRecord?
    public var remoteAdmin: RemoteAdmin?
    public var botUsername: String?
    public var lastUpdateID: Int64 = 0
    public var telegramNotes: [TelegramNote]?
    public var savedAt = Date()
    public init() {}
}
