import Foundation
import LampBoardCore
import LampDKit

/// `lampd devices`: the phones that may reach this machine, and their keys.
func devicesVerb() {
    let store = DevicesStore(paths: paths)
    switch arguments.dropFirst().first {
    case "add":
        guard let name = option("name"), let read = option("read"), let action = option("action") else {
            fail("devices add needs --name, --read and --action")
        }
        let id = option("id") ?? DeviceIds.make(name: name, readKey: read)
        let from = option("from").map { $0.split(separator: ",").map(String.init) } ?? LocalNetworks.defaults()
        let command = option("command") ?? LampDInstall.commandPath(home: paths.home)
        switch DevicesStore.addition(id: id, name: name, readKey: read, actionKey: action, from: from, command: command) {
        case .failure(let error):
            fail("\(error): nothing was written")
        case .success(let addition):
            let outcome: DevicesStore.Outcome
            do { outcome = try store.add(addition) } catch { fail("\(error)", code: 1) }
            // Never "added" for keys that were there: the Mac keeps the id it
            // reads after "added" as one it carried, and revokes it at Forget.
            if outcome == .alreadyThere {
                print("already \(addition.id) (\(addition.name)): its keys were in place, nothing was written")
                exit(0)
            }
            print("added \(addition.id) (\(addition.name)) from \(addition.from)")
            print("  read key:   v1 only, through \(addition.command) v1-stdio")
            print("  action key: terminal, commands and files")
        }
    case "list":
        let listed = store.list()
        if listed.isEmpty { print("no device is paired") }
        for device in listed {
            let roles = device.roles.map(\.rawValue).joined(separator: "+")
            let entry = device.entry.map { "\($0.name), paired \(ISO8601DateFormatter().string(from: $0.pairedAt))"
                + ($0.lastSeenAt.map { ", seen \(ISO8601DateFormatter().string(from: $0))" } ?? "") } ?? "no entry in the register"
            print("\(device.id)  [\(roles.isEmpty ? "no lines" : roles)]  \(entry)")
        }
    case "revoke":
        guard arguments.count >= 3 else { fail("devices revoke <id>") }
        do {
            let had = try store.revoke(arguments[2])
            print(had ? "revoked \(arguments[2]): its lines are gone from authorized_keys" : "no device \(arguments[2])")
            exit(had ? 0 : 1)
        } catch {
            fail("\(error)", code: 1)
        }
    default:
        fail("devices add | list | revoke <id>")
    }
}
