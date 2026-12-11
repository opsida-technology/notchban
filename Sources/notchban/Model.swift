import AppKit
import CoreServices
import Foundation
import NotchbanCore

/// The app's state: every board under the projects folder (asked for the first time the board opens; ~/development until then). A board reloads the moment its file changes
/// (FSEvents); a slow full rescan finds boards that appear or vanish. It writes a board only to apply the owner's own
/// command (`apply`), to a board it already shows.
@MainActor
final class Model: ObservableObject {
    @Published var boards: [Board] = []
    /// The panel is open size (the board is in it) …
    @Published var expanded = false
    /// … and the board is revealed: grown out of the notch. Shrinks back before the panel does.
    @Published var reveal = false
    @Published var providers: [Provider] = []
    /// Each board's own progress report (with its release and road when its repository keeps a `PROGRESS.json`), made again when a board changes
    /// and each minute (a commit moves the burn-up without touching the board on the disk).
    @Published var progress: [ProgressReport] = []
    private let histories = ProgressHistory()
    private var reporting = false, reportAgain = false
    /// Moves once a minute (checked every 15 s), so lease countdowns and stale alarms move without a file change,
    /// and the open board is not redrawn more often than its minutes change.
    @Published var now = Date()

    /// The folder searched for boards, kept between launches.
    @Published var root = UserDefaults.standard.url(forKey: "root")
        ?? Usage.home.appendingPathComponent("development") {
        didSet {
            UserDefaults.standard.set(root, forKey: "root")
            inReview = nil  // another folder's cards are not new reviews: no burst of notifications
            watch()
            rescan()
        }
    }
    /// Off unless the person turns it on: reads Claude Code's sign-in from the Keychain (macOS asks first)
    /// and calls Anthropic's usage endpoint, which is not a documented API.
    @Published var claudeEndpoint = UserDefaults.standard.bool(forKey: "claudeEndpoint") {
        didSet {
            UserDefaults.standard.set(claudeEndpoint, forKey: "claudeEndpoint")
            if claudeEndpoint { fetchClaude() } else { claudeOnline = nil; readLimits() }
        }
    }
    /// Names the owner gave boards, by path.
    @Published var titles = UserDefaults.standard.dictionary(forKey: "boardTitles") as? [String: String] ?? [:] {
        didSet {
            UserDefaults.standard.set(titles, forKey: "boardTitles")
            publish(boards)
        }
    }
    /// Off unless the person turns it on: a notification when a card lands in Human Review.
    @Published var notifyReview = UserDefaults.standard.bool(forKey: "notifyReview") {
        didSet {
            UserDefaults.standard.set(notifyReview, forKey: "notifyReview")
            if notifyReview { Notifier.ask() }
        }
    }
    /// Human Review cards (board path and id) as of the last change, to tell which ones are new.
    private var inReview: Set<String>?
    /// The last verdict given on this Mac, to take back: the file as it was and as the verdict left it.
    private var lastReview: (url: URL, before: String, after: String)?
    private var watcher: FileWatcher?
    private var timers: [Timer] = []

    var claudeOnline: (fiveHour: Window?, week: Window?, at: Date)?

    func start() {
        refresh()
        readLimits()
        fetchClaude()
        watch()
        timers = [
            Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in Task { @MainActor in self?.refresh() } },
            Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } },
            Timer.scheduledTimer(withTimeInterval: 180, repeats: true) { [weak self] _ in Task { @MainActor in self?.fetchClaude() } },
            Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in Task { @MainActor in self?.readLimits() } },
        ]
    }

    private func watch() {
        watcher = FileWatcher(root: root.path) { [weak self] paths in
            MainActor.assumeIsolated { self?.changed(paths) }
        }
    }

    /// Read the boards again: a full rescan each minute finds new boards.
    func refresh() {
        rescan()
        report()
    }

    /// One report run at a time; a change that comes in meanwhile runs it once more after.
    func report() {
        guard !reporting else { return reportAgain = true }
        reporting = true
        let dirs = Set(boards.map(\.repo)).sorted()
        Task.detached { [histories] in
            let today = ProgressLoader.today()
            // every board's own repository; a PROGRESS.json adds its release and road
            let reports = dirs.map { dir -> ProgressReport in
                let url = URL(fileURLWithPath: dir)
                do { return try ProgressLoader.report(repo: url, today: today, history: histories.read) } catch {
                    return ProgressBuilder.broken(repo: url.standardizedFileURL.path, today: today, why: "\(error)")
                }
            }
            await MainActor.run {
                if reports != self.progress { self.progress = reports }
                self.reporting = false
                if self.reportAgain { self.reportAgain = false; self.report() }
            }
        }
    }

    /// Claude's limits from its usage endpoint, every few minutes; the status-line file wins when it has figures.
    func fetchClaude() {
        Task {
            guard claudeEndpoint, let got = await Usage.claudeOnline() else { return }
            claudeOnline = (got.fiveHour, got.week, Date())
            readLimits()
        }
    }

    func readLimits() {
        Task.detached {
            let fetched = Usage.read()
            await MainActor.run {
                var read = fetched
                // the endpoint's last good figures stand in while the status-line file has none or only a rolled window
                if let i = read.firstIndex(where: { $0.name == "Claude" }), let online = self.claudeOnline,
                   read[i].fiveHour.map({ $0.resets <= Date() }) ?? true {
                    read[i].fiveHour = online.fiveHour
                    read[i].week = online.week
                    read[i].recorded = online.at
                }
                if read != self.providers { self.providers = read }
            }
        }
    }

    private func tick() {
        let d = Date()
        if Int(d.timeIntervalSince1970 / 60) != Int(now.timeIntervalSince1970 / 60) { now = d }
    }

    func rescan() {
        let root = root
        Task.detached {
            let found = Scanner.boards(under: root)
            await MainActor.run { self.publish(found) }
        }
    }

    /// Asks for the folder to search for boards.
    func chooseRoot() {
        let open = NSOpenPanel()
        open.canChooseDirectories = true
        open.canChooseFiles = false
        open.directoryURL = root
        open.prompt = "Use This Folder"
        open.message = "Choose the folder that holds your projects. notchban shows every KANBAN.md up to three folders deep under it."
        NSApp.activate(ignoringOtherApps: true)
        if open.runModal() == .OK, let url = open.url { root = url }
    }

    /// Writes a starter `KANBAN.md` into a project folder the person picks under the projects folder. An existing board is kept.
    func createBoard() {
        let open = NSOpenPanel()
        open.canChooseDirectories = true
        open.canChooseFiles = false
        open.canCreateDirectories = true
        open.directoryURL = root
        open.prompt = "Create Board Here"
        open.message = "Choose a project folder inside \((root.path as NSString).abbreviatingWithTildeInPath). notchban writes a KANBAN.md there with one card to try."
        NSApp.activate(ignoringOtherApps: true)
        guard open.runModal() == .OK, let dir = open.url?.resolvingSymlinksInPath() else { return }
        // compared with links resolved on both sides: a projects folder that is a symlink holds its own folders
        let base = root.resolvingSymlinksInPath().pathComponents, parts = dir.pathComponents
        guard parts.count >= base.count, parts.count - base.count <= 3, Array(parts.prefix(base.count)) == base else {
            let alert = NSAlert()
            alert.messageText = "Choose a folder inside \((root.path as NSString).abbreviatingWithTildeInPath)"
            alert.informativeText = "notchban looks for boards up to three folders deep under the projects folder. To use another one, choose Boards Folder… first."
            alert.runModal()
            return
        }
        if let skipped = parts.dropFirst(base.count).first(where: { Scanner.skipped.contains($0) || $0.hasPrefix(".") }) {
            let alert = NSAlert()
            alert.messageText = "notchban doesn't look inside \"\(skipped)\" folders"
            alert.informativeText = "Folders like build and node_modules are skipped when boards are found. Choose a project folder outside it."
            alert.runModal()
            return
        }
        let file = dir.appendingPathComponent("KANBAN.md")
        do {
            if !FileManager.default.fileExists(atPath: file.path) { try Self.starter.write(to: file, atomically: true, encoding: .utf8) }
            rescan()
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    static let starter = """
    # Kanban
    <!-- squawk-kanban:v1 -->

    ## Backlog

    ## Ready

    ### KB-2 — Ask your coding agent to keep this board
    <!-- squawk:{"size":"S","after":["KB-1"]} -->

    - [ ] Give it the board's rules: claim a card (In Progress, owner, lease) before it starts, move it on when it is done

    Your agents write the board; you decide on what waits in Human Review.

    ## In Progress

    ## Agent Review

    ## Human Review

    ### KB-1 — Try a verdict on this card
    <!-- squawk:{"size":"S","before":["KB-2"]} -->

    - [x] An agent finished the work
    - [ ] You decide

    Needs: select this card and press 2 to approve it (1 Done, 3 Changes, 4 Hold). ⌘Z takes it back.

    ## Verified

    ## Blocked

    ## Done

    """

    /// Turning the endpoint on says what it does first; macOS then asks before handing over the Keychain item.
    func setClaudeEndpoint(_ on: Bool) {
        guard on else { return claudeEndpoint = false }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Read Claude's limits from Anthropic?"
        alert.informativeText = "notchban will read Claude Code's sign-in from your Keychain (macOS asks you first) and ask Anthropic's usage endpoint for your 5-hour and weekly limits every three minutes. The endpoint is not a documented API and may stop working. Only the two figures are kept, and only in memory."
        alert.addButton(withTitle: "Turn On")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { claudeEndpoint = true }
    }

    func board(_ path: String?) -> Board? { boards.first { $0.path == path } }

    var working: Int { boards.reduce(0) { $0 + $1.count(.progress) } }
    var staleCount: Int { boards.reduce(0) { $0 + $1.stale(at: now).count } }
    /// Cards in Human Review on every board: what waits for the owner.
    var reviewCount: Int { boards.reduce(0) { $0 + $1.count(.review) } }

    private func changed(_ paths: [String]) {
        let touched = Set(paths.filter { $0.hasSuffix("/KANBAN.md") })
        guard !touched.isEmpty else { return }
        guard touched.isSubset(of: Set(boards.map(\.path))) else { return rescan() }
        Task.detached {
            let fresh = touched.map { ($0, Scanner.board(at: URL(fileURLWithPath: $0))) }
            await MainActor.run {
                var next = self.boards
                for (path, board) in fresh {
                    if let board { next = next.map { $0.path == path ? board : $0 } } else { next.removeAll { $0.path == path } }
                }
                self.publish(next)
            }
        }
    }

    private func publish(_ found: [Board]) {
        let named = found.map { b in var b = b; b.title = titles[b.path]; return b }
        guard named != boards else { return }
        boards = named
        report()
        let review = Set(named.flatMap { b in b.cards.filter { $0.column == .review }.map { b.path + "|" + $0.id } })
        if notifyReview, let before = inReview {
            for b in named { for c in b.cards where c.column == .review && !before.contains(b.path + "|" + c.id) { Notifier.post(b, c) } }
        }
        inReview = review
    }

    /// The owner's command (from the phone or the Mac) on a board this app shows: renames are kept here, the rest is
    /// written into that board's file. Returns the id of a card it added. Never touches a path it does not show.
    @discardableResult
    func apply(_ command: BoardCommand, remember: Bool = false) throws -> String? {
        guard let board = boards.first(where: { $0.path == command.board }) else { throw BoardEditor.Failure.notABoard }
        if case let .rename(_, name) = command {
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            titles[board.path] = name.isEmpty || name == board.name ? nil : name
            return nil
        }
        let url = URL(fileURLWithPath: board.path)
        let day = Format.dayFormatter()
        let original = try String(contentsOf: url, encoding: .utf8)
        let (text, added) = try BoardEditor.apply(command, to: original,
                                                  by: NSFullUserName().split(separator: " ").first.map(String.init) ?? "owner",
                                                  today: day.string(from: Date()))
        try text.write(to: url, atomically: true, encoding: .utf8)
        if remember, case .review = command { lastReview = (url, original, text) }
        if let fresh = Scanner.board(at: url) { publish(boards.map { $0.path == board.path ? Board(path: $0.path, name: $0.name, cards: fresh.cards) : $0 }) }
        return added
    }

    /// Asks for the board's name; an empty name goes back to the folder's.
    func rename(_ board: Board) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Name this board"
        alert.informativeText = "Shown instead of the folder name (\(board.name)), here and on the phone. Leave it empty to use the folder name."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = board.title ?? ""
        field.placeholderString = board.name
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { perform(.rename(board: board.path, name: field.stringValue)) }
    }

    /// A command from the Mac's own buttons; a failure is shown, never swallowed.
    func perform(_ command: BoardCommand) {
        do { _ = try apply(command, remember: true) } catch { show("The board wasn't changed", Pairing.sentence(error)) }
    }

    private func show(_ title: String, _ info: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = info
        alert.runModal()
    }

    /// The owner's verdict on a card, from the buttons or the keys; Changes and Hold ask for the note first.
    func review(_ verdict: Verdict, board: String, card: String) {
        var note = ""
        if verdict.needsNote {
            let ask = verdict == .hold ? ("Hold \(card)", "Say why. It becomes the card's blocker.")
                : ("Changes to \(card)", "Say what to fix. The agent reads it when it picks the card up.")
            guard let text = self.ask(ask.0, ask.1, button: verdict == .hold ? "Hold" : "Send back") else { return }
            note = text
        }
        perform(.review(board: board, card: card, verdict: verdict, note: note))
    }

    /// ⌘Z: takes the last verdict given here back, but only while nothing else has changed the board since.
    func undoReview() {
        guard let last = lastReview else { return }
        lastReview = nil
        do {
            guard try String(contentsOf: last.url, encoding: .utf8) == last.after else {
                return show("The verdict was left as it is", "The board has changed since, so putting the old text back would undo someone else's edit.")
            }
            try last.before.write(to: last.url, atomically: true, encoding: .utf8)
            if let fresh = Scanner.board(at: last.url) {
                publish(boards.map { $0.path == last.url.path ? Board(path: $0.path, name: $0.name, cards: fresh.cards) : $0 })
            }
        } catch { show("The verdict wasn't taken back", Pairing.sentence(error)) }
    }

    /// Asks for one line of text: nil when cancelled.
    func ask(_ title: String, _ info: String, button: String) -> String? {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = info
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }

    /// Asks for the owner's review day on a card; Clear takes it off.
    func askDue(_ board: Board, _ card: Card) {
        NSApp.activate(ignoringOtherApps: true)
        let day = Format.dayFormatter()
        let alert = NSAlert()
        alert.messageText = "Review \(card.id) by"
        alert.informativeText = "The day you mean to look at it. Late cards turn red."
        let picker = NSDatePicker()
        picker.datePickerStyle = .clockAndCalendar
        picker.datePickerElements = .yearMonthDay
        picker.dateValue = card.due.flatMap(day.date) ?? Calendar.current.date(byAdding: .day, value: 2, to: Date()) ?? Date()
        picker.sizeToFit()
        alert.accessoryView = picker
        alert.addButton(withTitle: "Set")
        alert.addButton(withTitle: "Cancel")
        if card.due != nil { alert.addButton(withTitle: "Clear") }
        switch alert.runModal() {
        case .alertFirstButtonReturn: perform(.due(board: board.path, card: card.id, day: day.string(from: picker.dateValue)))
        case .alertThirdButtonReturn: perform(.due(board: board.path, card: card.id, day: nil))
        default: break
        }
    }
}

/// Each board folder's past days, read again only when its trunk tip moves: a burn-up is dozens of `git show`s.
final class ProgressHistory: @unchecked Sendable {
    private var cache: [String: (head: String, days: [(day: String, text: ProgressBuilder.Text)])] = [:]
    private let lock = NSLock()

    func read(_ dir: URL, _ branch: String?, _ archive: String?) -> [(day: String, text: ProgressBuilder.Text)] {
        guard let head = ProgressLoader.head(of: dir, branch: branch) else { return [] }
        let key = [dir.path, branch ?? "", archive ?? ""].joined(separator: "|")
        lock.lock()
        let hit = cache[key]
        lock.unlock()
        if let hit, hit.head == head { return hit.days }
        let days = ProgressLoader.history(of: dir, branch: branch, archive: archive)
        lock.lock()
        cache[key] = (head, days)
        lock.unlock()
        return days
    }
}

/// FSEvents on a folder tree, file-level, delivered on the main queue with the changed paths.
final class FileWatcher {
    private var stream: FSEventStreamRef?
    private let onChange: ([String]) -> Void

    init(root: String, onChange: @escaping ([String]) -> Void) {
        self.onChange = onChange
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, paths, _, _ in
            guard let info, let list = unsafeBitCast(paths, to: NSArray.self) as? [String] else { return }
            Unmanaged<FileWatcher>.fromOpaque(info).takeUnretainedValue().onChange(list)
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        stream = FSEventStreamCreate(nil, callback, &context, [root] as CFArray,
                                     FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.25, flags)
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}
