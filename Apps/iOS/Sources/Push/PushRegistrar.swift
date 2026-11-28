import Foundation
import LampBoardCore
import UIKit
import UserNotifications

/// What the person chose in Settings › Notifications, kept on the device and
/// sent to every source with the registration (§2.9).
struct PushSettings: Codable, Equatable, Sendable {
    var enabled = false
    var finished = false
    var mutedUntil: Date?
    var mutedProjects: [String] = []
    /// The traffic light on the Lock Screen (Q3).
    var liveActivity = true

    var forSources: V1PushPreferences {
        V1PushPreferences(enabled: enabled, finished: finished, mutedUntil: mutedUntil, mutedProjects: mutedProjects.sorted())
    }

    private enum Keys: String, CodingKey { case enabled, finished, mutedUntil, mutedProjects, liveActivity }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        finished = (try? c.decodeIfPresent(Bool.self, forKey: .finished)) ?? false
        mutedUntil = try? c.decodeIfPresent(Date.self, forKey: .mutedUntil)
        mutedProjects = (try? c.decodeIfPresent([String].self, forKey: .mutedProjects)) ?? []
        liveActivity = (try? c.decodeIfPresent(Bool.self, forKey: .liveActivity)) ?? true
    }
}

/// This device's registration with the relay (§2.8, point 1), kept on the
/// device: the token, and the capability the relay gave it.
struct PushRegistration: Codable, Equatable, Sendable {
    var token: String
    var environment: APNsEnvironment
    var capability: RelayCapability?
    var liveActivityToken: String?
    var liveActivityCapability: RelayCapability?
}

/// Where the app stands with notifications, as Settings says it.
enum PushStage: Equatable, Sendable {
    case off
    case asking
    case denied
    /// Waiting for APNs to give a token.
    case registering
    /// The relay sent the silent push with the nonce; waiting for it.
    case challenged
    case ready
    case failed(String)

    var sentence: String {
        switch self {
        case .off: return "Off"
        case .asking: return "Asking for permission…"
        case .denied: return "Not allowed in iOS Settings"
        case .registering: return "Registering with Apple…"
        case .challenged: return "Proving this phone to the relay…"
        case .ready: return "On"
        case .failed(let why): return "Not working: \(why)"
        }
    }
}

/// The app's side of the push path: permission, the APNs token, the relay's
/// challenge and capability, and `push.register` to every machine that serves
/// `v1` (§2.8). Each machine answers with its half of the envelope key, kept in
/// the App Group for the extension and the widgets.
@MainActor
@Observable
final class PushRegistrar {

    static let shared = PushRegistrar()

    private(set) var stage: PushStage = .off
    private(set) var settings: PushSettings
    private(set) var registration: PushRegistration?
    /// Per machine: what the last `push.register` came to.
    private(set) var machines: [String: String] = [:]
    @ObservationIgnored private var sentFingerprint: [String: String] = [:]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored let relay: RelayClient
    @ObservationIgnored private var challengeTimeout: Task<Void, Never>?
    @ObservationIgnored weak var store: LightsStore?

    static let settingsKey = "lampboard.push.settings.v1"
    static let registrationKey = "lampboard.push.registration.v1"

    /// The APNs environment this build's entitlement names: development for a
    /// debug build (and every simulator), production for TestFlight and the Store.
    static var environment: APNsEnvironment {
        #if DEBUG
        return .sandbox
        #else
        return .production
        #endif
    }

    init(defaults: UserDefaults = .standard, relay: RelayClient? = nil) {
        self.defaults = defaults
        if LaunchOptions.current.resetState {
            defaults.removeObject(forKey: Self.settingsKey)
            defaults.removeObject(forKey: Self.registrationKey)
        }
        self.relay = relay ?? RelayClient(base: LaunchOptions.current.pushRelay ?? RelayClient.production,
                                          transport: URLSessionRelayTransport())
        settings = (defaults.data(forKey: Self.settingsKey)).flatMap { try? JSONDecoder().decode(PushSettings.self, from: $0) } ?? PushSettings()
        registration = (defaults.data(forKey: Self.registrationKey)).flatMap { try? V1Codec.decoder().decode(PushRegistration.self, from: $0) }
        if settings.enabled { stage = registration?.capability == nil ? .registering : .ready }
    }

    // MARK: - The person's choices

    func setEnabled(_ on: Bool) {
        update { $0.enabled = on }
        if on { Task { await askAndRegister() } } else {
            stage = .off
            registerEverywhere()
        }
    }

    func setFinished(_ on: Bool) { update { $0.finished = on }; registerEverywhere() }

    func silence(for seconds: TimeInterval?) {
        update { $0.mutedUntil = seconds.map { Date().addingTimeInterval($0) } }
        registerEverywhere()
    }

    func setProject(_ project: String, muted: Bool) {
        update { settings in
            settings.mutedProjects.removeAll { $0 == project }
            if muted { settings.mutedProjects.append(project) }
        }
        registerEverywhere()
    }

    func setLiveActivity(_ on: Bool) {
        update { $0.liveActivity = on }
        LiveActivityKeeper.shared.settingsChanged(on: on)
    }

    private func update(_ change: (inout PushSettings) -> Void) {
        var copy = settings
        change(&copy)
        guard copy != settings else { return }
        settings = copy
        if let data = try? JSONEncoder().encode(copy) { defaults.set(data, forKey: Self.settingsKey) }
    }

    // MARK: - Permission and token

    /// At launch: a phone that had notifications on registers again (the token
    /// can change after a restore), quietly.
    func launched() {
        guard settings.enabled else { return }
        UIApplication.shared.registerForRemoteNotifications()
        if let token = LaunchOptions.current.pushToken { Task { await didRegister(token: token) } }
        // The traffic light outlives the app's process, but not a reboot: it
        // is started again here, in front, the only place iOS allows it.
        if stage == .ready { LiveActivityKeeper.shared.start() }
    }

    private func askAndRegister() async {
        stage = .asking
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        guard granted else {
            stage = .denied
            return
        }
        stage = .registering
        UIApplication.shared.registerForRemoteNotifications()
        // A simulator without APNs, in a check: the token the check names.
        if let token = LaunchOptions.current.pushToken { await didRegister(token: token) }
    }

    func didRegister(deviceToken: Data) {
        // A check that names its own token delivers to it: APNs's must not race it.
        guard LaunchOptions.current.pushToken == nil else { return }
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { await didRegister(token: hex) }
    }

    func didFailToRegister(_ error: Error) {
        guard LaunchOptions.current.pushToken == nil else { return }
        stage = .failed("Apple gave no token (\(error.localizedDescription))")
    }

    func didRegister(token: String) async {
        guard settings.enabled, V1Validation.isHexToken(token) else { return }
        let environment = Self.environment
        if let known = registration, known.token == token, known.environment == environment, known.capability != nil {
            stage = .ready
            registerEverywhere()
            return
        }
        save(PushRegistration(token: token, environment: environment))
        stage = .challenged
        let outcome = await relay.challenge(token: token, environment: environment)
        guard outcome == .ok else {
            stage = .failed(Self.words(outcome))
            return
        }
        challengeTimeout?.cancel()
        challengeTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard let self, !Task.isCancelled, self.stage == .challenged else { return }
            self.stage = .failed("the relay's silent push never arrived")
        }
    }

    /// A silent push: the relay's challenge, a source's counts, or a withdraw
    /// of one Registro item's alert (which carries counts too).
    func didReceiveRemote(_ userInfo: [AnyHashable: Any]) async -> Bool {
        if let challenge = RelayChallenge(userInfo: userInfo) {
            await answer(challenge)
            return true
        }
        let withdrew = PushWithdrawal.apply(userInfo, vault: PushVault.shared())
        if let sealed = (userInfo["lb"] as? [String: Any])?["e"] as? String {
            // Counts for the widget and the badge, through the same guard.
            let vault = PushVault.shared()
            if let (pair, content) = vault.open(sealed) {
                let (verdict, total) = vault.admit(content, from: pair, at: Date())
                if verdict == .fresh {
                    try? await UNUserNotificationCenter.current().setBadgeCount(total.wanting)
                    LiveActivityKeeper.shared.countsChanged()
                    return true
                }
            }
        }
        return withdrew
    }

    private func answer(_ challenge: RelayChallenge) async {
        guard var known = registration else { return }
        challengeTimeout?.cancel()
        switch await relay.capability(token: known.token, environment: known.environment, challenge: challenge) {
        case .success(let capability):
            known.capability = capability
            save(known)
            stage = .ready
            registerEverywhere()
            LiveActivityKeeper.shared.settingsChanged(on: settings.liveActivity)
        case .failure(let failure):
            stage = .failed(Self.words(failure.outcome))
        }
    }

    /// The Live Activity's push token, vouched for by the device's capability.
    func liveActivityToken(_ token: String?) async {
        guard var known = registration else { return }
        guard let token else {
            known.liveActivityToken = nil
            known.liveActivityCapability = nil
            save(known)
            registerEverywhere()
            return
        }
        guard let device = known.capability, known.liveActivityToken != token || known.liveActivityCapability == nil else { return }
        if case .success(let live) = await relay.liveActivityCapability(device: device, liveActivityToken: token) {
            known.liveActivityToken = token
            known.liveActivityCapability = live
            save(known)
            registerEverywhere()
        }
    }

    private func save(_ value: PushRegistration) {
        registration = value
        if let data = try? V1Codec.encoder().encode(value) { defaults.set(data, forKey: Self.registrationKey) }
    }

    // MARK: - push.register to every machine

    /// What every machine should hold for this device now.
    func current() throws -> V1PushRegistration? {
        guard let known = registration, let capability = known.capability else { return nil }
        let live = settings.liveActivity ? known.liveActivityCapability : nil
        return V1PushRegistration(capability: capability.cap, token: known.token, environment: known.environment,
                                  envelopeKey: try PushVault.shared().devicePublicKey(),
                                  liveActivityToken: live == nil ? nil : known.liveActivityToken,
                                  liveActivityCapability: live?.cap, preferences: settings.forSources)
    }

    /// Sends the registration to every machine that has not got this one yet;
    /// called on every change and whenever a machine comes back.
    func registerEverywhere(force: Bool = false) {
        guard let store, let registration = try? current() else { return }
        let fingerprint = (try? V1Codec.encoder().encode(registration)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        for source in store.sources {
            guard let machine = source as? MachineSource, machine.servesPush else { continue }
            if !force, sentFingerprint[machine.id] == fingerprint { continue }
            sentFingerprint[machine.id] = fingerprint
            Task { [weak self] in
                let result = await machine.registerPush(registration)
                guard let self else { return }
                switch result {
                case .success(let accepted):
                    do {
                        try PushVault.shared().accept(accepted, sourceId: machine.id, name: machine.displayName, at: Date())
                        self.machines[machine.id] = "registered"
                    } catch {
                        self.machines[machine.id] = "its key could not be kept"
                        self.sentFingerprint[machine.id] = nil
                    }
                case .failure(let error):
                    self.machines[machine.id] = error.localizedDescription
                    self.sentFingerprint[machine.id] = nil
                }
            }
        }
    }

    /// A machine removed: nothing it sends opens any more.
    func forget(sourceId: String) {
        try? PushVault.shared().forget(sourceId: sourceId)
        sentFingerprint[sourceId] = nil
        machines[sourceId] = nil
    }

    static func words(_ outcome: RelayOutcome) -> String {
        switch outcome {
        case .ok: return "ok"
        case .quota(let seconds): return "the relay asks to wait \(ShortSpan.label(seconds: TimeInterval(seconds)))"
        case .gone(let why), .refused(let why): return "the relay refused (\(why))"
        case .unreachable(let why): return "the relay cannot be reached (\(why))"
        }
    }
}
