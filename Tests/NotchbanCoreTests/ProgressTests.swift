import XCTest
@testable import NotchbanCore

final class ProgressTests: XCTestCase {
    private func board(_ sections: [(String, [String])]) -> String {
        "# Kanban\n" + sections.map { name, cards in "## \(name)\n" + cards.joined(separator: "\n") }.joined(separator: "\n")
    }
    private func card(_ id: String, _ grup: String? = "2.13", owner: String? = nil, extra: String = "") -> String {
        var meta: [String] = []
        if let grup { meta.append("\"grup\":\"\(grup)\"") }
        if let owner { meta.append("\"owner\":\"\(owner)\"") }
        return "### \(id) — Title \(id)\n<!-- squawk:{\(meta.joined(separator: ","))} -->\n\(extra)\n"
    }

    func testReleaseCardsFilterByGroupAndArchiveCountsDoneUnlessOnTheBoard() {
        let text = ProgressBuilder.Text(
            board: board([("In Progress", [card("A-1"), card("A-2", "3.0")]), ("Done", [card("A-3", "2.13.0")])]),
            archive: "# Arşiv\n## Eski\n" + card("A-1") + card("A-9"))
        let cards = ProgressBuilder.cards(text, groups: ["2.13", "2.13.0"])
        XCTAssertEqual(cards.map(\.id), ["A-1", "A-3", "A-9"], "3.0 left out; A-1 on the board wins over its archived copy")
        XCTAssertEqual(cards.first { $0.id == "A-1" }?.column, .progress)
        XCTAssertEqual(cards.first { $0.id == "A-9" }?.column, .done)
        XCTAssertEqual(ProgressBuilder.cards(text, groups: []).count, 4, "no groups: every card")
    }

    func testANumericGrupReadsAsItsText() {
        let text = "# Kanban\n## Ready\n### N-1 — x\n<!-- squawk:{\"grup\":2.13} -->\n"
        XCTAssertEqual(ProgressBuilder.cards(.init(board: text), groups: ["2.13"]).map(\.id), ["N-1"])
    }

    func testBurnUpCarriesUnchangedDaysAndEndsOnTheBoardAsItIs() {
        let plan = ProgressPlan(release: "2.13", groups: ["2.13"])
        let day1 = board([("Ready", [card("A-1"), card("A-2")])])
        let day3 = board([("Ready", [card("A-2")]), ("Done", [card("A-1")])])
        let now = board([("Done", [card("A-1"), card("A-2")]), ("Ready", [card("A-3")])])
        let other = board([("Ready", [card("F-1")])])
        let report = ProgressBuilder.report(
            plan: plan, repo: "/r", current: [("Studio", .init(board: now)), ("Flow", .init(board: other))],
            history: ["Studio": [("2026-11-03", .init(board: day3)), ("2026-11-01", .init(board: day1))]],
            today: "2026-11-04")
        let studio = report.days.filter { $0.product == "Studio" }.map { "\($0.date) \($0.done)/\($0.total)" }
        XCTAssertEqual(studio, ["2026-11-01 0/2", "2026-11-02 0/2", "2026-11-03 1/2", "2026-11-04 2/3"])
        let flow = report.days.filter { $0.product == "Flow" }.map { "\($0.done)/\($0.total)" }
        XCTAssertEqual(flow, ["0/0", "0/0", "0/0", "0/1"], "a product with no history starts empty and joins today")
        XCTAssertEqual(report.cards.count, 4)
    }

    /// Any repository's PROGRESS.json is read unasked: no branch reaches git as an option, and a page is an .html file
    /// inside the repository, never something the Mac could launch.
    func testARepositoryWithoutAPlanReportsItsOwnBoardEveryCard() throws {
        let fm = FileManager.default
        let repo = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: repo, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: repo) }
        let text = board([("Ready", [card("A-1", nil)]), ("Done", [card("A-2", "1.0"), card("A-3", nil)])])
        try text.write(to: repo.appendingPathComponent("KANBAN.md"), atomically: true, encoding: .utf8)
        var read: [URL] = []
        let report = try ProgressLoader.report(repo: repo, today: "2026-11-29") { dir, _, _ in read.append(dir); return [] }
        XCTAssertEqual(read, [repo.standardizedFileURL])
        XCTAssertEqual(report.repo, repo.standardizedFileURL.path)
        XCTAssertEqual(report.release, "")
        XCTAssertEqual(Set(report.cards.map(\.card)), ["A-1", "A-2", "A-3"])
        XCTAssertTrue(report.road.isEmpty)
        XCTAssertTrue(report.warnings.isEmpty)
    }

    func testAPlanCannotPassGitAnOptionOrPointAtAFileOutsideItsRepository() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let repo = base.appendingPathComponent("repo")
        try fm.createDirectory(at: repo, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        try "<p>outside</p>".write(to: base.appendingPathComponent("outside.html"), atomically: true, encoding: .utf8)
        try "<p>page</p>".write(to: repo.appendingPathComponent("page.html"), atomically: true, encoding: .utf8)
        try "echo hi".write(to: repo.appendingPathComponent("run.command"), atomically: true, encoding: .utf8)
        try "# Kanban\n## Done\n".write(to: repo.appendingPathComponent("KANBAN.md"), atomically: true, encoding: .utf8)
        let plan = #"{"boards":[{"product":"P","branch":"--output=/tmp/x"}],"views":[{"name":"ok","file":"page.html"},"#
            + #"{"name":"up","file":"../outside.html"},{"name":"run","file":"run.command"}]}"#
        try plan.write(to: repo.appendingPathComponent("PROGRESS.json"), atomically: true, encoding: .utf8)
        var branches: [String?] = []
        let report = try ProgressLoader.report(repo: repo, today: "2026-11-29") { _, branch, _ in branches.append(branch); return [] }
        XCTAssertEqual(branches, [nil])
        XCTAssertEqual(report.views.map(\.name), ["ok"])
        XCTAssertEqual(report.views.first?.html, "<p>page</p>")
        XCTAssertEqual(report.warnings.count, 3)
    }

    func testRoadStepStatusComesFromItsCardAndAMismatchWarns() {
        var plan = ProgressPlan(release: "2.13", groups: ["2.13"])
        plan.road = [.init(name: "Code", card: "A-1", status: "simdi"), .init(name: "Ship", card: nil, status: "sirada"),
                     .init(name: "Gone", card: "Z-9"), .init(name: "Stuck", card: "A-4")]
        let report = ProgressBuilder.report(plan: plan, repo: "/r",
                                            current: [("Studio", .init(board: board([("Done", [card("A-1")]), ("Blocked", [card("A-4")])])))],
                                            history: [:], today: "2026-11-04")
        XCTAssertEqual(report.road.map(\.status), ["bitti", "sirada", "sirada", "engelli"])
        XCTAssertEqual(report.road.map(\.order), [1, 2, 3, 4])
        XCTAssertTrue(report.warnings.contains { $0.contains("step 1") && $0.contains("Done") })
        XCTAssertTrue(report.warnings.contains { $0.contains("Z-9") })
    }

    func testOnlyAHumanReviewCardWithNeedsWaitsForADecision() {
        let text = board([
            ("Agent Review", [card("A-1", extra: "Check: run the migration")]),
            ("Human Review", [card("A-2", extra: "Needs: approve the release"), card("A-3")]),
            ("Blocked", [card("A-4")]), ("Verified", [card("A-5")]), ("Done", [card("A-6")]), ("Ready", [card("A-7")]),
        ])
        let report = ProgressBuilder.report(plan: .init(groups: ["2.13"]), repo: "/r", current: [("S", .init(board: text))],
                                            history: [:], today: "2026-11-04")
        let s = report.summary
        XCTAssertEqual([s.total, s.done, s.verified, s.checking, s.deciding, s.blocked, s.queued], [7, 1, 1, 2, 1, 1, 1])
        XCTAssertEqual(report.cards.first { $0.card == "A-2" }?.needs, "approve the release")
        XCTAssertNil(report.cards.first { $0.card == "A-1" }?.needs)
        XCTAssertTrue(report.warnings.contains { $0.hasPrefix("A-3") })
    }

    func testHumanReviewCardsWithoutNeedsShareOneWarning() {
        let text = board([("Human Review", ["A-1", "A-2", "A-3", "A-4", "A-5"].map { card($0) })])
        let report = ProgressBuilder.report(plan: .init(groups: ["2.13"]), repo: "/r", current: [("S", .init(board: text))],
                                            history: [:], today: "2026-11-04")
        XCTAssertEqual(report.warnings, ["5 cards are in Human Review without a Needs: line (A-1, A-2, A-3 and 2 more); "
                                         + "they are counted as checks, not decisions."])
    }

    func testTheReportKeepsTheDashboardsFieldNames() throws {
        var plan = ProgressPlan(release: "2.13", groups: ["2.13"])
        plan.next = "Trial install"; plan.pending = "The release asks first."
        let report = ProgressBuilder.report(plan: plan, repo: "/r", current: [("S", .init(board: board([("Done", [card("A-1", owner: "agent:x")])])))],
                                            history: [:], today: "2026-11-29")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["repo", "surum", "guncelleme", "kartlar", "gunluk", "yol", "notlar", "uyarilar", "gorunumler", "ozet"])
        XCTAssertEqual(json["ozet"] as? [String: Int], ["toplam": 1, "bitti": 1, "dogrulandi": 0, "calisiyor": 0, "dogrulama": 0,
                                                        "karar": 0, "engelli": 0, "sirada": 0, "yuzde": 100])
        XCTAssertEqual(try JSONDecoder().decode(ProgressReport.self, from: JSONEncoder().encode(report)), report)
        let row = try XCTUnwrap((json["kartlar"] as? [[String: Any]])?.first)
        XCTAssertEqual(row["urun"] as? String, "S"); XCTAssertEqual(row["bolum"] as? String, "Done"); XCTAssertEqual(row["sahip"] as? String, "agent:x")
        let day = try XCTUnwrap((json["gunluk"] as? [[String: Any]])?.first)
        XCTAssertEqual(Set(day.keys), ["tarih", "urun", "bitti", "toplam"])
        XCTAssertEqual(report.notes.map(\.topic), ["guncelleme", "sirada", "bekleyen"])
        XCTAssertEqual(report.notes.first?.text, "29 Kasım 2026")
    }
}
