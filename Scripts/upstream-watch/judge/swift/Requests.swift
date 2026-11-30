import Foundation
@testable import LampBoardCore

func ours(_ fn: String, _ a: [Any], _ now: Date) throws -> Any? {
    switch String(fn.split(separator: "#")[1]) {
    case "matchSafeQuestionValidationPattern":
        switch QuestionPattern.match(str(a[0]) ?? "", str(a[1]) ?? "") { case .match: return "match"; case .noMatch: return "no_match"; case .unsupported: return "unsupported" }
    default: return nil
    }
}
