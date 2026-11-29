import Foundation

/// The teams carried, read as any catalog is: where each sits, what it asks for (F15).
public enum CarriedTeams {

    static let places: [String: CatalogPlace] = [
        "core-exec-team": CatalogPlace(kind: .bundled, category: "company-defaults", slug: "core-exec-team"),
        "product-engineering": CatalogPlace(kind: .bundled, category: "software-development", slug: "product-engineering"),
        "product-design": CatalogPlace(kind: .bundled, category: "product", slug: "product-design"),
        "content-machine": CatalogPlace(kind: .optional, category: "content", slug: "content-machine"),
        "front-desk": CatalogPlace(kind: .optional, category: "communications", slug: "front-desk"),
    ]

    static let built: (manifest: CatalogManifest, problems: [String]) = {
        var files: [String: Data] = [:], problems: [String] = []
        for template in TeamCatalog.templates {
            guard let place = places[template.slug] else {
                problems.append("\(template.slug) has no place in the catalog.")
                continue
            }
            for (path, text) in template.files { files["\(place.path)/\(path)"] = Data(text.utf8) }
        }
        let made = CatalogBuilder.build(CatalogSource(files: files), carried: CarriedSkills.skills)
        return (made.manifest, problems + made.problems)
    }()

    public static var teams: [CatalogTeam] { built.manifest.teams }
    public static var problems: [String] { built.problems }

    public static func files(_ team: CatalogTeam) -> [String: String] { TeamCatalog.template(team.slug)?.files ?? [:] }
}
