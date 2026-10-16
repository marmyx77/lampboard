import CryptoKit
import Foundation
import LampBoardNodeLink
import LocalAuthentication
import Security

/// The phone's one action key (decision Q6): a P-256 key made at first use,
/// one per device, the same for every machine.
///
/// On a device it is made in the Secure Enclave with `biometryCurrentSet`: the
/// private key never leaves the enclave, and it signs only after Face ID. Its
/// `dataRepresentation` (a handle only this enclave can use, not the key) is
/// kept in the Keychain, this device only. A signature asks for Face ID once
/// per unlock: the evaluated `LAContext` is reused for `reuseWindow`, so the
/// lights, a reconnect and the terminal right after do not ask again.
///
/// On the simulator the enclave refuses every key with biometry (S-L: `LAError
/// -1020`), so the key is a software P-256 key in the Keychain. That branch is
/// compiled for the simulator only: a build for a device has no software key
/// to fall back to, and fails closed.
@MainActor
final class ActionKeyStore {
    static let shared = ActionKeyStore()

    /// How long one Face ID lets the key sign without asking again.
    static let reuseWindow: TimeInterval = 5 * 60

    enum KeyError: LocalizedError, Equatable {
        case noBiometry(String)
        case cancelled
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .noBiometry(let why): return "Face ID is needed for this phone's key: \(why)"
            case .cancelled: return "Face ID was cancelled: the key was not used."
            case .failed(let why): return "This phone's key could not be used: \(why)"
            }
        }
    }

    private let service = "com.lampboard.ios.action-key"
    private var unlockedKey: ActionKey?
    private var unlockedAt: Date?

    private init() {}

    /// The public half, for `authorized_keys`: made now if there is no key yet.
    /// Never asks for Face ID.
    func publicKey() throws -> String {
        try load(context: nil).publicKey
    }

    /// Whether the key lives in the Secure Enclave (a device) or in software (the simulator).
    var isHardwareBacked: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return true
        #endif
    }

    /// The key, ready to sign: after Face ID, unless one was given within `reuseWindow`.
    func unlocked(reason: String) async throws -> ActionKey {
        if let key = unlockedKey, let at = unlockedAt, Date().timeIntervalSince(at) < Self.reuseWindow {
            return key
        }
        #if targetEnvironment(simulator)
        let key = try load(context: nil)
        #else
        let context = LAContext()
        context.localizedCancelTitle = "Not now"
        var problem: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &problem) else {
            throw KeyError.noBiometry(problem?.localizedDescription ?? "it is not available")
        }
        do {
            try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
        } catch let error as LAError where error.code == .userCancel || error.code == .appCancel || error.code == .systemCancel {
            throw KeyError.cancelled
        } catch {
            throw KeyError.failed(error.localizedDescription)
        }
        let key = try load(context: context)
        #endif
        unlockedKey = key
        unlockedAt = Date()
        return key
    }

    /// Forgets the unlock: the next signature asks for Face ID again.
    func lock() {
        unlockedKey = nil
        unlockedAt = nil
    }

    // MARK: - The key itself

    private func load(context: LAContext?) throws -> ActionKey {
        #if targetEnvironment(simulator)
        if let injected = Self.testKey() { return injected }
        if let raw = read() { return try ActionKey(rawRepresentation: raw) }
        let key = ActionKey.generate()
        guard let raw = key.rawRepresentation, write(raw) else { throw KeyError.failed("the Keychain refused it") }
        return key
        #else
        if let handle = read() {
            do {
                return ActionKey(secureEnclave: try SecureEnclave.P256.Signing.PrivateKey(
                    dataRepresentation: handle, authenticationContext: context))
            } catch {
                // Face ID was reset (`biometryCurrentSet`): the old key is gone for
                // good. A new one is made, and its public half has to be authorised again.
                delete()
            }
        }
        guard SecureEnclave.isAvailable else { throw KeyError.failed("this device has no Secure Enclave") }
        var problem: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet], &problem
        ) else {
            throw KeyError.failed(problem.map { "\($0.takeRetainedValue())" } ?? "no access control")
        }
        let key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: access, authenticationContext: context)
        guard write(key.dataRepresentation) else { throw KeyError.failed("the Keychain refused it") }
        return ActionKey(secureEnclave: key)
        #endif
    }

    #if targetEnvironment(simulator)
    /// The UI tests' key, so that the fake node can authorise it beforehand:
    /// `LAMPBOARD_TEST_ACTION_KEY`, a raw P-256 key in base64. Simulator builds only.
    private static func testKey() -> ActionKey? {
        guard let text = ProcessInfo.processInfo.environment["LAMPBOARD_TEST_ACTION_KEY"],
              let raw = Data(base64Encoded: text) else { return nil }
        return try? ActionKey(rawRepresentation: raw)
    }
    #endif

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "action"]
    }

    private func read() -> Data? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    private func write(_ data: Data) -> Bool {
        delete()
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    private func delete() {
        SecItemDelete(query as CFDictionary)
    }
}
