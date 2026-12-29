import AppKit

/// Asks GitHub which version is the latest, once a day and when you choose
/// Check for Updates. Sends nothing about you, and installs nothing by itself:
/// the button opens the download page.
@MainActor
final class Updates: NSObject {
    enum Answer { case newer(String), upToDate, failed }

    private static let page = URL(string: "https://github.com/ilyamiskov/caps-pulse/releases/latest")!
    private static let history = URL(string: "https://github.com/ilyamiskov/caps-pulse/releases")!
    private static let source = URL(string:
        "https://api.github.com/repos/ilyamiskov/caps-pulse/releases/latest")!

    private let saved = UserDefaults.standard
    private let changed: () -> Void
    private var timer: Timer?
    private var checking = false

    init(changed: @escaping () -> Void) {
        self.changed = changed
        super.init()
    }

    /// The newer version, if there is one.
    var available: String? {
        guard let latest = saved.string(forKey: "latestVersion"),
              let new = Self.numbers(latest),
              let old = Self.numbers(Self.present) else { return nil }
        return old.lexicographicallyPrecedes(new) ? latest : nil
    }

    static var present: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    func start() {
        checkIfDue()
        let timer = Timer(timeInterval: 3600, target: self, selector: #selector(checkIfDue),
                          userInfo: nil, repeats: true)
        timer.tolerance = 300
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func openPage() { NSWorkspace.shared.open(Self.page) }
    func openHistory() { NSWorkspace.shared.open(Self.history) }

    @objc private func checkIfDue() {
        // The first copies had a switch for this, and turning it off still counts.
        guard saved.object(forKey: "checkForUpdates") as? Bool ?? true, !checking else { return }
        let last = saved.object(forKey: "lastUpdateCheck") as? Date ?? .distantPast
        let age = Date().timeIntervalSince(last)
        guard age > 24 * 3600 || age < 0 else { return }
        checking = true
        Task {
            _ = await check()           // without an answer, the next try is in an hour
            checking = false
        }
    }

    func check() async -> Answer {
        guard let version = await Self.latest() else { return .failed }
        saved.set(Date(), forKey: "lastUpdateCheck")
        saved.set(version, forKey: "latestVersion")
        changed()
        return available.map { .newer($0) } ?? .upToDate
    }

    private static func latest() async -> String? {
        let settings = URLSessionConfiguration.ephemeral        // no cookies, nothing stored
        settings.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: settings)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(from: source),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              var name = json["tag_name"] as? String else { return nil }
        if name.lowercased().hasPrefix("v") { name.removeFirst() }
        return numbers(name) == nil ? nil : name
    }

    /// "1.2.0" as [1, 2], so that 1.10 counts as newer than 1.9, and 1.2.0 as
    /// the same as 1.2.
    private static func numbers(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        var numbers = parts.compactMap { Int($0) }
        guard numbers.count == parts.count, numbers.allSatisfy({ $0 >= 0 }) else { return nil }
        while numbers.last == 0 { numbers.removeLast() }
        return numbers
    }
}
