import Foundation
import TimeCore

struct TelegramUser: Decodable { let id: Int64; let first_name: String; let username: String? }
struct TelegramChat: Decodable { let id: Int64; let type: String }
struct TelegramMessage: Decodable {
    let message_id: Int64; let from: TelegramUser?; let chat: TelegramChat; let date: Double
    let text: String?; let forward_origin: ForwardOrigin?
    struct ForwardOrigin: Decodable { let type: String }
}
struct TelegramCallback: Decodable { let id: String; let from: TelegramUser; let message: TelegramMessage?; let data: String? }
struct TelegramUpdate: Decodable { let update_id: Int64; let message: TelegramMessage?; let callback_query: TelegramCallback? }
typealias TelegramReply = (_ chat: Int64, _ text: String, _ buttons: [[(String, String)]]) -> Void

enum TelegramNoteText {
    static func validate(_ text: String?) throws -> String {
        let value = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 1000, value.utf16.count <= 3000 else {
            throw CoreError.invalid("请输入 1–1000 字的文字消息。")
        }
        return value
    }
}
struct BotIdentity: Decodable { let username: String; let id: Int64 }
struct WebhookInfo: Decodable { let url: String }
struct APIEnvelope<T: Decodable>: Decodable { let ok: Bool; let result: T?; let error_code: Int?; let parameters: Retry?; struct Retry: Decodable { let retry_after: Int? } }

/// A token is only ever sent to Telegram's fixed HTTPS host, never printed or included in an error.
final class TelegramAPI {
    let token: String
    let session: URLSession
    convenience init(token: String, proxy: ProxySettings) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 40; config.timeoutIntervalForResource = 45
        switch proxy.mode {
        case "direct": config.connectionProxyDictionary = [:]
        case "http": config.connectionProxyDictionary = ["HTTPEnable": 1, "HTTPProxy": proxy.host, "HTTPPort": proxy.port, "HTTPSEnable": 1, "HTTPSProxy": proxy.host, "HTTPSPort": proxy.port]
        default: break
        }
        self.init(token: token, session: URLSession(configuration: config))
    }
    init(token: String, session: URLSession) {
        self.token = token
        self.session = session
    }
    func call<T: Decodable>(_ method: String, _ parameters: [String: Any] = [:], as: T.Type) async throws -> T {
        guard let url = URL(string: "https://api.telegram.org/bot\(token)/\(method)") else { throw CoreError.invalid("Token 格式不正确") }
        var request = URLRequest(url: url); request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: parameters)
        do {
            let (data, _) = try await session.data(for: request)
            let result = try JSONDecoder().decode(APIEnvelope<T>.self, from: data)
            if let retry = result.parameters?.retry_after { throw CoreError.invalid("Telegram 限流，请在 \(retry) 秒后重试") }
            guard result.ok, let value = result.result else {
                switch result.error_code {
                case 401, 404: throw CoreError.invalid("Token 无效或已撤销")
                case 409: throw CoreError.invalid("机器人被其他程序占用，请使用专用机器人")
                case 403: throw CoreError.invalid("请先在手机开始私聊，并取消屏蔽机器人")
                default: throw CoreError.invalid("Telegram 返回错误，请稍后重试")
                }
            }
            return value
        } catch let error as CoreError { throw error }
        catch is CancellationError { throw CancellationError() }
        catch { throw CoreError.invalid("无法连接 Telegram，请检查网络和后台代理") }
    }
    func send(chat: Int64, text: String, buttons: [[(String, String)]] = []) async throws {
        var parameters: [String: Any] = ["chat_id": chat, "text": text]
        if !buttons.isEmpty { parameters["reply_markup"] = ["inline_keyboard": buttons.map { $0.map { ["text": $0.0, "callback_data": $0.1] } }] }
        struct Sent: Decodable { let message_id: Int64 }
        _ = try await call("sendMessage", parameters, as: Sent.self)
    }
    func answer(_ id: String, text: String = "") async {
        _ = try? await call("answerCallbackQuery", ["callback_query_id": id, "text": text], as: Bool.self)
    }
}

struct PendingRemoteAction {
    let expires: Date
    let userID: Int64
    let operation: RemoteOperation
    let generation: String
}

enum RemoteOperation {
    case control(Control, day: String? = nil)
    case configuration(Configuration, expected: Configuration, description: String)
}

enum RemoteParser {
    static func seconds(_ value: String?) throws -> Double {
        guard let value, let unit = value.last, ["m", "h"].contains(unit),
              let number = Double(value.dropLast()), number.isFinite, number > 0 else { throw CoreError.invalid("请填写时长，例如 30m 或 2h") }
        let result = number * (unit == "h" ? 3600 : 60)
        guard result <= 7 * 86400 else { throw CoreError.invalid("时长最多 7 天") }; return result
    }
    static func parse(_ text: String, configuration: Configuration, now: Date) throws -> (Control?, Bool) {
        let parts = text.split(separator: " ").map(String.init)
        guard let command = parts.first else { return (nil, false) }
        let argument = parts.count > 1 ? parts[1] : nil
        switch command {
        case "/lock": return (.lock(seconds: try argument.map { try seconds($0) }), argument == nil)
        case "/lockuntil":
            guard parts.count == 3 else { throw CoreError.invalid("示例：/lockuntil 2026-11-01 08:00（设备时区）") }
            let f = DateFormatter(); f.calendar = configuration.calendar; f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = configuration.calendar.timeZone; f.dateFormat = "yyyy-MM-dd HH:mm"; f.isLenient = false
            let source = "\(parts[1]) \(parts[2])"
            guard let date = f.date(from: source), f.string(from: date) == source, date > now else { throw CoreError.invalid("日期无效或已过去") }
            return (.lockUntil(date), true)
        case "/lockin": return (.lockIn(try seconds(argument)), false)
        case "/cancellock": return (.cancelScheduled, false)
        case "/unlock": return (.unlock, false)
        case "/addtime": return (.addTime(try seconds(argument)), false)
        case "/reducetime":
            guard parts.count == 2 else { throw CoreError.invalid("示例：/reducetime 30m") }
            return (.reduceTime(try seconds(argument)), true)
        case "/allow": return (.allow(try seconds(argument), apps: false, remote: true), true)
        case "/skipbreak": return (.skipBreak, true)
        case "/pause": return (.pause(try seconds(argument)), true)
        case "/resume": return (.resume, false)
        case "/disable": return (.disable, true)
        default: return (nil, false)
        }
    }
}
