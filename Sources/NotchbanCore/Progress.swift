import Foundation

/// A repository's `PROGRESS.json`, kept by hand in its trunk checkout beside `KANBAN.md`: which release it reports,
/// which cards belong to it, the boards it spans, the road there, and the few sentences only a person can write.
/// Everything else in the report is read from the boards and their git history.
public struct ProgressPlan: Codable, Equatable, Sendable {
    /// One board of the release: a repository folder (relative to this file's folder) and the product it stands for.
    public struct Source: Codable, Equatable, Sendable {
        public var product: String
        public var path: String?
        /// The trunk branch whose history is read; the folder's checked-out branch when nil.
        public var branch: String?
        /// A file of cards moved off the board, relative to the board's folder; its cards count as Done.
        public var archive: String?
        public init(product: String, path: String? = nil, branch: String? = nil, archive: String? = nil) {
            self.product = product; self.path = path; self.branch = branch; self.archive = archive
        }
    }

    public struct Step: Codable, Equatable, Sendable {
        public var name: String
        /// The card the step stands for: its status comes from that card.
        public var card: String?
        /// "bitti", "simdi" or "sirada", for a step with no card; checked against the card when it has one.
        public var status: String?
        public var description: String?
    }

    /// A page of the repository's own (a self-contained HTML file its script writes), shown beside the report.
    public struct View: Codable, Equatable, Sendable {
        public var name: String
        public var file: String
    }

    public var release: String?
    /// `grup` values that put a card in the release ("2.13.0", "2.13"); every card counts when empty.
    public var groups: [String]?
    /// The boards of the release; this folder's own board when nil.
    public var boards: [Source]?
    public var road: [Step]?
    /// What comes next, in a sentence.
    public var next: String?
    /// Standing approval gates only (a release, sending an email): never a guess that someone is waited on.
    public var pending: String?
    public var views: [View]?
}

/// The report: four datasets every view draws from (the Mac, the phone, a Dashboard artifact, an offline page), with
/// the field names the existing dashboards read.
public struct ProgressReport: Codable, Equatable, Sendable, Identifiable {
    public struct Row: Codable, Equatable, Sendable {
        public var product: String, card: String, title: String, column: String, owner: String
        /// A Human Review card's `Needs:` line: only such a card waits for a decision.
        public var needs: String?
        enum CodingKeys: String, CodingKey {
            case product = "urun", card = "kart", title = "baslik", column = "bolum", owner = "sahip", needs = "gerek"
        }
    }

    public struct Day: Codable, Equatable, Sendable {
        public var date: String, product: String, done: Int, total: Int
        enum CodingKeys: String, CodingKey { case date = "tarih", product = "urun", done = "bitti", total = "toplam" }
    }

    public struct Step: Codable, Equatable, Sendable {
        public var order: Int, name: String, card: String?, status: String, description: String
        enum CodingKeys: String, CodingKey { case order = "sira", name = "ad", card = "kart", status = "durum", description = "aciklama" }
    }

    public struct Note: Codable, Equatable, Sendable {
        public var topic: String, text: String
        enum CodingKeys: String, CodingKey { case topic = "konu", text = "metin" }
    }

    /// A repository's own page, with its HTML when it is small enough to carry.
    public struct View: Codable, Equatable, Sendable {
        public var name: String, file: String
        public var html: String?
    }

    public var id: String { repo }
    /// The folder holding `PROGRESS.json`.
    public var repo: String
    public var release: String
    /// The day the report was made, YYYY-MM-DD.
    public var updated: String
    public var cards: [Row]
    public var days: [Day]
    public var road: [Step]
    public var notes: [Note]
    public var warnings: [String]
    public var views: [View]

    enum CodingKeys: String, CodingKey {
        case repo, release = "surum", updated = "guncelleme", cards = "kartlar", days = "gunluk", road = "yol"
        case notes = "notlar", warnings = "uyarilar", views = "gorunumler"
    }

    /// The release's cards by what they wait for. Agent Review is the agents' own check and never the owner's;
    /// a Human Review card waits for a decision only when it says what it needs.
    public struct Summary: Equatable, Sendable, Encodable {
        public var total = 0, done = 0, verified = 0, working = 0, checking = 0, deciding = 0, blocked = 0, queued = 0
        public var percent: Int { total == 0 ? 0 : done * 100 / total }

        enum CodingKeys: String, CodingKey {
            case total = "toplam", done = "bitti", verified = "dogrulandi", working = "calisiyor", checking = "dogrulama"
            case deciding = "karar", blocked = "engelli", queued = "sirada", percent = "yuzde"
        }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(total, forKey: .total); try c.encode(done, forKey: .done); try c.encode(verified, forKey: .verified)
            try c.encode(working, forKey: .working); try c.encode(checking, forKey: .checking); try c.encode(deciding, forKey: .deciding)
            try c.encode(blocked, forKey: .blocked); try c.encode(queued, forKey: .queued); try c.encode(percent, forKey: .percent)
        }
    }

    /// Written out as `ozet` too, so a page draws the counts instead of counting again; read back, it is ignored.
    private enum Extra: String, CodingKey { case summary = "ozet" }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(repo, forKey: .repo); try c.encode(release, forKey: .release); try c.encode(updated, forKey: .updated)
        try c.encode(cards, forKey: .cards); try c.encode(days, forKey: .days); try c.encode(road, forKey: .road)
        try c.encode(notes, forKey: .notes); try c.encode(warnings, forKey: .warnings); try c.encode(views, forKey: .views)
        var extra = encoder.container(keyedBy: Extra.self)
        try extra.encode(summary, forKey: .summary)
    }

    public var summary: Summary {
        var s = Summary()
        for row in cards {
            s.total += 1
            switch Column(rawValue: row.column) ?? .progress {
            case .done: s.done += 1
            case .verified: s.verified += 1
            case .agentReview: s.checking += 1
            case .review: if row.needs != nil { s.deciding += 1 } else { s.checking += 1 }
            case .blocked: s.blocked += 1
            case .backlog, .ready: s.queued += 1
            case .progress: s.working += 1
            }
        }
        return s
    }
}

extension ProgressPlan {
    /// A plan that names nothing: every card of the board counts.
    public static var everyCard: ProgressPlan { ProgressPlan() }
}

/// The one counting rule. Pure: the boards' text in, the report out; reading files and git is `ProgressLoader`'s.
public enum ProgressBuilder {
    /// A board as it is (or was on a day), with its archive.
    public struct Text: Sendable {
        public var board: String
        public var archive: String?
        public init(board: String, archive: String? = nil) { self.board = board; self.archive = archive }
    }

    /// The release's cards on one board: the board's own, then archived ones (Done) it no longer holds.
    public static func cards(_ text: Text, groups: [String]) -> [Card] {
        let wanted = Set(groups)
        let board = parse(text.board, archive: false)
        let ids = Set(board.map(\.id))
        let archived = text.archive.map { parse($0, archive: true) }?.filter { !ids.contains($0.id) } ?? []
        return (board + archived).filter { wanted.isEmpty || $0.group.map(wanted.contains) == true }
    }

    static func parse(_ text: String, archive: Bool) -> [Card] {
        if archive {
            // an archive is a list of cards, whatever its headings say: every one is Done
            let body = text.components(separatedBy: "\n").filter { !$0.hasPrefix("# ") && !$0.hasPrefix("## ") }
            return BoardParser.parse("# Kanban\n## Done\n" + body.joined(separator: "\n"), path: "")?.cards ?? []
        }
        return (BoardParser.parse(text, path: "") ?? BoardParser.parse("# Kanban\n" + text, path: ""))?.cards ?? []
    }

    /// The step's status as its card says: Done is "bitti", Blocked "engelli", Backlog and Ready "sirada", anything else "simdi".
    public static func status(of column: Column) -> String {
        switch column {
        case .done: "bitti"
        case .blocked: "engelli"
        case .backlog, .ready: "sirada"
        default: "simdi"
        }
    }

    /// - Parameters:
    ///   - current: each product's board now (the trunk checkout as it is on the disk).
    ///   - history: each product's board at the end of each day it changed (its last trunk commit that day).
    ///   - today: YYYY-MM-DD; the burn-up runs from the first day with release cards to here.
    public static func report(plan: ProgressPlan, repo: String, current: [(product: String, text: Text)],
                              history: [String: [(day: String, text: Text)]], views: [ProgressReport.View] = [],
                              today: String) -> ProgressReport {
        let groups = plan.groups ?? []
        var rows: [ProgressReport.Row] = []
        var warnings: [String] = []
        var byID: [String: Card] = [:]
        var unasked: [String] = []
        for (product, text) in current {
            for card in cards(text, groups: groups) {
                let needs = card.column == .review ? card.needs : nil
                rows.append(.init(product: product, card: card.id, title: card.title, column: card.column.rawValue,
                                  owner: card.owner ?? "", needs: needs))
                byID[card.id] = card
                if card.column == .review && needs == nil { unasked.append(card.id) }
            }
        }
        // one line for all of them: a board that never writes Needs: would otherwise bury the report in warnings
        if unasked.count == 1 {
            warnings.append("\(unasked[0]) is in Human Review without a Needs: line; it is counted as a check, not a decision.")
        } else if unasked.count > 1 {
            let named = unasked.prefix(3).joined(separator: ", ") + (unasked.count > 3 ? " and \(unasked.count - 3) more" : "")
            warnings.append("\(unasked.count) cards are in Human Review without a Needs: line (\(named)); they are counted as checks, not decisions.")
        }

        // burn-up: a product's state on a day is its last change on or before that day; today is the board as it is
        var counts: [String: [String: (done: Int, total: Int)]] = [:]
        for (product, days) in history {
            for (day, text) in days {
                let cards = cards(text, groups: groups)
                if !cards.isEmpty { counts[product, default: [:]][day] = (cards.filter { $0.column == .done }.count, cards.count) }
            }
        }
        for (product, _) in current {
            let mine = rows.filter { $0.product == product }
            if !mine.isEmpty { counts[product, default: [:]][today] = (mine.filter { $0.column == Column.done.rawValue }.count, mine.count) }
        }
        var days: [ProgressReport.Day] = []
        if let first = counts.values.flatMap(\.keys).min(), first <= today {
            for day in Self.days(from: first, to: today) {
                for (product, _) in current {
                    let known = counts[product] ?? [:]
                    let last = known.keys.filter { $0 <= day }.max()
                    let value = last.flatMap { known[$0] } ?? (0, 0)
                    days.append(.init(date: day, product: product, done: value.done, total: value.total))
                }
            }
        }

        var road: [ProgressReport.Step] = []
        for (i, step) in (plan.road ?? []).enumerated() {
            var status = step.status ?? "sirada"
            if let id = step.card {
                if let card = byID[id] {
                    let derived = Self.status(of: card.column)
                    if let written = step.status, written != derived {
                        warnings.append("Road step \(i + 1) says \"\(written)\" but \(id) is in \(card.column.rawValue): shown as \"\(derived)\".")
                    }
                    status = derived
                } else {
                    warnings.append("Road step \(i + 1) names \(id), which is not a card of this release.")
                }
            }
            road.append(.init(order: i + 1, name: step.name, card: step.card, status: status, description: step.description ?? ""))
        }

        var notes = [ProgressReport.Note(topic: "guncelleme", text: Self.spoken(today))]
        if let next = plan.next, !next.isEmpty { notes.append(.init(topic: "sirada", text: next)) }
        if let pending = plan.pending, !pending.isEmpty { notes.append(.init(topic: "bekleyen", text: pending)) }

        return ProgressReport(repo: repo, release: plan.release ?? "", updated: today, cards: rows, days: days,
                              road: road, notes: notes, warnings: warnings, views: views)
    }

    /// A repository whose `PROGRESS.json` could not be read: no figures, only why, so the view says it instead of hiding it.
    public static func broken(repo: String, today: String, why: String) -> ProgressReport {
        ProgressReport(repo: repo, release: "", updated: today, cards: [], days: [], road: [], notes: [], warnings: [why], views: [])
    }

    /// Every day from `first` to `last`, both included, as YYYY-MM-DD.
    static func days(from first: String, to last: String) -> [String] {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        guard var d = f.date(from: first), let end = f.date(from: last) else { return [last] }
        var out: [String] = []
        while d <= end, out.count < 3660 {
            out.append(f.string(from: d))
            d = d.addingTimeInterval(86_400)
        }
        return out
    }

    /// "2026-11-29" → "29 Kasım 2026".
    static func spoken(_ day: String) -> String {
        let months = ["Ocak", "Şubat", "Mart", "Nisan", "Mayıs", "Haziran", "Temmuz", "Ağustos", "Eylül", "Ekim", "Kasım", "Aralık"]
        let p = day.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1...12).contains(p[1]) else { return day }
        return "\(p[2]) \(months[p[1] - 1]) \(p[0])"
    }
}

#if os(macOS)
/// Reads a repository's `PROGRESS.json`, its boards and their trunk history, and builds the report.
public enum ProgressLoader {
    public static let file = "PROGRESS.json"
    /// A repository page larger than this stays on the Mac: the phone gets its name only.
    public static let viewLimit = 1_000_000

    public enum Failure: Error, CustomStringConvertible {
        case badPlan(String, String)
        public var description: String {
            switch self {
            case let .badPlan(path, why): "\(path) could not be read: \(why)"
            }
        }
    }

    /// With no `PROGRESS.json` a repository's report is its own board: every card, its own history.
    public static func plan(in repo: URL) throws -> ProgressPlan {
        let url = repo.appendingPathComponent(file)
        guard FileManager.default.fileExists(atPath: url.path) else { return ProgressPlan() }
        guard let data = try? Data(contentsOf: url) else { throw Failure.badPlan(url.path, "unreadable") }
        do { return try JSONDecoder().decode(ProgressPlan.self, from: data) } catch { throw Failure.badPlan(url.path, "\(error)") }
    }

    /// - Parameter history: a board folder's past days (see `history(of:branch:archive:)`); the app caches it.
    public static func report(repo: URL, today: String,
                              history: (URL, String?, String?) -> [(day: String, text: ProgressBuilder.Text)] = Self.history) throws -> ProgressReport {
        let plan = try plan(in: repo)
        let sources = plan.boards ?? [.init(product: repo.lastPathComponent)]
        var current: [(product: String, text: ProgressBuilder.Text)] = []
        var past: [String: [(day: String, text: ProgressBuilder.Text)]] = [:]
        var refused: [String] = []
        for var source in sources {
            // any repository's PROGRESS.json is read on its own: a branch never reaches git as an option
            if let branch = source.branch, branch.hasPrefix("-") || branch.contains(where: \.isWhitespace) {
                refused.append("\(source.product): branch \"\(branch)\" is not a branch name; the checked-out branch is read instead.")
                source.branch = nil
            }
            let dir = repo.appendingPathComponent(source.path ?? ".").standardizedFileURL
            let board = (try? String(contentsOf: dir.appendingPathComponent("KANBAN.md"), encoding: .utf8)) ?? ""
            let archive = source.archive.flatMap { try? String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8) }
            current.append((source.product, .init(board: board, archive: archive)))
            past[source.product] = history(dir, source.branch, source.archive)
        }
        // a page is an .html file inside this repository (symlinks resolved), nothing the Mac could launch
        let root = repo.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        let views = (plan.views ?? []).compactMap { view -> ProgressReport.View? in
            let url = repo.appendingPathComponent(view.file).standardizedFileURL.resolvingSymlinksInPath()
            guard url.path.hasPrefix(root), ["html", "htm"].contains(url.pathExtension.lowercased()) else {
                refused.append("View \"\(view.name)\" is not an .html file inside this repository; it is left out.")
                return nil
            }
            let size = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? Int) ?? .max
            let html = size <= viewLimit ? try? String(contentsOf: url, encoding: .utf8) : nil
            return .init(name: view.name, file: url.path, html: html)
        }
        var report = ProgressBuilder.report(plan: plan, repo: repo.standardizedFileURL.path, current: current, history: past,
                                            views: views, today: today)
        report.warnings = refused + report.warnings
        return report
    }

    /// The board (and archive) at the end of each day the trunk changed them: that day's last first-parent commit.
    public static func history(of dir: URL, branch: String?, archive: String?) -> [(day: String, text: ProgressBuilder.Text)] {
        let files = ["KANBAN.md"] + (archive.map { [$0] } ?? [])
        guard let log = git(["log", "--first-parent", "--format=%H %cs", "--end-of-options"] + (branch.map { [$0] } ?? []) + ["--"] + files, in: dir)
        else { return [] }
        var seen = Set<String>()
        var out: [(day: String, text: ProgressBuilder.Text)] = []
        for line in log.split(separator: "\n") {  // newest first: the first commit of a day is its last
            let parts = line.split(separator: " ")
            guard parts.count == 2, seen.insert(String(parts[1])).inserted else { continue }
            let sha = String(parts[0])
            let board = git(["show", "\(sha):./KANBAN.md"], in: dir) ?? ""
            let old = archive.flatMap { git(["show", "\(sha):./\($0)"], in: dir) }
            out.append((String(parts[1]), .init(board: board, archive: old)))
        }
        return out
    }

    /// The folder's trunk tip, to know when its history must be read again.
    public static func head(of dir: URL, branch: String?) -> String? {
        git(["rev-parse", "--verify", "--end-of-options", branch ?? "HEAD"], in: dir)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func git(_ args: [String], in dir: URL) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", dir.path] + args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }

    /// Today in the owner's time zone, YYYY-MM-DD.
    public static func today(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
}
#endif
