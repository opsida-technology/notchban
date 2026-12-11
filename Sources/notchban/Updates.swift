import AppKit
import ServiceManagement

/// Opening at login, a login item the person turns on, and a daily look on the website for a newer version.
/// The look asks one small file (`latest.json`) and sends nothing but the request itself; it can be turned off.
@MainActor
final class Updates: ObservableObject {
    static let feed = URL(string: "https://download.stratanaut.com/notchban/latest.json")!
    static let page = URL(string: "https://notchban.stratanaut.com")!
    static var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
    /// A build run from the package (`swift run`) is no app: it has no version to compare and no login item.
    static var isApp: Bool { Bundle.main.bundleIdentifier != nil }

    /// The newer version the website offers, if there is one.
    @Published private(set) var newer: String?
    @Published var check = UserDefaults.standard.object(forKey: "checkUpdates") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(check, forKey: "checkUpdates")
            if check { look() } else { newer = nil }
        }
    }
    private var timer: Timer?

    func start() {
        look()
        timer = Timer.scheduledTimer(withTimeInterval: 86_400, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
    }

    func look() {
        guard check, Self.isApp else { return }
        Task {
            let request = URLRequest(url: Self.feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let version = json["version"] as? String else { return }  // offline or no file: try again tomorrow
            newer = version.compare(Self.current, options: .numeric) == .orderedDescending ? version : nil
        }
    }

    /// The system's own login item: macOS also lists it in System Settings › General › Login Items.
    var atLogin: Bool { SMAppService.mainApp.status == .enabled }

    func setAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSAlert(error: error).runModal()
        }
        objectWillChange.send()
    }
}
