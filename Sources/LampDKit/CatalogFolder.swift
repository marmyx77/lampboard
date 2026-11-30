import Foundation
import LampBoardCore

/// A folder read for a catalog or an audit: bytes, never a link out of it, and
/// nothing larger than a catalog's file kept in memory.
public enum CatalogFolder {

    /// - Parameter under: the folder inside `root` to read, its name kept in the paths.
    public static func read(_ root: String, under: String? = nil) -> CatalogSource {
        let fm = FileManager.default
        var files: [String: Data] = [:]
        var folders: Set<String> = []
        var problems: [String] = []
        let base = under.map { root + "/" + $0 } ?? root
        func visit(_ relative: String) {
            let full = relative.isEmpty ? root : root + "/" + relative
            guard let names = try? fm.contentsOfDirectory(atPath: full) else {
                problems.append("\(relative.isEmpty ? root : relative) could not be read.")
                return
            }
            for name in names.sorted() where name != ".git" && name != ".DS_Store" {
                let path = relative.isEmpty ? name : relative + "/" + name
                let at = root + "/" + path
                guard let attributes = try? fm.attributesOfItem(atPath: at), let type = attributes[.type] as? FileAttributeType else { continue }
                if type == .typeSymbolicLink {
                    problems.append("\(path) is a link; copy the file into the folder instead.")
                } else if type == .typeDirectory {
                    folders.insert(path)
                    visit(path)
                } else if type == .typeRegular {
                    let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
                    if size > CatalogInventory.maxBytes {
                        problems.append("\(path) exceeds \(CatalogInventory.maxBytes) bytes.")
                    } else if let data = fm.contents(atPath: at) {
                        files[path] = data
                    } else {
                        problems.append("\(path) could not be read.")
                    }
                } else {
                    problems.append("\(path) is neither a file nor a folder.")
                }
            }
        }
        let type = (try? fm.attributesOfItem(atPath: base))?[.type] as? FileAttributeType
        if type == .typeDirectory {
            if let under { folders.insert(under) }
            visit(under ?? "")
        } else if type == .typeSymbolicLink {
            problems.append("\(base) is a link.")
        } else if under == nil {
            problems.append("\(base) is not a folder.")
        }
        return CatalogSource(files: files, folders: folders, problems: problems)
    }
}
