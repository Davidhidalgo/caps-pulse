import AppKit

/// Asks GitHub once a day which version is the latest. Sends nothing about you,
/// and installs nothing by itself: the button opens the download page.
@MainActor
final class Updates: NSObject {
    private static let page = URL(string: "https://github.com/ilyamiskov/caps-pulse/releases/latest")!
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

    /// On unless you turned it off.
    var isOn: Bool {
        get { saved.object(forKey: "checkForUpdates") as? Bool ?? true }
        set {
            saved.set(newValue, forKey: "checkForUpdates")
            if newValue { check() }
        }
    }

    /// The newer version, if there is one.
    var available: String? {
        guard isOn, let latest = saved.string(forKey: "latestVersion"),
              let new = Self.numbers(latest),
              let present = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
              let old = Self.numbers(present) else { return nil }
        return old.lexicographicallyPrecedes(new) ? latest : nil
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

    @objc private func checkIfDue() {
        let last = saved.object(forKey: "lastUpdateCheck") as? Date ?? .distantPast
        let age = Date().timeIntervalSince(last)
        if isOn, age > 24 * 3600 || age < 0 { check() }
    }

    private func check() {
        guard !checking else { return }
        checking = true
        Task {
            defer { checking = false }
            // Offline or no answer: the next try is in an hour.
            guard let version = await Self.latest() else { return }
            saved.set(Date(), forKey: "lastUpdateCheck")
            saved.set(version, forKey: "latestVersion")
            changed()
        }
    }

    private static func latest() async -> String? {
        let settings = URLSessionConfiguration.ephemeral        // no cookies, nothing stored
        settings.timeoutIntervalForRequest = 20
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
