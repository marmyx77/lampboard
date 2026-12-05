import Foundation
import LampBoardCore

/// `lampd item attach` and `item file`: a picture or a document put in an item's conversation, and one of its own.
public enum ItemFilesCommand {

    /// Nil when it is another verb.
    public static func run(_ arguments: [String], paths: LampDPaths,
                           input: () -> Data = { FileHandle.standardInput.readData(ofLength: ItemFile.maxBytes + 1) }) -> (output: Data, problem: String?)? {
        let o = Options(Array(arguments.dropFirst(2)))
        switch arguments.dropFirst().first {
        case "attach":
            guard let item = o.value("item"), RegistroStore(paths: paths).state()[item] != nil else { return (Data(), "no such item") }
            do { return (Data((try ItemFiles(paths: paths).store(input(), item: item, name: o.value("name") ?? "").id + "\n").utf8), nil) } catch let refusal as ItemFiles.Refusal {
                return (Data(), refusal.why)
            } catch { return (Data(), "\(error)") }
        case "file":
            guard let item = o.value("item"), let file = o.value("file"), let data = ItemFiles(paths: paths).read(item: item, file: file) else {
                return (Data(), "that file is not kept here")
            }
            return (data, nil)
        default: return nil
        }
    }
}
