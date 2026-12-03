/// `lampd team apply --files -`'s standard input, as the Mac writes it: the files, and
/// what they were when the Mac read them. Changed by somebody since, nothing is
/// written (T-L21). Without `base` it is a team made new, or an older reading.
public struct TeamApplyWire: Encodable, Sendable {
    public let files: [String: String]
    public let remove: [String]
    public let directorSession: String?
    public let base: [String: String]?

    public init(files: [String: String], remove: [String] = [], directorSession: String? = nil, base: [String: String]? = nil) {
        self.files = files
        self.remove = remove
        self.directorSession = directorSession
        self.base = base
    }
}

extension TeamApplyWire {
    /// A team added where none was read (J7): nothing that is there is written over.
    public static func adding(_ files: [String: String], directorSession: String? = nil) -> TeamApplyWire {
        TeamApplyWire(files: files, directorSession: directorSession, base: [:])
    }
}
