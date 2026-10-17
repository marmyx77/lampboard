import Foundation
import LampBoardNodeLink
import Security

/// The phone's read key (§2.4 of the mobile plan): a P-256 key made at first
/// use, one per device, the same for every machine. It only reads: on a machine
/// with `lampd` its line in `authorized_keys` forces `lampd v1-stdio` whatever
/// it asks, and NodeLink gives it a connection that can open `v1` and nothing
/// else (`ReadConnection`).
///
/// It lives in the Keychain, this device only, readable after the first unlock
/// and **without biometry**: the lights are read when the app comes back to the
/// front, and later by widgets, and none of that may ask for Face ID. Face ID
/// guards the action key (`ActionKeyStore`), which opens terminals.
@MainActor
final class ReadKeyStore {
    static let shared = ReadKeyStore()

    enum KeyError: LocalizedError, Equatable {
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .failed(let why): return "This phone's read key could not be used: \(why)"
            }
        }
    }

    private let service = "com.lampboard.ios.read-key"
    private var cached: ReadKey?

    private init() {}

    /// The key, made now if there is none. Never asks anything of the person.
    func key() throws -> ReadKey {
        if let cached { return cached }
        let key = try load()
        cached = key
        return key
    }

    /// The public half, `ecdsa-sha2-nistp256 …`, for `lampd devices add`.
    func publicKey() throws -> String { try key().publicKey }

    private func load() throws -> ReadKey {
        #if targetEnvironment(simulator)
        if let injected = Self.testKey() { return injected }
        #endif
        if let raw = try read() { return try ReadKey(rawRepresentation: raw) }
        let key = ReadKey.generate()
        guard write(key.rawRepresentation) else { throw KeyError.failed("the Keychain refused it") }
        return key
    }

    #if targetEnvironment(simulator)
    /// The UI tests' key, so that the fake node can authorise it beforehand:
    /// `LAMPBOARD_TEST_READ_KEY`, a raw P-256 key in base64. Simulator builds only.
    private static func testKey() -> ReadKey? {
        guard let text = ProcessInfo.processInfo.environment["LAMPBOARD_TEST_READ_KEY"],
              let raw = Data(base64Encoded: text) else { return nil }
        return try? ReadKey(rawRepresentation: raw)
    }
    #endif

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "read"]
    }

    /// The saved key, `nil` only when there is none: any other answer is an
    /// error, because a new key would throw away the one the machines trust.
    private func read() throws -> Data? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else { throw KeyError.failed("the Keychain gave back something else") }
            return data
        case errSecItemNotFound:
            return nil
        case errSecInteractionNotAllowed:
            throw KeyError.failed("the phone has not been unlocked since it started")
        default:
            throw KeyError.failed("the Keychain answered \(status)")
        }
    }

    private func write(_ data: Data) -> Bool {
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
