import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The person's star on «Made» (A-W11) and a card's preview bytes (A-W13), on a real `lampd`: the
/// verb, its row in the store, the Inbox row that carries it, the Mac's road and the agent refused;
/// the bytes of a delivered table and picture given by the product's id, and nothing else.
enum MadeStarsSuite {

    typealias A = AgentAnswerSuite
    typealias V = ReviewRoadsSuite
    typealias D = ProductDeliverSuite
    typealias T = RequestTargetSuite

    static func stars(_ lampd: RealLampD) -> [String] {
        (try? RequestCircuitSuite.store(lampd)?.read { tx in try tx.query("SELECT item FROM madeStars ORDER BY item").compactMap { $0["item"]?.text } }) ?? []
    }

    /// Delivered by the person into the item `d1`: the products' ids, by file name.
    static func delivered(_ lampd: RealLampD, _ folder: String, _ files: [String: Data]) -> [String: String] {
        for (name, data) in files { try? data.write(to: URL(fileURLWithPath: folder + "/" + name)) }
        let out = D.deliver(lampd, files.keys.sorted().flatMap { ["--file", $0] }, cwd: folder)
        var ids: [String: String] = [:]
        for line in out.out.split(separator: "\n") {
            let words = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            if words.count > 1 { ids[(words[1] as NSString).lastPathComponent] = words[0] }
        }
        return ids
    }

    /// The smallest PNG there is: one pixel.
    static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=")!

    static let suite = TestSuite("lampd: what the person starred, and a card's bytes", [

        // theirs: server/src/__tests__/company-artifacts-service.test.ts › companyArtifactsService › returns only the caller's starred documents, including plan and human-authored documents, with cursor order
        TestCase("company :352: `lampd item product star` writes the row, the Inbox row carries when, a second star keeps the first time, --off takes it away") { t in
            guard let lampd = A.home(t), ReportLoopSuite.inReview(lampd) != nil else { return t.fail("no product") }
            let out = lampd.run(["item", "product", "star", "--item", "w"])
            t.expectEqual(out.code, 0, out.err)
            t.expectEqual(stars(lampd), ["w"])
            guard let first = V.row(lampd, "w")?.facts?.review?.starredAt else { return t.fail("no starredAt on the row") }
            // Starred again two minutes on: the row says the first time still.
            t.expectNil((try? V.desk(lampd).take(RegistroAction(item: "w", verb: .star), device: "mac", now: Date().addingTimeInterval(120))) ?? nil)
            t.expectEqual(V.row(lampd, "w")?.facts?.review?.starredAt, first, "the first time stands")
            t.expectEqual(lampd.run(["item", "product", "star", "--item", "w", "--off"]).code, 0)
            t.expectEqual(stars(lampd), [])
            t.expectNil(V.row(lampd, "w")?.facts?.review?.starredAt)
            t.expectEqual(lampd.run(["item", "product", "star", "--item", "nothing"]).code, 1, "no such item")
            t.expectEqual(LampDArguments.check(["item", "product", "star", "--item", "w", "--off"]), .run)
        },
        TestCase("the Mac's star over its link and the phone's words: the same row, from the desk the review verbs go through") { t in
            guard let lampd = A.home(t), ReportLoopSuite.inReview(lampd) != nil else { return t.fail("no product") }
            t.expectNil((try? V.desk(lampd).take(RegistroAction(item: "w", verb: .star), device: "mac", now: Date())) ?? nil)
            t.expectEqual(stars(lampd), ["w"])
            let words = NodeAction.itemArguments(RegistroAction(item: "w", verb: .star, on: false)).split(separator: " ")
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            t.expectEqual(lampd.run(["item"] + words).code, 0, words.joined(separator: " "))
            t.expectEqual(stars(lampd), [])
        },
        TestCase("m3: one card starred alone, by `--product` and by the Mac's road: the row's product carries when, its item does not; another item's card is refused") { t in
            guard let lampd = A.home(t), ReportLoopSuite.inReview(lampd) != nil else { return t.fail("no product") }
            guard let card = V.row(lampd, "w")?.facts?.review?.products.first?.id else { return t.fail("no card on w") }
            let out = lampd.run(["item", "product", "star", "--item", "w", "--product", card])
            t.expectEqual(out.code, 0, out.err)
            t.expectEqual(stars(lampd), [], "the item is not starred whole")
            t.expectNotNil(V.row(lampd, "w")?.facts?.review?.products.first { $0.id == card }?.starredAt, "the card carries its star")
            t.expectNil(V.row(lampd, "w")?.facts?.review?.starredAt)
            let words = NodeAction.itemArguments(RegistroAction(item: "w", verb: .star, option: card, on: false)).split(separator: " ")
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            t.expect(words.contains("--product"), words.joined(separator: " "))
            t.expectEqual(lampd.run(["item"] + words).code, 0, words.joined(separator: " "))
            t.expectNil(V.row(lampd, "w")?.facts?.review?.products.first { $0.id == card }?.starredAt, "unstarred")
            t.expectNil((try? V.desk(lampd).take(RegistroAction(item: "w", verb: .star, option: card), device: "mac", now: Date())) ?? nil)
            t.expectNotNil(V.row(lampd, "w")?.facts?.review?.products.first { $0.id == card }?.starredAt, "the Mac's road")
            t.expectEqual(lampd.run(["item", "product", "star", "--item", "w", "--product", "nothing"]).code, 1, "no such card on w")
        },
        // theirs: server/src/__tests__/company-artifacts-service.test.ts › companyArtifactsService › returns an empty starred view for agent callers
        TestCase("company :444: an agent stars nothing: refused by the desk, and by every road around who calls; nothing written") { t in
            guard let lampd = A.home(t), ReportLoopSuite.inReview(lampd) != nil else { return t.fail("no product") }
            var agent = V.desk(lampd)
            agent.caller = { .agent("a run of shop") }
            let refused = (try? agent.take(RegistroAction(item: "w", verb: .star), device: "mac", now: Date())) ?? nil
            t.expect(refused?.why.contains("star") == true, "\(String(describing: refused))")
            for (way, code, text) in AgentPlacesSuite.asAgent(lampd, ["item", "product", "star", "--item", "w"]) {
                t.expect(code != 0, "\(way): \(code) \(text)")
            }
            t.expectEqual(stars(lampd), [])
        },
        // theirs: ui/src/lib/artifact-card-data.test.ts › CSV artifact preview › uses authenticated attachment content with no redirects
        // theirs: ui/src/lib/artifact-card-data.test.ts › artifact metadata › loads optional thumbnails only through local authenticated attachment routes
        TestCase("card :100, :19: a delivered table and picture are given by id, a piece at a time; another item's, a page named .png, a link are not") { t in
            guard let (lampd, folder) = D.setUp(t) else { return }
            let ids = delivered(lampd, folder, ["data.csv": Data("Name,Count\nA,1\n".utf8), "chart.png": png, "fake.png": Data("<svg/>".utf8)])
            let bytes = ProductBytes(paths: V.paths(lampd))
            guard let csv = ids["data.csv"], let chart = ids["chart.png"], let fake = ids["fake.png"] else { return t.fail("delivered: \(ids)") }
            let table = bytes.give(.product(csv, item: "d1"))
            t.expectNil(table.why)
            t.expectEqual(table.product, csv)
            t.expectEqual(table.last, true)
            t.expectEqual(table.data.flatMap { Data(base64Encoded: $0) }.flatMap { try? CsvPreview($0).rows }, [["A", "1"]])
            t.expectEqual(bytes.give(.product(chart, item: "d1")).data.flatMap { Data(base64Encoded: $0) }, png)
            t.expect(bytes.give(.product(fake, item: "d1")).why?.contains("PNG") == true, "a page named .png")
            P.item(lampd, "d2")
            t.expect(bytes.give(.product(csv, item: "d2")).why != nil, "another item's")
            let link = ProductCircuitSuite.add(lampd, "d1", ["--url", "https://example.com/data.csv"]).out.trimmed
            t.expect(bytes.give(.product(link, item: "d1")).why != nil, "a link")
            t.expect(bytes.give(.product("https://example.com/x.png", item: "d1")).why != nil, "an address")
        },
    ])

    typealias P = ProductCircuitSuite
}
