import AppKit
import ApplicationServices

enum AgentState { case idle, working, asking }

/// An app to watch, and what its buttons are called.
struct Agent: Sendable {
    var name: String
    /// Matches the start of the app's identifier.
    var identifiers: [String]
    var stopNames: Set<String>
    /// Starts of the names of buttons that answer a request.
    var askNames: [String]
    /// Words to search for, which between them find all the names above.
    var stopTerms = ["Stop", "Interrupt"]
    var askTerms: [String]
    /// Typing can turn the Stop button into this one while the agent works...
    var sendName: String?
    /// ...in which case it is done once this button appears.
    var doneName: String?
    /// Its full identifiers, for finding it while it isn't open.
    var installedAs: [String] = []
    /// Whether the app shows its contents only when asked like a screen reader.
    var needsScreenReaderRequest = false

    static let claude = Agent(
        name: "Claude", identifiers: ["com.anthropic.claude"],
        stopNames: ["stop", "stop response", "stop generating", "stop responding",
                    "stop claude", "stop task", "stop session", "interrupt"],
        askNames: ["allow once", "always allow", "allow for", "deny"],
        askTerms: ["Allow", "Deny"],
        sendName: "send message", doneName: "retry",
        installedAs: ["com.anthropic.claudefordesktop"])

    /// The present app still carries the identifier of Codex, which it was built
    /// on. The second one belongs to the older app. Its button is called Stop
    /// and, unlike Claude's, stays while you type.
    static let chatGPT = Agent(
        name: "ChatGPT", identifiers: ["com.openai.codex", "com.openai.chat"],
        stopNames: ["stop", "stop response", "stop generating", "stop responding",
                    "stop streaming", "stop answering", "stop task", "interrupt"],
        askNames: ["allow once", "always allow", "allow for", "approve", "deny", "reject"],
        askTerms: ["Allow", "Approve", "Deny", "Reject"],
        installedAs: ["com.openai.codex", "com.openai.chat"],
        needsScreenReaderRequest: true)

    func owns(_ identifier: String) -> Bool {
        identifiers.contains { identifier.lowercased().hasPrefix($0) }
    }

    /// Where the app is on this Mac.
    var location: URL? {
        running.first?.bundleURL
            ?? installedAs.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
    }

    var running: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && owns($0.bundleIdentifier ?? "")
        }
    }
}

/// Looks at an agent's buttons. A Stop button means it is working, and an Allow
/// or Deny button means it is waiting for an answer.
/// Uses only button names and never reads messages.
/// Only ever used from one queue, hence the unchecked Sendable.
final class AgentWatcher: @unchecked Sendable {
    let agent: Agent

    init(_ agent: Agent) { self.agent = agent }

    private var prepared: Set<pid_t> = []
    private var enhanced: Set<pid_t> = []
    private var knownButton: AXUIElement?
    private var lastWorking = Date.distantPast
    private var areas: [AXUIElement] = []
    private var areasFound = Date.distantPast
    /// Seconds the last search for the Stop button took.
    private(set) var searchCost = 0.0
    private var asking = false
    private var askChecked = Date.distantPast

    /// Whether access to at least one app is allowed.
    static var isAllowed: Bool { AXIsProcessTrusted() }

    /// Whether access to this app is allowed, open or not. Before macOS 27.3,
    /// access was for all apps at once.
    static func isAllowed(for identifier: String) -> Bool {
        guard #available(macOS 27.3, *) else { return isAllowed }
        // kAXTrustedCheckOptionTargetBundleIdentifier, which older versions of
        // Xcode don't know.
        let options = ["AXTrustedCheckOptionTargetBundleIdentifier": identifier] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func askForAccess() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    func state() -> AgentState {
        guard Self.isAllowed else { return .idle }
        // Finding the pages is the slow part, so they are kept for a few seconds.
        if areas.isEmpty || Date().timeIntervalSince(areasFound) > 5 {
            areas = agent.running.flatMap { webAreas(of: $0.processIdentifier) }
            areasFound = Date()
        }
        // Checking the known Stop button is cheap. Searching for questions is
        // not, so that happens less often.
        if Date().timeIntervalSince(askChecked) >= 0.75 {
            asking = areas.contains { area in
                buttons(in: area, matching: agent.askTerms).contains(where: isAsk)
            }
            askChecked = Date()
        }
        if asking { return .asking }

        if let button = knownButton, isStop(button) {
            searchCost = 0
            lastWorking = Date()
            return .working
        }
        knownButton = nil
        let started = Date()
        defer { searchCost = Date().timeIntervalSince(started) }
        for area in areas {
            if let button = buttons(in: area, matching: agent.stopTerms).first(where: isStop) {
                knownButton = button
                lastWorking = Date()
                return .working
            }
        }
        // Typing turns the Stop button into Send, even while the agent works.
        if let send = agent.sendName, let done = agent.doneName,
           Date().timeIntervalSince(lastWorking) < 1.5,
           areas.contains(where: { has(send, in: $0) }),
           !areas.contains(where: { has(done, in: $0) }) {
            lastWorking = Date()
            return .working
        }
        return .idle
    }

    // MARK: - Private

    private func has(_ name: String, in area: AXUIElement) -> Bool {
        buttons(in: area, matching: [name]).contains {
            names(of: $0).contains { $0.lowercased() == name }
        }
    }

    private func isAsk(_ element: AXUIElement) -> Bool {
        names(of: element).contains { name in
            agent.askNames.contains { name.lowercased().hasPrefix($0) }
        }
    }

    private func isStop(_ element: AXUIElement) -> Bool {
        names(of: element).contains { agent.stopNames.contains($0.lowercased()) }
    }

    private func names(of element: AXUIElement) -> [String] {
        ["AXTitle", "AXDescription"].compactMap {
            (attribute(element, $0) as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// Apps built on web technology describe their contents only once asked.
    /// Claude answers to a quiet request meant for this. ChatGPT ignores that and
    /// needs the one screen readers use, which is undone when no longer needed.
    private func prepare(_ app: AXUIElement, _ pid: pid_t) {
        // Without access the request goes nowhere, so try again next time.
        var role: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, "AXRole" as CFString, &role) == .success else { return }
        prepared.insert(pid)
        guard agent.needsScreenReaderRequest else {
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            return
        }
        if attribute(app, "AXEnhancedUserInterface") as? Bool == true { return }
        AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        enhanced.insert(pid)
    }

    /// Lets the apps go back to not describing their contents.
    func release() {
        for pid in enhanced {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.5)
            AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
        }
        enhanced = []
        prepared = []
        areas = []
        knownButton = nil
    }

    private func webAreas(of pid: pid_t) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        if !prepared.contains(pid) { prepare(app, pid) }
        let windows = attribute(app, "AXWindows") as? [AXUIElement] ?? []
        return windows.flatMap { walk(from: $0, role: "AXWebArea", limit: 1500) }
    }

    /// Chromium can search its own page, which is far cheaper than walking it.
    private func buttons(in area: AXUIElement, matching terms: [String]) -> [AXUIElement] {
        var found: [AXUIElement] = []
        for term in terms {
            let query: [String: Any] = [
                "AXDirection": "AXDirectionNext",
                "AXImmediateDescendantsOnly": false,
                "AXResultsLimit": 30,
                "AXVisibleOnly": false,
                "AXSearchKey": "AXButtonSearchKey",
                "AXSearchText": term,
            ]
            var result: CFTypeRef?
            let error = AXUIElementCopyParameterizedAttributeValue(
                area, "AXUIElementsForSearchPredicate" as CFString, query as CFDictionary, &result)
            if error == .parameterizedAttributeUnsupported || error == .attributeUnsupported {
                return walk(from: area, role: "AXButton", limit: 4000)
            }
            if error == .success, let matches = result as? [AXUIElement] { found += matches }
        }
        return found
    }

    private func walk(from root: AXUIElement, role: String, limit: Int) -> [AXUIElement] {
        var queue = [root], index = 0, found: [AXUIElement] = []
        while index < queue.count, index < limit {
            let element = queue[index]
            index += 1
            if attribute(element, "AXRole") as? String == role {
                found.append(element)
                if role == "AXWebArea" { continue }
            }
            queue += attribute(element, "AXChildren") as? [AXUIElement] ?? []
        }
        return found
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success
            ? value : nil
    }
}
