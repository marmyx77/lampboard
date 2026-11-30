// Ported from Paperclip (github.com/paperclipai/paperclip), ui/src/components/artifacts/v1/when.ts,
// ui/src/lib/artifact-card-data.ts and ui/src/lib/issue-artifacts.ts at dadbc495. MIT, Copyright
// (c) 2025 Paperclip AI. Changed: a product's own file is named by its sum and not by a route of
// a server. See Ported/PAPERCLIP.md.
import Foundation

/// The small words of a product's card (A-W13): when, how many, how much, where it leads.
public enum ProductWords {

    private static func days(_ date: Date, _ now: Date, _ calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
    }
    private static func text(_ date: Date, _ format: String, _ calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }

    // theirs: ui/src/components/artifacts/v1/when.ts#updatedLabel at dadbc495
    /// «4:05 PM», «Yesterday», «Monday», «Sep 12».
    public static func updated(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let days = days(date, now, calendar)
        if days <= 0 { return text(date, "h:mm a", calendar) }
        if days == 1 { return "Yesterday" }
        return text(date, days < 7 ? "EEEE" : "MMM d", calendar)
    }

    // theirs: ui/src/components/artifacts/v1/when.ts#panelDateLabel at dadbc495
    /// «Today», «Yesterday», «3D ago», «July 23».
    public static func day(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let days = days(date, now, calendar)
        if days <= 0 { return "Today" }
        if days == 1 { return "Yesterday" }
        return days < 7 ? "\(days)D ago" : text(date, "MMMM d", calendar)
    }

    // theirs: ui/src/components/artifacts/v1/when.ts#countLabel at dadbc495
    public static func count(_ n: Int) -> String { "\(n) \(n == 1 ? "Product" : "Products")" }

    // theirs: ui/src/components/artifacts/v1/when.ts#sizeLabel at dadbc495
    public static func size(_ bytes: Int?) -> String? {
        guard let bytes else { return nil }
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return String(format: "%.1f KB", Double(bytes) / 1024) }
        return String(format: "%.1f MB", Double(bytes) / 1024 / 1024)
    }

    // theirs: ui/src/lib/artifact-card-data.ts#artifactText at dadbc495
    public static func text(_ metadata: Engine.JSON?, _ keys: String...) -> String? {
        guard case .object(let fields)? = metadata else { return nil }
        for key in keys { if case .string(let value)? = fields[key], let said = value.trimmed.nilIfEmpty { return said } }
        return nil
    }

    // theirs: ui/src/lib/artifact-card-data.ts#artifactNumber at dadbc495
    /// What is not said, or is no count, is not zero.
    public static func number(_ metadata: Engine.JSON?, _ keys: String...) -> Double? {
        guard case .object(let fields)? = metadata else { return nil }
        for key in keys { if case .number(let value)? = fields[key], value.isFinite, value >= 0 { return value } }
        return nil
    }

    // theirs: ui/src/lib/artifact-card-data.ts#artifactUrl at dadbc495
    /// An address the person's devices open: the web's, and nothing that a machine here serves by
    /// its path, since a product's own file has no address.
    public static func address(_ value: String?) -> String? {
        guard let value, !value.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7F || $0 == "\\" }),
              let parts = URLComponents(string: value), ["http", "https"].contains(parts.scheme?.lowercased() ?? ""), parts.host?.isEmpty == false,
              parts.user == nil, parts.password == nil else { return nil }
        return value
    }

    // theirs: ui/src/lib/artifact-card-data.ts#artifactPreviewUrl at dadbc495
    /// A picture is drawn from bytes that are kept here, named by their sum; an address somebody
    /// chose is asked nothing.
    public static func isKept(_ picture: String) -> Bool { ItemTarget.isHex(picture, 64) }

    // theirs: ui/src/lib/issue-artifacts.ts#workProductHref at dadbc495
    /// Where a product's row leads, with its own address or with one its maker wrote beside it.
    public static func link(_ row: Engine.Product) -> String? { address(row.url) ?? address(text(row.metadata, "openPath")) ?? address(text(row.metadata, "url")) }

    // theirs: ui/src/lib/issue-artifacts.ts#documentDisplayTitle at dadbc495
    /// A document's title, else its key in words.
    public static func title(_ title: String?, key: String) -> String {
        if let title, title.trimmed.nilIfEmpty != nil { return title }
        let words = key.split(whereSeparator: { $0 == "-" || $0 == "_" }).joined(separator: " ").trimmed
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

/// The files of an item, each said once, and the ones that arrive (A-W13).
public enum ProductFiles {

    /// A file in an item's conversation.
    public struct Attached: Sendable, Equatable {
        public enum Author: Sendable { case agent, person }
        /// The sum of its bytes.
        public var id: String
        public var author: Author?
        /// It came with somebody's words.
        public var isInWords: Bool
        public init(id: String, author: Author? = nil, isInWords: Bool = false) { self.id = id; self.author = author; self.isInWords = isInWords }
    }

    // theirs: ui/src/lib/issue-artifacts.ts#isAgentAttachment at dadbc495
    /// With no author, an agent's, unless it came with words: a person's always do.
    public static func isAgents(_ file: Attached) -> Bool { file.author == .agent || (file.author == nil && !file.isInWords) }

    // theirs: ui/src/lib/issue-artifacts.ts#getAttachmentBackedWorkProductAttachmentIds at dadbc495
    public static func sums(_ products: [Engine.Product]) -> Set<String> { Set(products.compactMap(sum)) }

    /// The sum of a product that is a file of ours as it should be written.
    public static func sum(_ row: Engine.Product) -> String? {
        guard MarkdownProduct.file(row) != nil, let sha = ProductWords.text(row.metadata, "sha256"), ItemTarget.isHex(sha, 64) else { return nil }
        return sha
    }

    // theirs: ui/src/lib/issue-artifacts.ts#selectAgentArtifactAttachments at dadbc495
    public static func agents(_ files: [Attached], _ products: [Engine.Product]) -> [Attached] { all(files, products).filter(isAgents) }

    // theirs: ui/src/lib/issue-artifacts.ts#selectArtifactAttachments at dadbc495
    public static func all(_ files: [Attached], _ products: [Engine.Product]) -> [Attached] {
        let promoted = sums(products)
        return files.filter { !promoted.contains($0.id) }
    }

    // theirs: packages/shared/src/constants.ts#SYSTEM_ISSUE_DOCUMENT_KEYS at dadbc495
    static let system: Set<String> = ["continuation-summary", "pipeline-case-body"]

    // theirs: ui/src/lib/issue-artifacts.ts#isGeneralTaskDocumentKey at dadbc495
    /// Neither the plan, nor the review of a file, nor one the machine writes for itself.
    public static func isGeneral(_ key: String?) -> Bool {
        guard let key else { return false }
        return key.trimmed.lowercased() != "plan" && !MarkdownProduct.isKey(key) && !system.contains(key)
    }
}

// theirs: ui/src/hooks/useTaskArtifactArrival.ts#useTaskArtifactArrival at dadbc495
/// What is new among an item's files, so that a screen says it once: nothing is new twice, not
/// after it went away nor after a reading that failed.
public struct ProductArrivals: Sendable, Equatable {
    var item: String?
    var known: Set<String> = []
    public init() {}

    /// - Parameters: each nil while it is not read yet.
    /// - Returns: whether something came.
    public mutating func see(_ item: String?, files: [ProductFiles.Attached]?, products: [Engine.Product]?, documents: [(id: String, key: String)]?) -> Bool {
        if self.item != item { (self.item, known) = (item, []) }
        guard item != nil else { return false }
        var ids: [String] = (files ?? []).filter(ProductFiles.isAgents).map { "file:\($0.id)" }
        // A file that is attached and then delivered comes once.
        ids += (products ?? []).map { row in ProductFiles.sum(row).map { "file:\($0)" } ?? "product:\(row.id)" }
        ids += (documents ?? []).filter { $0.key != "plan" && !MarkdownProduct.isKey($0.key) }.map { "document:\($0.id)" }
        let before = known.count
        known.formUnion(ids)
        return known.count > before
    }
}
