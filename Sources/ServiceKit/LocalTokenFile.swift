import Foundation
import Darwin
import TimeCore

/// Stored outside the application bundle so replacement and ad-hoc signing do not change access.
struct LocalTokenFile {
    let directory: URL
    let owner: uid_t
    private var path: String { directory.appendingPathComponent("telegram-token.secret").path }
    private func validateDirectory() throws {
        var info = stat()
        guard lstat(directory.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == owner, info.st_mode & 0o022 == 0 else {
            throw CoreError.invalid("Telegram 密钥目录权限异常，请修复安装；绑定信息未删除")
        }
    }
    func read() throws -> String? {
        try validateDirectory()
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw CoreError.invalid("无法读取已保存的 Telegram 密钥；请检查后台权限")
        }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == owner, info.st_mode & 0o077 == 0, info.st_size > 0, info.st_size <= 4096 else {
            throw CoreError.invalid("Telegram 密钥文件权限或格式异常")
        }
        var bytes = [UInt8](repeating: 0, count: Int(info.st_size))
        let count = bytes.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
        guard count == bytes.count, let token = String(bytes: bytes, encoding: .utf8) else {
            throw CoreError.invalid("Telegram 密钥读取不完整")
        }
        return token
    }
    func write(_ token: String) throws {
        try validateDirectory()
        let data = Data(token.utf8)
        guard !data.isEmpty, data.count <= 4096 else { throw CoreError.invalid("Telegram 密钥长度无效") }
        let temporary = directory.appendingPathComponent(".telegram-" + UUID().uuidString).path
        let fd = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw CoreError.invalid("无法保存 Telegram 密钥") }
        defer { close(fd); unlink(temporary) }
        let count = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        guard count == data.count, fsync(fd) == 0, rename(temporary, path) == 0 else {
            throw CoreError.invalid("Telegram 密钥保存失败，原有密钥未主动删除")
        }
    }
    func delete() throws {
        try validateDirectory()
        guard unlink(path) == 0 || errno == ENOENT else { throw CoreError.invalid("无法删除 Telegram 密钥") }
    }
}
