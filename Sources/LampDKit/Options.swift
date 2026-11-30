import Foundation

/// `--name value` pairs, repeated names kept in order, and bare flags.
struct Options {
    private var pairs: [(String, String)] = []
    private var flags: Set<String> = []

    init(_ args: [String]) {
        var i = 0
        while i < args.count {
            let arg = args[i]
            guard arg.hasPrefix("--") else { i += 1; continue }
            let name = String(arg.dropFirst(2))
            if i + 1 < args.count, !args[i + 1].hasPrefix("--") {
                pairs.append((name, args[i + 1]))
                i += 2
            } else {
                flags.insert(name)
                i += 1
            }
        }
    }

    func value(_ name: String) -> String? { pairs.last { $0.0 == name }?.1 }
    func values(_ name: String) -> [String] { pairs.filter { $0.0 == name }.map(\.1) }
    func flag(_ name: String) -> Bool { flags.contains(name) }
    /// Every option and flag given, by name.
    var names: Set<String> { Set(pairs.map(\.0)).union(flags) }
}
