import Charts
import NotchbanCore
import SwiftUI
import WebKit

/// Where a progress tile leads: the report of the repository at `repo`.
struct ReleaseRef: Hashable { let repo: String }
/// One of that repository's own pages.
struct PageRef: Hashable { let repo: String, file: String }

extension ProgressReport {
    var title: String { release.isEmpty ? (repo as NSString).lastPathComponent : release }
}

/// A release's progress on the Boards tab: how much is done, as a bar.
struct ReleaseTile: View {
    let report: ProgressReport

    var body: some View {
        let s = report.summary
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(report.title).font(Theme.font(20, .bold)).kerning(-0.3).foregroundStyle(Theme.fg).lineLimit(1)
                Text((report.repo as NSString).lastPathComponent).font(Theme.id).foregroundStyle(Theme.fg3).lineLimit(1)
                Spacer(minLength: 8)
                Text("\(s.percent)%").font(Theme.font(20, .heavy).monospacedDigit()).foregroundStyle(Theme.ok.text)
            }
            Bar(done: s.done, total: s.total, height: 10)
            Text("\(s.done) of \(s.total) cards done\(s.deciding > 0 ? " · \(s.deciding) need a decision" : "")\(s.blocked > 0 ? " · \(s.blocked) blocked" : "")")
                .font(Theme.meta).foregroundStyle(Theme.fg2)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 34, style: .continuous).fill(Theme.surface))
        .cardShadow(radius: 34)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the release's progress.")
    }
}

private struct Bar: View {
    let done: Int, total: Int
    var height: CGFloat = 8
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.well)
                Capsule().fill(Theme.ok.fill).frame(width: total == 0 ? 0 : g.size.width * CGFloat(done) / CGFloat(total))
            }
        }
        .frame(height: height)
    }
}

/// A release's progress, as the Mac computed it from the repository's `PROGRESS.json` and its boards' trunk history.
/// Agent Review is the agents' own check; only a Human Review card that says what it needs waits for a decision.
struct ReleaseScreen: View {
    let repo: String
    @EnvironmentObject var link: Link

    var body: some View {
        if let r = link.snapshot?.progress?.first(where: { $0.repo == repo }) {
            let s = r.summary
            DesignScroll(spacing: 14) {
                Island(spacing: 10) {
                    HStack { BackButton(title: "Boards"); Spacer() }
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(r.title).font(Theme.islandTitle).kerning(-0.8).lineLimit(2).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 8)
                        Text("\(s.percent)%").font(Theme.font(28, .heavy).monospacedDigit()).foregroundStyle(Theme.ok.text)
                    }
                    Text("\(s.done) of \(s.total) cards done · \((r.repo as NSString).lastPathComponent) · \(r.updated)")
                        .font(Theme.font(13)).foregroundStyle(Theme.onNotch2)
                    Bar(done: s.done, total: s.total, height: 12).padding(.top, 2)
                }
            } content: {
                if !r.warnings.isEmpty {
                    ForEach(r.warnings, id: \.self) { Alarm(text: LocalizedStringKey(stringLiteral: $0)) }
                }
                Tiles(summary: s)
                SectionHeader(title: "Burn-up")
                Surface { BurnUp(days: r.days).frame(height: 180) }
                if Set(r.cards.map(\.product)).count > 1 { Products(rows: r.cards) }
                if !r.road.isEmpty {
                    SectionHeader(title: "Road")
                    Surface(spacing: 14) { ForEach(r.road, id: \.order) { RoadRow(step: $0) } }
                }
                ForEach(r.notes.filter { $0.topic == "sirada" || $0.topic == "bekleyen" }, id: \.topic) { note in
                    SectionHeader(title: note.topic == "sirada" ? "Next" : "Asked when its turn comes")
                    Surface { Text(note.text).font(Theme.body).foregroundStyle(Theme.fg).textSelection(.enabled) }
                }
                let deciding = r.cards.filter { $0.needs != nil }
                if !deciding.isEmpty {
                    SectionHeader(title: "Needs a decision", count: deciding.count, color: Theme.review.text)
                    ForEach(deciding, id: \.card) { CardLine(row: $0, line: $0.needs ?? "", tone: Theme.review) }
                }
                let blocked = r.cards.filter { $0.column == Column.blocked.rawValue }
                if !blocked.isEmpty {
                    SectionHeader(title: "Blocked", count: blocked.count, color: Theme.late.text)
                    ForEach(blocked, id: \.card) { CardLine(row: $0, line: "", tone: Theme.late) }
                }
                if !r.views.isEmpty {
                    SectionHeader(title: "Pages")
                    ForEach(r.views, id: \.file) { view in
                        if view.html != nil {
                            NavigationLink(value: PageRef(repo: r.repo, file: view.file)) { PageRow(name: view.name, note: nil) }.buttonStyle(.plain)
                        } else {
                            PageRow(name: view.name, note: "Over 1 MB: open it on the Mac.")
                        }
                    }
                }
            }
        } else {
            ContentUnavailableView("This report isn't on the Mac any more", systemImage: "chart.line.uptrend.xyaxis")
                .designScreen()
                .toolbar(.visible, for: .navigationBar)
        }
    }
}

private struct Tiles: View {
    let summary: ProgressReport.Summary
    var body: some View {
        let s = summary
        let tiles: [(Int, String, Theme.Tone)] = [
            (s.done, "done", Theme.ok), (s.verified, "verified", Theme.teal), (s.working, "in progress", Theme.sky),
            (s.checking, "waiting for a check", Theme.amber), (s.deciding, "needs a decision", Theme.review),
            (s.blocked, "blocked", Theme.late), (s.queued, "queued", Theme.backlog),
        ]
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
            ForEach(tiles, id: \.1) { value, label, tone in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(value)").font(Theme.font(24, .heavy).monospacedDigit()).foregroundStyle(value == 0 ? Theme.fg3 : tone.text)
                    Text(label).font(Theme.meta).foregroundStyle(Theme.fg2).lineLimit(2, reservesSpace: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface))
                .accessibilityElement(children: .combine)
            }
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
            // one day draws no line: say what there is, and where the rest comes from
            Text(points.first.map { "Only today so far: \($0.1) of \($0.2) cards done. The line starts on the second day the trunk's history holds the board." }
                 ?? "No history yet: the burn-up starts with the first trunk commit of a release card.")
                .font(Theme.meta).foregroundStyle(Theme.fg3).multilineTextAlignment(.center).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Chart {
                ForEach(points, id: \.0) { date, done, total in
                    AreaMark(x: .value("Day", date, unit: .day), y: .value("Done", done)).foregroundStyle(Theme.ok.fill.opacity(0.18))
                    LineMark(x: .value("Day", date, unit: .day), y: .value("Cards", done), series: .value("Line", "Done"))
                        .foregroundStyle(Theme.ok.fill).lineStyle(StrokeStyle(lineWidth: 2))
                    LineMark(x: .value("Day", date, unit: .day), y: .value("Cards", total), series: .value("Line", "Release"))
                        .foregroundStyle(Theme.fg3).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
            }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
            .accessibilityLabel(points.last.map { "Burn-up: \($0.1) of \($0.2) cards done on the last day" } ?? "Burn-up")
        }
    }
}

private struct Products: View {
    let rows: [ProgressReport.Row]
    var body: some View {
        let products = rows.reduce(into: [String]()) { if !$0.contains($1.product) { $0.append($1.product) } }
        Surface(spacing: 12) {
            ForEach(products, id: \.self) { product in
                let mine = rows.filter { $0.product == product }
                let done = mine.filter { $0.column == Column.done.rawValue }.count
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(product).font(Theme.metaBold).foregroundStyle(Theme.fg).lineLimit(1)
                        Spacer()
                        Text("\(done)/\(mine.count)").font(Theme.metaBold.monospacedDigit()).foregroundStyle(Theme.fg2)
                    }
                    Bar(done: done, total: mine.count)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct RoadRow: View {
    let step: ProgressReport.Step
    var body: some View {
        let (label, tone, icon): (String, Theme.Tone, String) = switch step.status {
        case "bitti": ("done", Theme.ok, "checkmark.circle.fill")
        case "simdi": ("now", Theme.sky, "circle.lefthalf.filled")
        case "engelli": ("blocked", Theme.late, "exclamationmark.octagon")
        default: ("later", Theme.backlog, "circle.dashed")
        }
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 17)).foregroundStyle(tone.fill).frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(step.order). \(step.name)").font(Theme.rowTitle).foregroundStyle(Theme.fg)
                if !step.description.isEmpty { Text(step.description).font(Theme.meta).foregroundStyle(Theme.fg2) }
                if let card = step.card { Text(card).font(Theme.id).foregroundStyle(Theme.fg3) }
            }
        }
        .accessibilityElement(children: .combine).accessibilityValue(label)
    }
}

private struct CardLine: View {
    let row: ProgressReport.Row
    let line: String
    let tone: Theme.Tone
    var body: some View {
        Surface(spacing: 4) {
            HStack(spacing: 8) {
                Circle().fill(tone.fill).frame(width: 8, height: 8)
                Text(row.card).font(Theme.id).foregroundStyle(Theme.fg3)
                Text(row.product).font(Theme.meta).foregroundStyle(Theme.fg3).lineLimit(1)
            }
            Text(row.title).font(Theme.rowTitle).foregroundStyle(Theme.fg)
            if !line.isEmpty { Text(line).font(Theme.needs).foregroundStyle(tone.text) }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PageRow: View {
    let name: String
    let note: String?
    var body: some View {
        Surface {
            HStack {
                Image(systemName: "doc.richtext").foregroundStyle(Theme.sky.text)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(Theme.rowTitle).foregroundStyle(Theme.fg)
                    if let note { Text(note).font(Theme.meta).foregroundStyle(Theme.fg3) }
                }
                Spacer()
                if note == nil { Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.fg3) }
            }
        }
        .opacity(note == nil ? 1 : 0.6)
        .accessibilityElement(children: .combine)
    }
}

/// A repository's own page (a self-contained HTML file its script wrote), as the Mac last sent it.
struct PageScreen: View {
    let ref: PageRef
    @EnvironmentObject var link: Link

    var body: some View {
        let view = link.snapshot?.progress?.first { $0.repo == ref.repo }?.views.first { $0.file == ref.file }
        Group {
            if let html = view?.html { Page(html: html).ignoresSafeArea(edges: .bottom) }
            else { ContentUnavailableView("This page isn't on the Mac any more", systemImage: "doc.richtext") }
        }
        .navigationTitle(view?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}

/// The page on its own: no base URL (so no files), and it may not navigate anywhere; a link opens in Safari.
private struct Page: UIViewRepresentable {
    let html: String

    func makeCoordinator() -> Guard { Guard() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.isOpaque = false
        web.loadHTMLString(html, baseURL: nil)
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    final class Guard: NSObject, WKNavigationDelegate {
        func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            // the page itself (about:blank) and its own #anchors
            guard let url = action.request.url, !url.absoluteString.hasPrefix("about:") else { return .allow }
            if action.navigationType == .linkActivated, url.scheme == "https" { await UIApplication.shared.open(url) }
            return .cancel
        }
    }
}
