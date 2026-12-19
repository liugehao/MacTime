import AppKit
import SwiftUI
import TimeCore

final class StatusHoverView: NSView {
    var onEnter: (() -> Void)?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { onEnter?() }
}

private struct StatusMenuButtonStyle: ButtonStyle {
    func makeBody(configuration: ButtonStyleConfiguration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background {
                    if isEnabled && (isHovered || configuration.isPressed) {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(Color.accentColor.opacity(configuration.isPressed ? 0.24 : 0.16))
                    }
                }
                .contentShape(Rectangle())
                .foregroundStyle(isEnabled ? Color.primary : Color.secondary)
                .onHover { isHovered = $0 }
        }
    }
}

struct UsagePopView: View {
    static let floatingContentSize = NSSize(width: 186, height: 90)
    private static let transparencyKey = "usagePopTransparency"
    private static let transparencyRange = 0.0...0.65

    @ObservedObject var model: AppModel
    @AppStorage(Self.transparencyKey) private var transparency = 0.0
    let showToggle: Bool
    let popEnabled: () -> Bool
    let toggle: () -> Void
    var openMainWindow: () -> Void = {}
    var setOpacity: (Double) -> Void = { _ in }

    static var savedOpacity: Double {
        let stored = UserDefaults.standard.double(forKey: transparencyKey)
        return 1 - min(max(stored, transparencyRange.lowerBound), transparencyRange.upperBound)
    }
    static func remaining(_ s: ServiceStatus) -> (String, String, String) {
        let day = s.state.days[s.configuration.dayKey(s.now)] ?? UsageDay()
        let daily = day.dailyRemaining(for: s.configuration.rule(at: s.now)).map(readableDuration) ?? "不限"
        if let lease = s.state.allowance, lease.until > s.now {
            return (daily, "临时放行", readableDuration(lease.until.timeIntervalSince(s.now)))
        }
        return (daily, "本次剩余", readableDuration(max(0, s.state.cycleWork - s.state.cycleUsed)))
    }
    static func summary(_ s: ServiceStatus) -> String {
        let value = remaining(s)
        return "今日剩余：\(value.0)\n\(value.1)：\(value.2)"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: showToggle ? 13 : 6) {
            if let s = model.status {
                let value = Self.remaining(s)
                HStack { Text("今日剩余").foregroundStyle(.secondary); Spacer(); Text(value.0).monospacedDigit() }
                HStack { Text(value.1).foregroundStyle(.secondary); Spacer(); Text(value.2).monospacedDigit() }
                let rest = Button("主动休息") { Task { await model.simple("beginRest") } }
                Group {
                    if showToggle {
                        rest.buttonStyle(StatusMenuButtonStyle())
                    } else {
                        rest.buttonStyle(.borderedProminent)
                    }
                }.disabled(!s.configured || !s.configuration.enabled || s.state.disabled || s.evaluation.blocked || model.busy)
            } else { Text("正在连接后台服务…").foregroundStyle(.secondary) }
            if showToggle {
                Divider()
                VStack(spacing: 2) {
                    Button("显示主窗口", action: openMainWindow)
                    Button(popEnabled() ? "关闭小浮窗" : "打开小浮窗", action: toggle)
                }.buttonStyle(StatusMenuButtonStyle())
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("浮窗透明度")
                        Spacer()
                        Text(transparency, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: Binding(get: { transparency }, set: { value in
                        transparency = value
                        setOpacity(1 - value)
                    }), in: Self.transparencyRange, step: 0.05) {
                        Text("浮窗透明度")
                    }.labelsHidden()
                }
            }
        }
        .font(.system(size: showToggle ? 13 : 12))
        .controlSize(showToggle ? .regular : .small)
        .padding(.horizontal, showToggle ? 18 : 11)
        .padding(.vertical, showToggle ? 18 : 8)
        .frame(width: showToggle ? 250 : Self.floatingContentSize.width,
               height: showToggle ? nil : Self.floatingContentSize.height)
    }
}
