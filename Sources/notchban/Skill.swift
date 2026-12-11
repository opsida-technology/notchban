import AppKit

/// The `kanban` skill the app's boards follow (claim a card before work, move it to Done yourself, `after`/`before` mirrored).
/// On launch the app checks that Claude Code has it: it offers to install it when it is missing, and to update a copy that
/// predates the Agent Review column (the old copy is kept next to it).
/// Keep this copy equal to `docs/kanban-skill.md`.
enum Skill {
    static let settings = Usage.home.appendingPathComponent(".claude/settings.json")
    static let feed = Usage.home.appendingPathComponent(".claude/notchban-statusline.sh")
    private static let feedDeclined = "claudeFeedDeclined"

    static let file = Usage.home.appendingPathComponent(".claude/skills/kanban/SKILL.md")
    static let backup = file.appendingPathExtension("notchban-backup")
    private static let declined = "kanbanSkillDeclined"
    private static let updateDeclined = "kanbanSkillUpdateDeclined"

    /// "Not now" means not this week: the offer comes back seven days later.
    private static func recentlyDeclined(_ key: String) -> Bool {
        (UserDefaults.standard.object(forKey: key) as? Date).map { Date().timeIntervalSince($0) < 7 * 86_400 } ?? false
    }

    @MainActor
    static func offerInstallOrUpdate() {
        // only for people who use Claude Code: never make a ~/.claude for anyone else
        guard Usage.installed(".claude") else { return }
        let installed = try? Data(contentsOf: file)
        if let installed, String(decoding: installed, as: UTF8.self).contains("Agent Review") { return }
        let key = installed == nil ? declined : updateDeclined
        guard !recentlyDeclined(key) else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        if installed == nil {
            alert.messageText = "Install the kanban skill for Claude Code?"
            alert.informativeText = "notchban shows each repository's KANBAN.md. The skill teaches Claude Code the board's rules (claim a card before starting, move it to Done when merged) so the board stays current.\n\nIt will be written to \(file.path)."
            alert.addButton(withTitle: "Install")
        } else {
            alert.messageText = "Update the kanban skill for Claude Code?"
            alert.informativeText = "Your kanban skill predates the Agent Review column, so Claude Code won't use it and the board's Agent Review column stays empty.\n\nThe update replaces \(file.path). Your copy is kept as \(backup.lastPathComponent) next to it; if you had edited it, copy your changes back from there."
            alert.addButton(withTitle: "Update")
        }
        alert.addButton(withTitle: "Not now")
        guard alert.runModal() == .alertFirstButtonReturn else { return UserDefaults.standard.set(Date(), forKey: key) }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try installed?.write(to: backup, options: .atomic)
            try text.write(to: file, atomically: true, encoding: .utf8)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// Claude Code only hands its 5-hour and weekly limits to a status line command. When none is set up, offer one that
    /// keeps the last JSON in a file the app reads. An existing status line is never replaced.
    @MainActor
    static func offerUsageFeed() {
        guard !recentlyDeclined(feedDeclined), !FileManager.default.fileExists(atPath: Usage.claudeFile.path),
              let data = try? Data(contentsOf: settings), var json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              json["statusLine"] == nil else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Show Claude's usage limits?"
        alert.informativeText = "Claude Code shares its 5-hour and weekly limits only with a status line command. notchban can add one to \(settings.path) (a backup is kept next to it) that saves them to a file on this Mac. Nothing is sent anywhere."
        alert.addButton(withTitle: "Add it")
        alert.addButton(withTitle: "Not now")
        guard alert.runModal() == .alertFirstButtonReturn else { return UserDefaults.standard.set(Date(), forKey: feedDeclined) }
        do {
            let script = "#!/bin/sh\ncat > \"$HOME/.claude/notchban-usage.json.tmp\" && mv \"$HOME/.claude/notchban-usage.json.tmp\" \"$HOME/.claude/notchban-usage.json\"\n"
            try script.write(to: feed, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: feed.path)
            try data.write(to: settings.appendingPathExtension("notchban-backup"))
            json["statusLine"] = ["type": "command", "command": feed.path]
            try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]).write(to: settings, options: .atomic)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    static let text = #"""
---
name: kanban
description: Maintain the repository's root KANBAN.md as the single source of truth for work tracking between humans and agents. Use when starting, claiming, updating, blocking, reviewing, verifying or completing repository work, when planning what to do next, or when the user asks for a board, backlog, status or task tracking. Never keep a second task list, roadmap or status file when KANBAN.md exists.
---

# Repository Kanban

`<repo>/KANBAN.md` is the only work board. Do not mirror a card's title, status, checklist, owner or
blocker in another planning file (no STATUS.md, TODO.md, roadmap or next-steps section: point to the card id).

## Open or initialize

1. Look for the exact root path `KANBAN.md` and read it before planning repository work.
2. If it is missing, do not create it just because you scanned. Ask the user once ("no KANBAN.md here, create
   it?"); on yes, create it from the template below. Scanning alone never modifies a repo.
3. The status order is fixed: `Backlog`, `Ready`, `In Progress`, `Agent Review`, `Human Review`,
   `Verified`, `Blocked`, `Done`.

```markdown
# Kanban
<!-- squawk-kanban:v1 -->

## Backlog

## Ready

## In Progress

## Agent Review

## Human Review

## Verified

## Blocked

## Done
```

## Cards

```markdown
### KB-12 — Short imperative title
<!-- squawk:{"owner":"agent:task-x","task":"task-x","lease":{"acquiredAt":"2026-10-06T08:00:00Z","expiresAt":"2026-10-06T10:00:00Z","holder":"agent:task-x"},"after":["KB-09"],"before":["KB-15"]} -->

- [ ] Acceptance item one
- [ ] Acceptance item two

Why it matters, the known limit.
Proof: test name, log id or PR link
```

- The id is stable: never reuse or renumber. Prefix per repo (`KB-`, `API-`, …); take the repo's own.
- The containing `##` section is the status; never duplicate it in metadata.
- Metadata is one valid JSON line. No token, credential, transcript or large output in the board.
- Optional metadata a repo may add (keep what it uses): `after` (predecessor ids that must be Done first),
  `before` (successor ids), `track` (a number or a name), `phase`, `size` (`S`/`M`/`L`: the critical path
  weighs by it, so give new cards one), `risk`, `gate`, `proofs`; `source` and `due` are the owner's (below).
  Keep `after` and `before` mirrored: if A is after B, B lists A in `before`. No cycles.
- Non-checklist, non-metadata lines are notes: short and factual; wrapped lines join, a blank line starts a paragraph.
- A claim carries a two-hour ISO-8601 lease; renew it in long work. An active lease owned by another task is a hard
  conflict: do not move or overwrite that card. An expired lease means the card is free to claim.

## Agent Review

`Agent Review` holds a card whose code is done but that an agent still has to check: a fix to try on a trial
install, a test or migration run, a deploy to confirm. It never waits for the owner, and the app never counts it
as waiting for the owner.
- Moving a card there: release the lease (drop `task` and `lease`; keep `owner` when one session will run the
  check) and end the card with one line `Check: <what is left to check, and where>`.
- Whoever runs the check moves the card on: to `Done` with its Proof when it passes, back to `In Progress` when it
  fails. Only a check that turns out to need the owner's hands or a decision goes to `Human Review`.

## The owner's cards and reviews

The owner works the board from the board app (notchban, on the Mac and the phone). Its edits are ordinary lines
in `KANBAN.md`; read them and keep them.

- `"source":"human"` marks a card the owner typed in (shown as Human Entered). It is the owner's request: keep its
  title and notes as written and add yours below them; do not delete, merge or reword it without asking.
- `Human Review` is only for the owner's hands or a decision, never for a check an agent can run (that is
  `Agent Review`). Moving a card there: release the lease (drop `owner`, `task`, `lease`), end the card with one line
  `Needs: <what the owner must do, in one sentence>`, and set `"due":"YYYY-MM-DD"`, the day the owner should have
  looked: the next working day when other cards wait for it (`before`) or a release or a customer does, otherwise
  three working days on.
- The owner's verdict comes back as `Review (Name, YYYY-MM-DD): <verdict> — <note>`, and the app has already moved
  the card:
  - `done`: checked and finished, the card is in `Done`.
  - `approved`: the gated step may go ahead (merge, deploy, send); the card is back in `Ready`.
  - `changes`: fix what the note says, then send it to `Human Review` again; the card is back in `Ready`.
  - `hold`: parked; the note is its `Blocker:` line and the card is in `Blocked`.
- `Note (Name, YYYY-MM-DD): …` lines are the owner's notes on any card. Before you work a card, read its last
  `Review` and `Note` lines and act on them; never delete them.
- The app writes these lines into the trunk's `KANBAN.md` without committing; commit them with your next board
  change, never revert them.

## Work protocol

- Pick from `Ready`, and only a card whose `after` ids are all `Done`. Claim it: move it to `In Progress`, set
  `owner`, `task` and a lease, before any work.
- Keep the checklist current as you go. Scope discovered mid-task goes on the same card only when its acceptance
  needs it; otherwise create a new card (next free id) with its own `after`/`before`.
- External dependency or a decision only a human can make: move to `Blocked`, add one line
  `Blocker: <what blocks> → <the human action expected>`, and release the lease.
- Claim before you start work, and make the claim visible at once (commit it where others read the board). A board
  that is updated only when a PR merges is not live.
- When the work is finished and its Proof is on the card, move it to `Done` yourself. Code that is finished but
  still waits for an agent's check goes to `Agent Review`, and the agent moves it on itself. Only a card that needs
  the human's hands or a decision goes to `Human Review` (see above), and the human moves it.
- Before every write, re-read `KANBAN.md`; if it changed since you read the card, merge deliberately and never
  overwrite another person's or agent's update.
- A new task found while working goes onto the board the moment you see it, not into your head or a side file.

## Large boards

Do not load the whole file. Find the card and its neighbours with `grep -n '^### ID'` and read a range; for
dependencies read only the cards named in its `after` and `before`. The board app `notchban` shows every board
under the projects folder you give it with predecessors and successors, on the Mac and the phone.
"""#
}
