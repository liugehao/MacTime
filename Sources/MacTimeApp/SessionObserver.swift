import AppKit
import CoreGraphics
import TimeCore

final class SessionObserver {
    private var sleeping = false
    private var inactive = false
    private var screenLocked = false
    private var tokens: [NSObjectProtocol] = []
    var onWake: (() -> Void)?
    init() {
        let workspace = NSWorkspace.shared.notificationCenter
        tokens.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.sleeping = true })
        tokens.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.sleeping = false; self?.onWake?() })
        tokens.append(workspace.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.inactive = true })
        tokens.append(workspace.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.inactive = false; self?.onWake?() })
        // These distributed notifications are observed, never posted to simulate system locking.
        // Their cross-version behavior is an explicit integration-test item, not a security boundary.
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(self, selector: #selector(locked), name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        distributed.addObserver(self, selector: #selector(unlocked), name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)
    }
    @objc private func locked() { screenLocked = true }
    @objc private func unlocked() { screenLocked = false; onWake?() }
    func sample(restricted: Bool) -> Observation {
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .null)
        return Observation(resting: sleeping || inactive || screenLocked || restricted,
            idleSeconds: idle.isFinite ? max(0, idle) : 0,
            frontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    }
    deinit {
        for token in tokens { NSWorkspace.shared.notificationCenter.removeObserver(token) }
        DistributedNotificationCenter.default().removeObserver(self)
    }
}
