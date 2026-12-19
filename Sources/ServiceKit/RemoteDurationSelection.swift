import Foundation
import TimeCore

struct RemoteDurationSelection {
    static let commands = ["/allow", "/pause", "/addtime", "/reducetime", "/lock", "/lockin"]
    let command: String
    let nonce: String
    let expires: Date
    let generation: String
    func resolve(_ input: String, now: Date, generation: String) throws -> String {
        guard expires > now, self.generation == generation else { throw CoreError.invalid("时长选择已过期，请重新选择命令") }
        var duration = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if duration.hasPrefix("duration:") {
            let parts = duration.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 3, parts[1] == nonce else { throw CoreError.invalid("时长按钮已失效，请重新选择命令") }
            duration = String(parts[2])
        }
        if duration == "forever", command == "/lock" { return command }
        _ = try RemoteParser.seconds(duration)
        return command + " " + duration
    }
}
