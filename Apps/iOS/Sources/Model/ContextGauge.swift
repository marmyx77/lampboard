// W1: replace with LampBoardCore (ContextReading)
import Foundation

/// How full a session's context is, and how far the figure can be trusted.
/// The part of the Mac's `ContextReading` that a row draws: the ring's arc and its letter.
struct ContextGauge: Codable, Sendable, Equatable {

    enum Confidence: String, Codable, Sendable, Equatable {
        /// Nothing was added since the reply this was read from.
        case exact
        /// The agent stated its own window beside the count.
        case declared
        /// The session counted it itself and the mod passed it on.
        case reported
        /// Something was loaded afterwards: the true figure is higher.
        case floor
        /// A compaction sits after it: known to be wrong, not shown.
        case unknown
    }

    let tokens: Int
    let model: String
    let window: Int?
    let confidence: Confidence

    var percent: Int? {
        guard let window, window > 0, confidence != .unknown else { return nil }
        return Int((Double(tokens) / Double(window) * 100).rounded())
    }

    /// How much of the ring is drawn, clamped: a second lap would read as emptier.
    var fraction: Double? {
        guard let window, window > 0, confidence != .unknown else { return nil }
        return min(1, Double(tokens) / Double(window))
    }

    var modelInitial: String { Self.initial(of: model) }

    /// `O`, `S`, `H`, `F`, `M`, `G` — or `n` for a model nobody here has heard of.
    static func initial(of model: String) -> String {
        for (family, letter) in families where model.contains(family) {
            return letter
        }
        return "n"
    }

    private static let families: [(String, String)] = [
        ("opus", "O"), ("sonnet", "S"), ("haiku", "H"), ("fable", "F"), ("mythos", "M"),
        ("gpt", "G"), ("codex", "G"), ("o3", "G"), ("o4", "G"),
    ]

    /// The family in a word, for a header with room for one: the ring's letter spelled out.
    var familyName: String {
        switch modelInitial {
        case "O": return "Opus"
        case "S": return "Sonnet"
        case "H": return "Haiku"
        case "F": return "Fable"
        case "M": return "Mythos"
        case "G": return "GPT"
        default: return model.isEmpty ? "model" : model
        }
    }

    /// `62%`, `≥62%` or `—`: the `≥` and the dash are the feature.
    var label: String {
        guard let percent else { return "—" }
        return confidence == .floor ? "≥\(percent)%" : "\(percent)%"
    }
}
