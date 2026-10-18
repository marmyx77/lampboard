// swift-tools-version:6.0

import PackageDescription

// SwiftTerm for the iPhone and iPad app, vendored (W3 of the mobile plan):
// upstream's library target only, from the commit VENDORED.md names, with the
// local patches it lists. Upstream's manifest also declares a fuzzer, a
// command-line tool, tests, a build-tool plugin that reads git, and packages
// for the portable (non-Apple) graphics; none of that is the app's, and the
// plugin's two outputs are checked in, generated once (VENDORED.md).
let package = Package(
    name: "SwiftTerm",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "SwiftTerm", targets: ["SwiftTerm"]),
    ],
    targets: [
        .target(name: "SwiftTerm", path: "Sources/SwiftTerm"),
    ],
    swiftLanguageModes: [.v6]
)
