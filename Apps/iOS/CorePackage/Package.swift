// swift-tools-version: 6.0
import PackageDescription

// The Core and NodeLink as the iPhone and iPad app takes them.
//
// WHY A SECOND MANIFEST
// The repository's own Package.swift also declares the Mac's vendored copy of
// SwiftTerm, a target named `SwiftTerm`; the app takes upstream SwiftTerm, whose
// target has the same name, and SwiftPM refuses two targets of one name in a
// graph even when nothing uses one of them. So the app reaches the same two
// targets through this manifest instead: `Sources/` here holds two symbolic
// links to the repository's own folders, not copies, and the dependencies below
// are the root manifest's, pinned the same way. Scripts/check-core-package.sh
// is the gate that says they have not drifted apart.
let sshPackages: [Package.Dependency] = [
    .package(url: "https://github.com/orlandos-nl/Citadel.git", revision: "ae8562f895de06ccb86fdb1cbb65fd99c8976e12"),
    .package(url: "https://github.com/Wellz26/swift-nio-ssh.git", revision: "d88989f3d3bb1dfb2a38ce4af598afbf7fc3095c"),
    .package(url: "https://github.com/apple/swift-nio.git", exact: "2.104.0"),
    .package(url: "https://github.com/apple/swift-crypto.git", "3.15.1"..<"4.0.0"),
]
let ssh: [Target.Dependency] = [
    .product(name: "Citadel", package: "Citadel"),
    .product(name: "NIOSSH", package: "swift-nio-ssh"),
    .product(name: "NIOCore", package: "swift-nio"),
    .product(name: "NIOPosix", package: "swift-nio"),
    .product(name: "Crypto", package: "swift-crypto"),
]

let package = Package(
    name: "LampBoardMobileCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "LampBoardCore", targets: ["LampBoardCore"]),
        .library(name: "LampBoardNodeLink", targets: ["LampBoardNodeLink"]),
    ],
    dependencies: sshPackages,
    targets: [
        .target(name: "LampBoardCore", path: "Sources/LampBoardCore",
                swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "LampBoardNodeLink", dependencies: ["LampBoardCore"] + ssh, path: "Sources/LampBoardNodeLink",
                swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
