import Foundation
import LampBoardCore

/// A row as its columns, and back. Dates are UTC with milliseconds, always the
/// same width, so that text order is time order.
enum EngineRowCodec {

    static func stamp(_ date: Date) -> String {
        let ms = Int64((date.timeIntervalSince1970 * 1000).rounded())
        let (seconds, rest) = (ms >= 0 ? ms / 1000 : (ms - 999) / 1000, ((ms % 1000) + 1000) % 1000)
        let days = seconds >= 0 ? seconds / 86_400 : (seconds - 86_399) / 86_400
        let time = seconds - days * 86_400
        // Days to a civil date (Howard Hinnant's, proleptic Gregorian).
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let day = doy - (153 * mp + 2) / 5 + 1
        let month = mp < 10 ? mp + 3 : mp - 9
        let year = yoe + era * 400 + (month <= 2 ? 1 : 0)
        func p(_ n: Int64, _ width: Int) -> String {
            let s = String(n)
            return String(repeating: "0", count: max(0, width - s.count)) + s
        }
        return "\(p(year, 4))-\(p(month, 2))-\(p(day, 2))T\(p(time / 3600, 2)):\(p(time / 60 % 60, 2)):\(p(time % 60, 2)).\(p(rest, 3))Z"
    }

    /// Both with and without a fraction: the JSONL of before has none.
    static func date(_ text: String) -> Date? {
        let u = Array(text.utf8)
        guard u.count >= 20, u[4] == 0x2D, u[7] == 0x2D, u[10] == 0x54, u[13] == 0x3A, u[16] == 0x3A, u.last == 0x5A else { return nil }
        func n(_ from: Int, _ count: Int) -> Int64? {
            var v: Int64 = 0
            for c in u[from..<(from + count)] {
                guard c >= 0x30, c <= 0x39 else { return nil }
                v = v * 10 + Int64(c - 0x30)
            }
            return v
        }
        guard let y = n(0, 4), let mo = n(5, 2), let d = n(8, 2), let h = n(11, 2), let mi = n(14, 2), let s = n(17, 2) else { return nil }
        var fraction = 0.0
        if u.count > 20 {
            guard u[19] == 0x2E, let digits = n(20, u.count - 21) else { return nil }
            fraction = Double(digits) / pow(10, Double(u.count - 21))
        }
        let yy = mo <= 2 ? y - 1 : y
        let era = (yy >= 0 ? yy : yy - 399) / 400
        let yoe = yy - era * 400
        let doy = (153 * (mo > 2 ? mo - 3 : mo + 9) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146_097 + doe - 719_468
        return Date(timeIntervalSince1970: Double(days * 86_400 + h * 3600 + mi * 60 + s) + fraction)
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(stamp(date))
        }
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            let text = try c.decode(String.self)
            guard let date = date(text) else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "not a date: \(text)") }
            return date
        }
        return decoder
    }()

    /// Every column of the row that is not null.
    static func values<R: EngineRow>(_ row: R) throws -> [String: SQLValue] {
        guard let object = try JSONSerialization.jsonObject(with: try encoder.encode(row)) as? [String: Any] else {
            throw StoreError.invalid("a \(R.table) row is not an object")
        }
        var out: [String: SQLValue] = [:]
        for (name, value) in object where !(value is NSNull) { out[name] = try column(value, R.columns[name], "\(R.table).\(name)") }
        return out
    }

    private static func column(_ value: Any, _ kind: Engine.Column?, _ name: String) throws -> SQLValue {
        switch kind {
        case .json:
            let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])
            return .text(String(decoding: data, as: UTF8.self))
        case .int:
            guard let number = value as? NSNumber else { break }
            return .int(number.int64Value)
        case .bool:
            guard let flag = value as? Bool else { break }
            return .int(flag ? 1 : 0)
        case .real:
            guard let number = value as? NSNumber else { break }
            return .real(number.doubleValue)
        case .date, nil:
            guard let text = value as? String else { break }
            return .text(text)
        }
        throw StoreError.invalid("\(name) is not what its column holds")
    }

    static func row<R: EngineRow>(_ type: R.Type, _ values: [String: SQLValue]) throws -> R {
        var object: [String: Any] = [:]
        for (name, value) in values {
            switch (value, R.columns[name]) {
            case (.null, _): continue
            case (.text(let text), .json):
                object[name] = try JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
            case (.text(let text), _): object[name] = text
            case (.int(let n), .bool): object[name] = n != 0
            case (.int(let n), _): object[name] = n
            case (.real(let n), _): object[name] = n
            }
        }
        return try decoder.decode(R.self, from: try JSONSerialization.data(withJSONObject: object))
    }
}
