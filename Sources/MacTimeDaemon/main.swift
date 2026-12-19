import Foundation
import ServiceKit
import TimeCore
import Darwin

// The daemon is never started or installed by a test/build.
guard getuid() == 0 else { fputs("MacTimeDaemon requires an administrator-approved system service.\n", stderr); exit(77) }
do {
    let installation = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    try ProtectedInstallation.validate(installation)
    let service = try ServiceHost(preview: false)
    let listener = NSXPCListener(machServiceName: Identity.daemon)
    listener.setConnectionCodeSigningRequirement(try Signing.installedRequirement(executable: "MacTime"))
    let delegate = ServiceListener(service: service)
    listener.delegate = delegate
    listener.resume()
    service.start()
    RunLoop.main.run()
    withExtendedLifetime(delegate) {}
} catch { fputs("MacTime service initialization failed; no rules were reset.\n", stderr); exit(78) }
