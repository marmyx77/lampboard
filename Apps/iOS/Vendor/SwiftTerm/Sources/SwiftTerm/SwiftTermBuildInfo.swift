#if !SWIFTTERM_EMBEDDED
// Generated once for the vendored copy by upstream's own SwiftTermBuildInfoGenerator,
// run on upstream's checkout at the commit in Apps/iOS/Vendor/SwiftTerm/VENDORED.md
// (upstream generates it at every build with a SwiftPM plugin that reads its git).
// This file is generated. Do not edit it.

/// Source-control information for this SwiftTerm build.
public enum SwiftTermBuildInfo {
    /// The Git branch, if the build uses a branch checkout.
    public static let branch: String? = nil

    /// The exact Git tag for the current commit, if one is available.
    public static let tag: String? = "v1.99.0"

    /// The full Git commit identifier, if one is available.
    public static let commit: String? = "2dad6a1e516f755bed77cf9bbd09455062f54758"

    /// Whether the repository had uncommitted changes during the build.
    ///
    /// This value is `nil` when neither Git nor an environment fallback
    /// can determine the worktree state.
    public static let hasUncommittedChanges: Bool? = false

    /// A value suitable for display in logs and diagnostic output.
    ///
    /// This value uses the exact tag when available. Otherwise, it uses the
    /// first 12 characters of the commit identifier. It is `"unknown"` when
    /// the package has no Git information. Modified builds have a `-modified`
    /// suffix.
    public static let version: String = {
        let base = tag ?? commit.map { String($0.prefix(12)) } ?? "unknown"
        return hasUncommittedChanges == true ? "\(base)-modified" : base
    }()
}

#endif
