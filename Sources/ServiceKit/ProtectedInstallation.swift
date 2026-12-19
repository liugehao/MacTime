import Foundation
import Darwin
import TimeCore

public enum ProtectedInstallation {
    /// Never approve a root service whose program can be replaced by the controlled account.
    public static func validate(_ bundle: URL) throws {
        guard bundle.path == "/Applications/MacTime.app" else { throw CoreError.invalid("正式服务请使用安装包安装到 /Applications/MacTime.app") }
        let paths = ["", "Contents", "Contents/Info.plist", "Contents/MacOS", "Contents/MacOS/MacTime", "Contents/MacOS/MacTimeDaemon", "Contents/Library", "Contents/Library/LaunchDaemons", "Contents/Library/LaunchDaemons/\(Identity.daemonPlist)"]
        for path in paths {
            let url = path.isEmpty ? bundle : bundle.appendingPathComponent(path)
            var st = stat()
            guard lstat(url.path, &st) == 0, st.st_uid == 0, st.st_mode & 0o022 == 0,
                  (st.st_mode & S_IFMT == S_IFREG || st.st_mode & S_IFMT == S_IFDIR) else {
                throw CoreError.invalid("安装目录尚未由系统管理员保护。请使用 Scripts/build-pkg.sh 生成的安装包安装，不能从用户可写目录注册 root 服务")
            }
        }
    }
}
