import Foundation

/// `lampd work …` (lane C).
public enum WorkCommand {
    public static func main(_ arguments: [String], paths: LampDPaths) -> Int32 {
        FileHandle.standardError.write(Data("lampd: work: nothing here yet\n".utf8))
        return 2
    }
}
