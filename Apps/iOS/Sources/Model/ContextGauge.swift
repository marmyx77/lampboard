import Foundation
import LampBoardCore

/// How full a session's context is, and how far the figure can be trusted: the
/// Core's `ContextReading` (D173), the ring's arc and its letter.
typealias ContextGauge = ContextReading

extension ContextReading {
    /// A reading as a row draws it, without the cache's clock.
    init(tokens: Int, model: String, window: Int?, confidence: Confidence) {
        self.init(tokens: tokens, model: model, window: window, confidence: confidence, at: nil)
    }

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

}
