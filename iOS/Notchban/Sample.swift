import Foundation
import NotchbanCore

/// Made-up boards to look around before pairing: what the app shows once a Mac sends its own. Their commands edit
/// this text in memory, as the Mac edits a board's file; nothing is sent or kept.
enum Sample {
    /// Each sample board's text, by the path a Mac would send.
    static var texts: [String: String] {
        let now = Date()
        func day(_ n: Int) -> String { Day.string(now.addingTimeInterval(Double(n) * 86_400)) }
        func iso(_ minutes: Double) -> String { ISO8601DateFormatter().string(from: now.addingTimeInterval(minutes * 60)) }
        let app = """
        # Kanban

        ## Backlog

        ### WX-14 — Widget for the lock screen
        <!-- squawk:{"size":"M","track":"ui"} -->

        ## Ready

        ### WX-12 — Offline mode for the forecast
        <!-- squawk:{"size":"L","after":["WX-09"],"track":"core"} -->

        ## In Progress

        ### WX-09 — Cache the last forecast on disk
        <!-- squawk:{"owner":"agent:cache","lease":{"acquiredAt":"\(iso(-40))","expiresAt":"\(iso(80))","holder":"agent:cache"},"size":"M","before":["WX-12"],"track":"core"} -->

        - [x] Write the cache
        - [ ] Read it on launch

        ### WX-11 — Hourly chart scrolls past midnight
        <!-- squawk:{"owner":"agent:chart","lease":{"acquiredAt":"\(iso(-300))","expiresAt":"\(iso(-180))","holder":"agent:chart"},"size":"S","track":"ui"} -->

        ## Agent Review

        ### WX-10 — Rain alerts use the new endpoint
        <!-- squawk:{"owner":"agent:alerts","size":"S","track":"core"} -->

        Check: run the alert tests on the staging server.

        ## Human Review

        ### WX-08 — New app icon
        <!-- squawk:{"size":"S","due":"\(day(0))","track":"ui"} -->

        - [x] Three variants drawn
        - [x] Picked the blue one

        Needs: look at the icon on your home screen and approve it.

        ### WX-07 — Release 2.4 to the App Store
        <!-- squawk:{"size":"M","due":"\(day(-1))","risk":"release"} -->

        - [x] Screenshots
        - [x] What's New text

        Needs: approve the submission.

        ## Verified

        ## Blocked

        ### WX-05 — Sign in with the weather service
        <!-- squawk:{"size":"M","track":"core"} -->

        Blocker: the API key request is still pending.

        ## Done

        ### WX-04 — Dark mode
        <!-- squawk:{"size":"M","track":"ui"} -->

        ### WX-03 — Settings screen
        <!-- squawk:{"size":"S","track":"ui"} -->
        """
        let site = """
        # Kanban

        ## Backlog

        ## Ready

        ### SITE-6 — Pricing page copy
        <!-- squawk:{"size":"S"} -->

        ## In Progress

        ## Agent Review

        ## Human Review

        ### SITE-5 — Blog post for the 2.4 release
        <!-- squawk:{"size":"S","due":"\(day(2))"} -->

        Needs: read the draft and approve it.

        ## Verified

        ## Blocked

        ## Done

        ### SITE-4 — Landing page redesign
        <!-- squawk:{"size":"L"} -->
        """
        return ["/Users/you/projects/weather-app/KANBAN.md": app, "/Users/you/projects/website/KANBAN.md": site]
    }

    /// The boards as a Mac would send them, with their own progress reports and two busy agents.
    static func snapshot(_ texts: [String: String], titles: [String: String]) -> Snapshot {
        let now = Date()
        var boards: [Board] = []
        var reports: [ProgressReport] = []
        for (path, text) in texts.sorted(by: { $0.key < $1.key }) {
            guard var board = BoardParser.parse(text, path: path) else { continue }
            board.title = titles[path]
            boards.append(board)
            reports.append(ProgressBuilder.report(plan: .everyCard, repo: board.repo, current: [(board.name, .init(board: text))],
                                                  history: [:], today: Day.today))
        }
        let ears = [Ear(name: "Codex", working: 1, fiveHour: 34, fiveHourResets: now.addingTimeInterval(9_000), week: 21,
                        weekResets: now.addingTimeInterval(400_000), recorded: now),
                    Ear(name: "Claude", working: 2, fiveHour: 91, fiveHourResets: now.addingTimeInterval(5_400), week: 47,
                        weekResets: now.addingTimeInterval(250_000), recorded: now)]
        return Snapshot(boards: boards, at: now, ears: ears, progress: reports)
    }
}
