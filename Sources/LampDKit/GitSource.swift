import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// A skill or a team taken from a repository, at one commit: fetched into a bare
/// repository of its own, read blob by blob, and thrown away. Nothing is checked
/// out and nothing in it is run; only https, no redirect, no credentials, no
/// configuration of the person's.
public struct GitSource {

    public struct Tree: Equatable {
        public var locator: String
        public var commit: String
        /// The skill's own, by the path in its folder.
        public var files: [String: Data]
        public var slug: String?
    }

    /// The address git is given, and the protocols it may use: the tests read a
    /// folder, and nothing else does.
    let address: (String) -> String
    let protocols: [String]
    let tool: String
    /// The addresses a host has, as bytes: judged, and then the only one git asks.
    let resolve: (String) -> [[UInt8]]

    public static let live = GitSource(address: { $0 }, protocols: ["https"], tool: "/usr/bin/env", resolve: HostLookup.addresses)

    public init(address: @escaping (String) -> String, protocols: [String], tool: String = "/usr/bin/env",
                resolve: @escaping (String) -> [[UInt8]] = HostLookup.addresses) {
        self.resolve = resolve
        self.address = address
        self.protocols = protocols
        self.tool = tool
    }

    static let maxFiles = 2000, maxTotal = 16 << 20

    /// A source a person pasted: the repository, the folder in it, the commit.
    public func skill(_ source: SkillSource) throws -> Tree {
        let at = try RepositoryAddress.parse(source.source)
        return try read(at, ref: source.source.contains("/tree/") || source.source.contains("/blob/") ? at.ref : "HEAD", folder: at.folder, slug: source.skill)
    }

    /// The same place again, for an update.
    public func again(_ locator: String) throws -> Tree {
        let parts = locator.components(separatedBy: "#")
        guard parts.count == 2 else { throw SkillShelf.Problem("\(locator) is no place in a repository") }
        return try read(try RepositoryAddress.parse(parts[0]), ref: "HEAD", folder: parts[1], slug: nil)
    }

    /// A team's folder, at a commit the person names or the branch's now.
    public func team(_ address: RepositoryAddress) throws -> Tree {
        try read(address, ref: address.ref == "main" ? "HEAD" : address.ref, folder: address.folder, slug: nil, entry: TeamFormat.entry)
    }

    private func read(_ at: RepositoryAddress, ref: String, folder: String, slug: String?, entry: String = "SKILL.md") throws -> Tree {
        guard !ref.hasPrefix("-"), ref.range(of: #"^[A-Za-z0-9._/-]+\z"#, options: .regularExpression) != nil else { throw SkillShelf.Problem("\"\(ref)\" is no branch, tag or commit") }
        let repository = "https://\(at.host)/\(at.owner)/\(at.repository)"
        // A public name may be pointed anywhere: every address it has is judged, and git is held to one of them.
        let found = resolve(at.host)
        guard !found.isEmpty else { throw SkillShelf.Problem("\(at.host) is not there") }
        guard found.allSatisfy(PublicHost.isPublic(bytes:)) else { throw SkillShelf.Problem("\(at.host) is a machine of the local network") }
        let pin = ["-c", "http.curloptResolve=\(at.host):443:\(HostLookup.text(found[0]))"]
        let work = NSTemporaryDirectory() + "lampd-git-\(UUID().uuidString)"
        try LampDPaths.makeDirectory(work)
        defer { try? FileManager.default.removeItem(atPath: work) }
        _ = try git(["init", "-q", "--bare", "."], in: work)
        _ = try git(["fetch", "-q", "--depth", "1", "--no-tags", "--no-recurse-submodules", address(repository), ref], in: work, pin)
        let commit = String(decoding: try git(["rev-parse", "FETCH_HEAD^{commit}"], in: work), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard SkillNeed.isCommit(commit) else { throw SkillShelf.Problem("\(repository) gave no commit") }
        let list = try git(["ls-tree", "-r", "-z", "--long", commit], in: work)
        let entries = list.split(separator: 0).compactMap { Entry(String(decoding: $0, as: UTF8.self)) }
        let place = try Self.place(entries, folder: folder, slug: slug, entry: entry)
        var files: [String: Data] = [:], total = 0
        for one in entries where place.isEmpty || one.path.hasPrefix(place + "/") {
            let path = place.isEmpty ? one.path : String(one.path.dropFirst(place.count + 1))
            // At the root, a skill takes its own support folders and not the repository.
            if place.isEmpty, entry == "SKILL.md", path != entry, !SkillScan.rootFolders.contains(where: { path.hasPrefix($0 + "/") }) { continue }
            guard one.mode == "100644" || one.mode == "100755" else { throw SkillShelf.Problem("refused: \(path) is a link, or another repository") }
            total += one.size
            guard one.size <= CatalogInventory.maxBytes, total <= Self.maxTotal, files.count < Self.maxFiles else { throw SkillShelf.Problem("refused: \(path) and the files with it are too large") }
            files[path] = try git(["cat-file", "blob", one.object], in: work)
        }
        return Tree(locator: repository + "#" + place, commit: commit, files: files, slug: place.isEmpty ? nil : (place as NSString).lastPathComponent)
    }

    struct Entry {
        let mode: String, object: String, size: Int, path: String
        init?(_ line: String) {
            let halves = line.split(separator: "\t", maxSplits: 1).map(String.init)
            guard halves.count == 2 else { return nil }
            let f = halves[0].split(separator: " ").map(String.init)
            guard f.count == 4 else { return nil }
            (mode, object, size, path) = (f[0], f[2], Int(f[3]) ?? 0, halves[1])
        }
    }

    /// The folder of the one asked for; with more than one and none asked, which there are.
    static func place(_ entries: [Entry], folder: String, slug: String?, entry: String) throws -> String {
        let folder = folder.split(separator: "/").map(String.init).filter { $0 != "." }.joined(separator: "/")
        let all = entries.map(\.path).filter { $0 == entry || $0.hasSuffix("/" + entry) }.map { $0 == entry ? "" : String($0.dropLast(entry.count + 1)) }
        let inside = folder.isEmpty ? all : all.filter { $0 == folder || $0.hasPrefix(folder + "/") }
        if let slug {
            let named = inside.filter { ($0 as NSString).lastPathComponent == slug }
            guard named.count == 1 else { throw SkillShelf.Problem(named.isEmpty ? "no skill \"\(slug)\" there" : "more than one \"\(slug)\": \(named.joined(separator: ", "))") }
            return named[0]
        }
        if inside.contains(folder) { return folder }
        guard inside.count == 1 else { throw SkillShelf.Problem(inside.isEmpty ? "no \(entry) there" : "more than one, say which: \(inside.sorted().joined(separator: ", "))") }
        return inside[0]
    }

    private func git(_ arguments: [String], in folder: String, _ more: [String] = []) throws -> Data {
        var config = ["-c", "protocol.allow=never", "-c", "http.followRedirects=false", "-c", "core.hooksPath=/dev/null", "-c", "credential.helper="]
        config += more
        for p in protocols { config += ["-c", "protocol.\(p).allow=always"] }
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = (tool == "/usr/bin/env" ? ["git"] : []) + config + arguments
        process.currentDirectoryURL = URL(fileURLWithPath: folder)
        process.environment = ["PATH": ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin", "HOME": folder, "GIT_CONFIG_NOSYSTEM": "1",
                               "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_TERMINAL_PROMPT": "0", "GIT_ASKPASS": "/bin/false", "LC_ALL": "C"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw SkillShelf.Problem("git is not here") }
        let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: deadline)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        deadline.cancel()
        guard process.terminationStatus == 0 else { throw SkillShelf.Problem("git \(arguments[0]) failed: the repository, or what was asked of it, is not there") }
        return data
    }
}

/// A name's addresses, by the machine's resolver.
public enum HostLookup {

    public static func addresses(_ host: String) -> [[UInt8]] {
        if let bytes = HostBytes.read(host) { return bytes.isEmpty ? [] : [bytes] }
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        #if canImport(Glibc)
        hints.ai_socktype = Int32(SOCK_STREAM.rawValue)
        #else
        hints.ai_socktype = SOCK_STREAM
        #endif
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, "443", &hints, &list) == 0 else { return [] }
        defer { freeaddrinfo(list) }
        var out: [[UInt8]] = [], at = list
        while let one = at {
            if let a = one.pointee.ai_addr {
                if one.pointee.ai_family == AF_INET {
                    out.append(a.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { p in withUnsafeBytes(of: p.pointee.sin_addr) { Array($0) } })
                } else if one.pointee.ai_family == AF_INET6 {
                    out.append(a.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { p in withUnsafeBytes(of: p.pointee.sin6_addr) { Array($0) } })
                }
            }
            at = one.pointee.ai_next
        }
        return out
    }

    static func text(_ bytes: [UInt8]) -> String {
        if bytes.count == 4 { return bytes.map { String($0) }.joined(separator: ".") }
        return "[" + stride(from: 0, to: bytes.count, by: 2).map { String(UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]), radix: 16) }.joined(separator: ":") + "]"
    }
}
