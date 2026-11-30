import Foundation
import LampBoardCore

/// The seal on a step `lampd` writes on a card of its own (D346): made with the key decisions are
/// signed with, over the card, its step, its project, role and road. No road an agent writes on sets
/// it, and a card changed after it, by any road, no longer holds it.
struct CardProof: Sendable {
    let paths: LampDPaths
    var environment: [String: String] = ProcessInfo.processInfo.environment

    static let version = "card-step-v1"

    /// What is sealed; nil where the step is none of the three.
    static func spec(_ item: RegistroItem) -> Engine.JSON? {
        guard let step = item.step, CardStep.of(step) != nil else { return nil }
        func text(_ value: String?) -> Engine.JSON { value.map(Engine.JSON.string) ?? .null }
        return .object(["seal": .string(version), "item": .string(item.id), "step": .string(step), "project": .string(item.owner.project),
                        "role": text(item.owner.role), "identity": text(item.identityKey), "author": .string(item.author), "via": .string(item.source.via)])
    }

    /// The card, sealed; as it was when its step is none of the three or no key can be made.
    func seal(_ item: RegistroItem) -> RegistroItem {
        guard let spec = Self.spec(item), let proof = try? DecisionSigning(paths: paths, environment: environment).sign(spec) else { return item }
        var sealed = item
        sealed.stepProof = proof
        return sealed
    }

    /// Whether `lampd` sealed this card's step, as it is now.
    func holds(_ item: RegistroItem) -> Bool {
        guard let spec = Self.spec(item), let proof = item.stepProof else { return false }
        return (try? DecisionSigning(paths: paths, environment: environment).verify(spec, proof)) == true
    }
}
