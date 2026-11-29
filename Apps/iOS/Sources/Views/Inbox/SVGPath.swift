import SwiftUI

/// SVG path data drawn as a `Path`: the few commands the Inbox mock's icons use.
enum SVGPath {
    static func path(_ data: String) -> Path {
        var path = Path(), at = CGPoint.zero, start = CGPoint.zero
        var tokens = Tokens(data)
        var command: Character = "M"
        while let next = tokens.next(after: command) {
            command = next
            let relative = command.isLowercase
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { relative ? CGPoint(x: at.x + x, y: at.y + y) : CGPoint(x: x, y: y) }
            switch Character(command.lowercased()) {
            case "m":
                at = point(tokens.number(), tokens.number())
                start = at
                path.move(to: at)
                command = relative ? "l" : "L"
            case "l":
                at = point(tokens.number(), tokens.number())
                path.addLine(to: at)
            case "h":
                let x = tokens.number()
                at.x = relative ? at.x + x : x
                path.addLine(to: at)
            case "v":
                let y = tokens.number()
                at.y = relative ? at.y + y : y
                path.addLine(to: at)
            case "a":
                let r = tokens.number()
                _ = tokens.number()
                _ = tokens.number()
                let large = tokens.flag(), sweep = tokens.flag()
                let end = point(tokens.number(), tokens.number())
                arc(&path, from: at, to: end, radius: r, large: large, sweep: sweep)
                at = end
            case "z":
                path.closeSubpath()
                at = start
            default:
                return path
            }
        }
        return path
    }

    private static func arc(_ path: inout Path, from a: CGPoint, to b: CGPoint, radius: CGFloat, large: Bool, sweep: Bool) {
        let dx = (b.x - a.x) / 2, dy = (b.y - a.y) / 2, half = hypot(dx, dy)
        guard half > 0 else { return }
        // A chord longer than the circle's own width makes the circle grow to it.
        let r = max(radius, half)
        let lift = sqrt(max(0, r * r - half * half)) * (large == sweep ? -1 : 1)
        let c = CGPoint(x: (a.x + b.x) / 2 - lift * dy / half, y: (a.y + b.y) / 2 + lift * dx / half)
        path.addArc(center: c, radius: r, startAngle: .radians(atan2(a.y - c.y, a.x - c.x)), endAngle: .radians(atan2(b.y - c.y, b.x - c.x)),
                    clockwise: !sweep)
    }

    private struct Tokens {
        private let text: [Character]
        private var i = 0
        init(_ data: String) { text = Array(data) }

        private mutating func skip() { while i < text.count, text[i] == " " || text[i] == "," { i += 1 } }

        /// The next command, or the one before again when a number comes.
        mutating func next(after last: Character) -> Character? {
            skip()
            guard i < text.count else { return nil }
            if text[i].isLetter { i += 1; return text[i - 1] }
            return last
        }

        mutating func flag() -> Bool {
            skip()
            defer { i += 1 }
            return i < text.count && text[i] == "1"
        }

        mutating func number() -> CGFloat {
            skip()
            var out = "", dot = false
            while i < text.count {
                let c = text[i]
                if c == "-", !out.isEmpty { break }
                if c == "." { if dot { break }; dot = true }
                guard c == "-" || c == "." || c.isNumber else { break }
                out.append(c)
                i += 1
            }
            return CGFloat(Double(out) ?? 0)
        }
    }
}
