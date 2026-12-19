import Foundation
import Security
import CommonCrypto
import Darwin
import TimeCore

public enum Secrets {
    public static func random(_ count: Int = 32) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else { throw CoreError.invalid("无法生成安全随机数") }
        return Data(bytes)
    }
    public static func nonce() throws -> String {
        try random().base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    public static func password(_ password: String) throws -> PasswordRecord {
        guard password.count >= 10, password.utf8.count <= 1024 else { throw CoreError.invalid("管理密码至少 10 个字符，最多 1024 字节") }
        let salt = try random(32); let iterations: UInt32 = 310_000
        return PasswordRecord(salt: salt, derived: try derive(password, salt: salt, iterations: iterations), iterations: iterations)
    }
    public static func verify(_ password: String, record: PasswordRecord) -> Bool {
        guard password.utf8.count <= 1024, let result = try? derive(password, salt: record.salt, iterations: record.iterations), result.count == record.derived.count else { return false }
        return zip(result, record.derived).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
    private static func derive(_ password: String, salt: Data, iterations: UInt32) throws -> Data {
        var result = [UInt8](repeating: 0, count: 32)
        let code = Array(password.utf8).withUnsafeBytes { p in
            salt.withUnsafeBytes { s in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), p.baseAddress?.assumingMemoryBound(to: Int8.self), p.count,
                    s.baseAddress?.assumingMemoryBound(to: UInt8.self), s.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), iterations, &result, result.count)
            }
        }
        guard code == kCCSuccess else { throw CoreError.invalid("密码派生失败") }
        return Data(result)
    }
}

public final class TokenVault {
    private let service: String
    private let localFile: LocalTokenFile?
    public init(preview: Bool) { localFile = !preview && getuid() == 0 ? LocalTokenFile(directory: URL(fileURLWithPath: "/Library/Application Support/MacTime"), owner: 0) : nil; service = Identity.app + (preview ? ".preview" : ".service") }
    private var query: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "telegram-token"] }
    public func read() throws -> String? {
        if let localFile {
            if let token = try localFile.read() { return token }
            // Migrate a readable legacy keychain item once. Never discard binding metadata.
            if let token = try readKeychain() { try localFile.write(token); return token }
            return nil
        }
        return try readKeychain()
    }
    private func readKeychain() throws -> String? {
        var q = query; q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?; let code = SecItemCopyMatching(q as CFDictionary, &result)
        if code == errSecItemNotFound { return nil }
        guard code == errSecSuccess, let data = result as? Data, let s = String(data: data, encoding: .utf8) else { throw CoreError.invalid("后台无法访问 Telegram 密钥（\(code)）") }
        return s
    }
    public func write(_ token: String) throws {
        if let localFile { try localFile.write(token); return }
        let attrs: [String: Any] = [kSecValueData as String: Data(token.utf8)]
        let update = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw CoreError.invalid("无法更新后台密钥（\(update)）") }
        var q = query; q[kSecValueData as String] = Data(token.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let code = SecItemAdd(q as CFDictionary, nil)
        guard code == errSecSuccess else { throw CoreError.invalid("无法保存后台密钥（\(code)）") }
    }
    public func delete() throws {
        if let localFile { try localFile.delete() }
        let code = SecItemDelete(query as CFDictionary)
        guard code == errSecSuccess || code == errSecItemNotFound else { throw CoreError.invalid("无法删除后台密钥") }
    }
}

public enum SystemAuthorization {
    public final class Grant {
        private let reference: AuthorizationRef
        public let externalForm: Data
        fileprivate init(reference: AuthorizationRef, externalForm: Data) {
            self.reference = reference; self.externalForm = externalForm
        }
        deinit { AuthorizationFree(reference, []) }
    }
    public static func obtain() throws -> Grant {
        var ref: AuthorizationRef?
        guard AuthorizationCreate(nil, nil, [], &ref) == errAuthorizationSuccess, let ref else { throw CoreError.invalid("无法创建系统授权") }
        var transferred = false
        defer { if !transferred { AuthorizationFree(ref, []) } }
        try authorize(ref, interact: true)
        var form = AuthorizationExternalForm()
        guard AuthorizationMakeExternalForm(ref, &form) == errAuthorizationSuccess else { throw CoreError.invalid("无法传递系统授权") }
        let data = withUnsafeBytes(of: &form) { Data($0) }
        transferred = true
        return Grant(reference: ref, externalForm: data)
    }
    public static func verify(_ data: Data?) -> Bool {
        guard let data, data.count == MemoryLayout<AuthorizationExternalForm>.size else { return false }
        var form = AuthorizationExternalForm()
        _ = withUnsafeMutableBytes(of: &form) { data.copyBytes(to: $0) }
        var ref: AuthorizationRef?
        guard AuthorizationCreateFromExternalForm(&form, &ref) == errAuthorizationSuccess, let ref else { return false }
        defer { AuthorizationFree(ref, []) }
        return (try? authorize(ref, interact: false)) != nil
    }
    private static func authorize(_ ref: AuthorizationRef, interact: Bool) throws {
        try "system.privilege.admin".withCString { name in
            var item = AuthorizationItem(name: name, valueLength: 0, value: nil, flags: 0)
            try withUnsafeMutablePointer(to: &item) { pointer in
                var rights = AuthorizationRights(count: 1, items: pointer)
                let flags: AuthorizationFlags = interact ? [.interactionAllowed, .extendRights, .preAuthorize] : [.extendRights]
                guard AuthorizationCopyRights(ref, &rights, nil, flags, nil) == errAuthorizationSuccess else { throw CoreError.invalid("需要系统管理员授权，或操作已取消") }
            }
        }
    }
}

public enum Signing {
    /// Pin local XPC peers to the administrator-installed executable, including ad-hoc builds.
    public static func installedRequirement(executable: String) throws -> String {
        let bundle = URL(fileURLWithPath: "/Applications/MacTime.app")
        try ProtectedInstallation.validate(bundle)
        let url = bundle.appendingPathComponent("Contents/MacOS/" + executable)
        var code: SecStaticCode?; var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), nil) == errSecSuccess,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as? [String: Any], let hash = dictionary[kSecCodeInfoUnique as String] as? Data else {
            throw CoreError.invalid("本地安装签名无效，请重新运行安装包")
        }
        return "cdhash H\"" + hash.map { String(format: "%02x", $0) }.joined() + "\""
    }

    public static func teamID() -> String? {
        var code: SecCode?; var staticCode: SecStaticCode?; var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as? [String: Any] else { return nil }
        return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
    }
    public static func requirement(identifier: String, team: String) -> String {
        "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\""
    }
}
