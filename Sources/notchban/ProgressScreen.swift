import AppKit
import Charts
import NotchbanCore
import SwiftUI

/// The board's third screen: a release's progress, from a repository's `PROGRESS.json` and its boards' trunk history.
/// Agent Review is the agents' own check; only a Human Review card that says what it needs waits for a decision.
struct ProgressScreen: View {
    @EnvironmentObject var model: Model
    @ObservedObject var state: BoardState
    let board: Board

    var body: some View {
        let own = (board.path as NSString).deletingLastPathComponent
        if let report = model.progress.first(where: { $0.repo == state.progressRepo }) ?? model.progress.first(where: { $0.repo == own })
            ?? model.progress.first {
            ScrollView { content(report).padding(.horizontal, 24).padding(.vertical, 18) }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "chart.line.uptrend.xyaxis").font(.system(size: 28)).foregroundStyle(.secondary)
                Text("No progress report yet").font(.system(size: 15, weight: .bold))
                Text("A repository shows one here once its root holds a PROGRESS.json beside its KANBAN.md. The progress skill sets it up.")
                    .font(.system(size: 12.5)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func content(_ r: ProgressReport) -> some View {
        let s = r.summary
        return VStack(alignment: .leading, spacing: 22) {
            header(r, s)
            if !r.warnings.isEmpty { Warnings(lines: r.warnings) }
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 10) {
                    Heading("Burn-up", detail: "cards done and the release's cards, day by day")
                    BurnUp(days: r.days).frame(height: 220)
                    Products(rows: r.cards)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 18) {
                    if !r.road.isEmpty { Road(steps: r.road) }
                    Notes(notes: r.notes)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            HStack(alignment: .top, spacing: 28) {
                CardList(title: "Needs a decision", detail: "Human Review, with what it needs",
                         rows: r.cards.filter { $0.needs != nil }, tint: Theme.column(.review), line: { $0.needs ?? "" })
                CardList(title: "Blocked", detail: "waits for other work or a blocker to clear",
                         rows: r.cards.filter { $0.column == Column.blocked.rawValue }, tint: Theme.alarm, line: { _ in "" })
            }
        }
    }

    private func header(_ r: ProgressReport, _ s: ProgressReport.Summary) -> some View {
        HStack(alignment: .center, spacing: 22) {
            ZStack {
                Circle().stroke(Theme.well, lineWidth: 8)
                Circle().trim(from: 0, to: CGFloat(s.percent) / 100).stroke(Theme.good, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(s.percent)%").font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
            }
            .frame(width: 78, height: 78)
            .accessibilityElement().accessibilityLabel("\(s.done) of \(s.total) cards done, \(s.percent) percent")
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(r.release.isEmpty ? (r.repo as NSString).lastPathComponent : r.release).font(.system(size: 22, weight: .bold))
                    if model.progress.count > 1 { picker(r) }
                }
                Text("\(s.done) of \(s.total) cards done · \((r.repo as NSString).abbreviatingWithTildeInPath) · \(r.updated)")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                if !r.views.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(r.views, id: \.file) { view in
                            Button { Self.openInBrowser(view.file) } label: {
                                Label(view.name, systemImage: "doc.richtext").font(.system(size: 11.5, weight: .semibold))
                            }
                            .buttonStyle(.plain).padding(.horizontal, 10).frame(height: 24)
                            .background(Capsule().fill(Theme.well))
                            .help("Open \((view.file as NSString).lastPathComponent), the repository's own page")
                        }
                    }
                    .padding(.top, 4)
                }
            }
            Spacer(minLength: 12)
            Tiles(summary: s)
        }
    }

    /// A repository's page opens in the default browser, never in whatever app claims the file: only an .html file
    /// gets this far (`ProgressLoader` drops the rest), and a browser is all it is opened with.
    static func openInBrowser(_ file: String) {
        let url = URL(fileURLWithPath: file)
        guard ["html", "htm"].contains(url.pathExtension.lowercased()),
              let browser = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!) else { return }
        NSWorkspace.shared.open([url], withApplicationAt: browser, configuration: NSWorkspace.OpenConfiguration())
    }

    private func picker(_ current: ProgressReport) -> some View {
        Menu {
            ForEach(model.progress) { r in
                Button("\(r.release.isEmpty ? "" : r.release + " · ")\((r.repo as NSString).lastPathComponent)") { state.progressRepo = r.repo }
            }
        } label: {
            Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("Another repository's report")
    }
}

/// The release's cards by what they wait for, in the order they move.
private struct Tiles: View {
    let summary: ProgressReport.Summary
    var body: some View {
        let s = summary
        let tiles: [(Int, String, Color)] = [
            (s.done, "done", Theme.good), (s.verified, "verified", Theme.column(.verified)),
            (s.working, "in progress", Theme.column(.progress)), (s.checking, "waiting for a check", Theme.column(.agentReview)),
            (s.deciding, "needs a decision", Theme.column(.review)), (s.blocked, "blocked", Theme.alarm), (s.queued, "queued", Theme.slate),
        ]
        HStack(spacing: 8) {
            ForEach(tiles, id: \.1) { value, label, tint in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(value)").font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(tint)
                    Text(label).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 78, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.card))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.cardStroke))
                .opacity(value == 0 ? 0.5 : 1)
                .accessibilityElement().accessibilityLabel("\(value) \(label)")
            }
        }
    }
}

private struct Heading: View {
    let title: String, detail: String
    init(_ title: String, detail: String) { self.title = title; self.detail = detail }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.system(size: 14, weight: .bold))
            Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary)
        }
    }
}

/// Done cards against the release's cards, summed over its products, one point a day.
private struct BurnUp: View {
    let days: [ProgressReport.Day]
    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    var body: some View {
        let points = Dictionary(grouping: days, by: \.date).compactMap { date, rows -> (Date, Int, Int)? in
            Self.day.date(from: date).map { ($0, rows.reduce(0) { $0 + $1.done }, rows.reduce(0) { $0 + $1.total }) }
        }.sorted { $0.0 < $1.0 }
        if points.count < 2 {
            Text(BurnUp.tooShort(points.first.map { ($0.1, $0.2) }))
                .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Chart {
                ForEach(points, id: \.0) { date, done, total in
                    AreaMark(x: .value("Day", date, unit: .day), y: .value("Done", done)).foregroundStyle(Theme.good.opacity(0.18))
                    LineMark(x: .value("Day", date, unit: .day), y: .value("Cards", done), series: .value("Line", "Done"))
                        .foregroundStyle(Theme.good).lineStyle(StrokeStyle(lineWidth: 2))
                    LineMark(x: .value("Day", date, unit: .day), y: .value("Cards", total), series: .value("Line", "Release"))
                        .foregroundStyle(Theme.slate).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
            }
            .chartYAxis { AxisMarks(position: .leading) }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 6)) { AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
            .accessibilityLabel(points.last.map { "Burn-up: \($0.1) of \($0.2) cards done on the last day" } ?? "Burn-up")
        }
    }

    /// One day draws no line: say what there is, and where the rest comes from.
    static func tooShort(_ today: (done: Int, total: Int)?) -> String {
        guard let today else { return "No history yet: the burn-up starts with the first trunk commit of a release card." }
        return "Only today so far: \(today.done) of \(today.total) cards done. The line starts on the second day the trunk's "
            + "history holds the board; a KANBAN.md git does not track stays at today."
    }
}

/// Each product's share of the release: done, then the rest.
private struct Products: View {
    let rows: [ProgressReport.Row]
    var body: some View {
        let products = rows.reduce(into: [String]()) { if !$0.contains($1.product) { $0.append($1.product) } }
        VStack(alignment: .leading, spacing: 8) {
            ForEach(products, id: \.self) { product in
                let mine = rows.filter { $0.product == product }
                let done = mine.filter { $0.column == Column.done.rawValue }.count
                HStack(spacing: 10) {
                    Text(product).font(.system(size: 12, weight: .semibold)).frame(width: 150, alignment: .leading).lineLimit(1)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.well)
                            Capsule().fill(Theme.good).frame(width: mine.isEmpty ? 0 : g.size.width * CGFloat(done) / CGFloat(mine.count))
                        }
                    }
                    .frame(height: 8)
                    Text("\(done)/\(mine.count)").font(.system(size: 11.5, weight: .semibold).monospacedDigit()).foregroundStyle(.secondary)
                        .frame(width: 60, alignment: .trailing)
                }
                .accessibilityElement().accessibilityLabel("\(product): \(done) of \(mine.count) cards done")
            }
        }
        .padding(.top, 6)
    }
}

/// The road to the release, step by step; a step with a card takes its status from it.
private struct Road: View {
    let steps: [ProgressReport.Step]
    static func look(_ status: String) -> (String, Color, String) {
        switch status {
        case "bitti": ("done", Theme.good, "checkmark.circle.fill")
        case "simdi": ("now", Theme.column(.progress), "circle.lefthalf.filled")
        case "engelli": ("blocked", Theme.alarm, "exclamationmark.octagon")
        default: ("later", Theme.slate, "circle.dashed")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Heading("Road", detail: "to the release")
            ForEach(steps, id: \.order) { step in
                let (label, tint, icon) = Self.look(step.status)
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: icon).foregroundStyle(tint).font(.system(size: 14)).frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("\(step.order). \(step.name)").font(.system(size: 12.5, weight: .semibold))
                            if let card = step.card { Text(card).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary) }
                        }
                        if !step.description.isEmpty {
                            Text(step.description).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .accessibilityElement(children: .combine).accessibilityValue(label)
            }
        }
    }
}

/// The sentences only a person can write: what comes next and the standing approval gates.
private struct Notes: View {
    let notes: [ProgressReport.Note]
    var body: some View {
        let titles = ["sirada": "Next", "bekleyen": "Asked when its turn comes"]
        VStack(alignment: .leading, spacing: 10) {
            ForEach(notes.filter { titles[$0.topic] != nil }, id: \.topic) { note in
                VStack(alignment: .leading, spacing: 3) {
                    Text(titles[note.topic] ?? note.topic).font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary)
                    Text(note.text).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
        }
    }
}

private struct CardList: View {
    let title: String, detail: String
    let rows: [ProgressReport.Row]
    let tint: Color
    let line: (ProgressReport.Row) -> String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Heading("\(title) · \(rows.count)", detail: detail)
            if rows.isEmpty { Text("None").font(.system(size: 12)).foregroundStyle(.tertiary) }
            ForEach(rows, id: \.card) { row in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle().fill(tint).frame(width: 6, height: 6)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(row.card) · \(row.title)").font(.system(size: 12.5, weight: .semibold)).lineLimit(2)
                        let text = line(row)
                        if !text.isEmpty { Text(text).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                        Text(row.product).font(.system(size: 10.5)).foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// What the report could not square: a road step against its card, Human Review without a Needs line, a plan it can't read.
private struct Warnings: View {
    let lines: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(lines, id: \.self) { line in
                Label(line, systemImage: "exclamationmark.triangle.fill").font(.system(size: 11.5))
                    .foregroundStyle(Theme.amber).labelStyle(.titleAndIcon)
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.amber.opacity(0.08)))
    }
}
