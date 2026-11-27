import Foundation

/// The one line that lets this phone into a machine running `lampd` (gesture 17
/// of the mobile plan): run once there, as the account LampBoard logs in as.
///
/// `lampd devices add` writes two lines in that account's `authorized_keys`,
/// marked as this device's: the read key forced to `lampd v1-stdio` (the
/// lights, nothing else), the action key with `restrict,pty` (terminals,
/// commands, files). Every other line of the file stays as it was. From the Mac
/// 2.4 the Mac runs the same command when the phone is paired.
enum DeviceGesture {

    /// What `lampd` accepts as a name: 1 to 40 characters, no control characters.
    static let nameLimit = 40

    /// The command, on one line so that it pastes whole into any shell.
    static func command(name: String, readKey: String, actionKey: String) -> String {
        "lampd devices add --name \(quoted(deviceName(name))) --read \(quoted(readKey)) --action \(quoted(actionKey))"
    }

    /// The device's own name, as `lampd` will take it; the kind of device when it has none.
    /// It comes from the device at run time (`UIDevice.current.name`): nothing of a
    /// person's is written in the app.
    static func deviceName(_ raw: String, fallback: String = "iPhone") -> String {
        let cleaned = String(raw.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
            .trimmingCharacters(in: .whitespaces)
        let name = cleaned.isEmpty ? fallback : cleaned
        return String(name.prefix(nameLimit)).trimmingCharacters(in: .whitespaces)
    }

    /// Single quotes for a POSIX shell: nothing inside them is special but the quote itself.
    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
