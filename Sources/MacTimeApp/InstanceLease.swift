import Foundation
import Darwin

final class InstanceLease {
    private var descriptor: Int32
    init?(background: Bool, preview: Bool) throws {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MacTime-Session")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        descriptor = open(directory.appendingPathComponent(preview ? "preview.lock" : "session.lock").path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        // A launchd-started standby waits without consuming CPU until the foreground setup process exits.
        if flock(descriptor, LOCK_EX | (background ? 0 : LOCK_NB)) != 0 {
            close(descriptor); descriptor = -1
            DistributedNotificationCenter.default().postNotificationName(NSNotification.Name(preview ? "com.leo.mactime.preview.showSettings" : "com.leo.mactime.showSettings"), object: String(getuid()), userInfo: nil, deliverImmediately: true)
            return nil
        }
    }
    deinit { if descriptor >= 0 { flock(descriptor, LOCK_UN); close(descriptor) } }
}
