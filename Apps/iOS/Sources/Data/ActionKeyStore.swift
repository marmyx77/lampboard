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
    /// The Face ID on its way: every machine that asks meanwhile waits for it,
    /// so that two machines never raise two prompts.
    private var unlocking: Task<ActionKey, Error>?

    /// How many times the key was unlocked: on a device, each one is a Face ID
    /// prompt. Reading the lights never adds to it (the read key does that,
    /// `ReadKeyStore`); the UI tests read it to prove so on the simulator.
    private(set) var asks = 0
    /// How many times the key was asked for, a Face ID or not: within
    /// `reuseWindow` an unlock is reused without a prompt, so this is what proves
    /// that reading never reaches for the action key at all.
    private(set) var uses = 0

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

    /// Whether `unlocked` would ask for Face ID now. A machine that cannot be
    /// reached is not worth a prompt: its link looks at it first when this is true.
    var wouldAsk: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        guard unlockedKey != nil, let at = unlockedAt else { return true }
        return Date().timeIntervalSince(at) >= Self.reuseWindow
        #endif
    }

    /// The key, ready to sign: after Face ID, unless one was given within `reuseWindow`.
    func unlocked(reason: String) async throws -> ActionKey {
        uses += 1
        if let key = unlockedKey, let at = unlockedAt, Date().timeIntervalSince(at) < Self.reuseWindow {
            return key
        }
        if let unlocking { return try await unlocking.value }
        let task = Task { @MainActor in try await self.unlockNow(reason: reason) }
        unlocking = task
        defer { unlocking = nil }
        let key = try await task.value
        unlockedKey = key
        unlockedAt = Date()
        return key
    }

    private func unlockNow(reason: String) async throws -> ActionKey {
        asks += 1
        #if targetEnvironment(simulator)
        if let seconds = Self.testFaceIDSeconds() { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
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
        if let raw = try read() { return try ActionKey(rawRepresentation: raw) }
        let key = ActionKey.generate()
        guard let raw = key.rawRepresentation, write(raw) else { throw KeyError.failed("the Keychain refused it") }
        return key
        #else
        if let handle = try read() {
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

    /// How long the UI tests' Face ID takes: `LAMPBOARD_TEST_FACE_ID_SECONDS`. On a
    /// phone the prompt holds the attach for seconds, while the view lays itself
    /// out and the keyboard comes up. Simulator builds only.
    private static func testFaceIDSeconds() -> Double? {
        guard let text = ProcessInfo.processInfo.environment["LAMPBOARD_TEST_FACE_ID_SECONDS"],
              let seconds = Double(text), seconds > 0, seconds <= 30 else { return nil }
        return seconds
    }
    #endif

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "action"]
    }

    /// The saved key, `nil` only when there is none. Any other answer (the
    /// device locked, the Keychain busy) is an error: making a new key then would
    /// throw away the one every machine trusts.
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
            throw KeyError.failed("the phone is locked")
        default:
            throw KeyError.failed("the Keychain answered \(status)")
        }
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
