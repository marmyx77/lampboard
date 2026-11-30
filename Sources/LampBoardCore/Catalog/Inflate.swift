import Foundation

/// DEFLATE (RFC 1951), read: `lampd` is one static binary with no zlib, and the
/// Core compiles where there is none. It stops at `limit` before it holds more.
enum Inflate {

    enum Problem: Error, Equatable { case corrupt, tooLarge }

    static func raw(_ data: [UInt8], limit: Int) throws -> [UInt8] {
        var reader = Bits(data)
        var out: [UInt8] = []
        var last = false
        while !last {
            last = try reader.take(1) == 1
            switch try reader.take(2) {
            case 0: try stored(&reader, &out, limit)
            case 1: try block(&reader, &out, limit, fixedLengths, fixedDistances)
            case 2:
                let (lengths, distances) = try tables(&reader)
                try block(&reader, &out, limit, lengths, distances)
            default: throw Problem.corrupt
            }
        }
        return out
    }

    struct Bits {
        let data: [UInt8]
        var byte = 0
        private var hold: UInt32 = 0
        private var count = 0

        init(_ data: [UInt8]) { self.data = data }

        mutating func take(_ n: Int) throws -> Int {
            while count < n {
                guard byte < data.count else { throw Problem.corrupt }
                hold |= UInt32(data[byte]) << UInt32(count)
                byte += 1
                count += 8
            }
            let value = Int(hold & ((1 << UInt32(n)) - 1))
            hold >>= UInt32(n)
            count -= n
            return value
        }

        mutating func align() {
            hold = 0
            count = 0
        }
    }

    /// Canonical codes, by their length.
    struct Table {
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [Int] = []

        init(_ lengths: [Int]) throws {
            for length in lengths { counts[length] += 1 }
            counts[0] = 0
            var left = 1
            for length in 1...15 {
                left = left * 2 - counts[length]
                if left < 0 { throw Problem.corrupt }
            }
            var offsets = [Int](repeating: 0, count: 16)
            for length in 1..<15 { offsets[length + 1] = offsets[length] + counts[length] }
            symbols = [Int](repeating: 0, count: lengths.count)
            for (symbol, length) in lengths.enumerated() where length > 0 {
                symbols[offsets[length]] = symbol
                offsets[length] += 1
            }
        }

        func decode(_ bits: inout Bits) throws -> Int {
            var code = 0, first = 0, index = 0
            for length in 1...15 {
                code |= try bits.take(1)
                let count = counts[length]
                if code - count < first { return symbols[index + code - first] }
                index += count
                first = (first + count) << 1
                code <<= 1
            }
            throw Problem.corrupt
        }
    }

    static let fixedLengths = try! Table((0..<288).map { $0 < 144 ? 8 : $0 < 256 ? 9 : $0 < 280 ? 7 : 8 })
    static let fixedDistances = try! Table([Int](repeating: 5, count: 30))
    static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    static let distanceBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145,
                               8193, 12289, 16385, 24577]
    static let distanceExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
    static let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

    private static func stored(_ bits: inout Bits, _ out: inout [UInt8], _ limit: Int) throws {
        bits.align()
        guard bits.byte + 4 <= bits.data.count else { throw Problem.corrupt }
        let d = bits.data, at = bits.byte
        let length = Int(d[at]) | Int(d[at + 1]) << 8, check = Int(d[at + 2]) | Int(d[at + 3]) << 8
        guard length == ~check & 0xFFFF, at + 4 + length <= d.count else { throw Problem.corrupt }
        guard out.count + length <= limit else { throw Problem.tooLarge }
        out += d[(at + 4)..<(at + 4 + length)]
        bits.byte = at + 4 + length
    }

    private static func tables(_ bits: inout Bits) throws -> (Table, Table) {
        let lengths = try bits.take(5) + 257, distances = try bits.take(5) + 1, codes = try bits.take(4) + 4
        guard lengths <= 286, distances <= 30 else { throw Problem.corrupt }
        var first = [Int](repeating: 0, count: 19)
        for i in 0..<codes { first[order[i]] = try bits.take(3) }
        let table = try Table(first)
        var all: [Int] = []
        while all.count < lengths + distances {
            let symbol = try table.decode(&bits)
            switch symbol {
            case 0...15: all.append(symbol)
            case 16:
                guard let last = all.last else { throw Problem.corrupt }
                all += [Int](repeating: last, count: 3 + (try bits.take(2)))
            case 17: all += [Int](repeating: 0, count: 3 + (try bits.take(3)))
            default: all += [Int](repeating: 0, count: 11 + (try bits.take(7)))
            }
        }
        guard all.count == lengths + distances, all[256] > 0 else { throw Problem.corrupt }
        return (try Table(Array(all[..<lengths])), try Table(Array(all[lengths...])))
    }

    private static func block(_ bits: inout Bits, _ out: inout [UInt8], _ limit: Int, _ lengths: Table, _ distances: Table) throws {
        while true {
            let symbol = try lengths.decode(&bits)
            if symbol == 256 { return }
            if symbol < 256 {
                guard out.count < limit else { throw Problem.tooLarge }
                out.append(UInt8(symbol))
                continue
            }
            guard symbol - 257 < lengthBase.count else { throw Problem.corrupt }
            let length = lengthBase[symbol - 257] + (try bits.take(lengthExtra[symbol - 257]))
            let d = try distances.decode(&bits)
            guard d < distanceBase.count else { throw Problem.corrupt }
            let distance = distanceBase[d] + (try bits.take(distanceExtra[d]))
            guard distance <= out.count else { throw Problem.corrupt }
            guard out.count + length <= limit else { throw Problem.tooLarge }
            for _ in 0..<length { out.append(out[out.count - distance]) }
        }
    }
}
