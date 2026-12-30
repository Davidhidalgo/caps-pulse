import SwiftUI

/// What changed in the latest version, from the notes of its release on GitHub.
struct WhatsNewView: View {
    let release: Release
    let viewChangelog: () -> Void
    let download: () -> Void
    let done: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Text("What’s new in Version \(release.version)")
                .font(.system(size: 20, weight: .semibold))
            Text(release.date)
                .foregroundStyle(.secondary)
                .padding(.top, 5)

            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(release.notes.enumerated()), id: \.offset) { _, note in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if note.isListed { Text("–").foregroundStyle(.tertiary) }
                        Text(note.text)
                            .lineSpacing(1.5)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(14)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.top, 18)

            HStack {
                Button(action: viewChangelog) {
                    HStack(spacing: 3) {
                        Text("View full changelog")
                        Image(systemName: "arrow.up.right")     // opens in the browser
                            .font(.system(size: 10, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(.link)
                .controlSize(.regular)
                .pointerStyle(.link)
                Spacer()
                if Updates.isNewer(release.version) {
                    Button("Later", action: done).keyboardShortcut(.cancelAction)
                    Button("Download", action: download).keyboardShortcut(.defaultAction)
                } else {
                    Button("Done", action: done).keyboardShortcut(.defaultAction)
                }
            }
            .controlSize(.large)
            .padding(.top, 18)
        }
        .font(.system(size: 13))
        .padding(.top, 34)
        .padding([.horizontal, .bottom], 20)
        .frame(width: 420)
        .fixedSize()
    }
}

/// A published version.
struct Release: Sendable {
    struct Note: Sendable {
        let text: AttributedString
        let isListed: Bool
    }

    let version: String
    let date: String
    let notes: [Note]

    /// Release notes end with how to install, which is of no use in the app, so
    /// everything from there on is left out. So are pictures.
    static func notes(from body: String) -> [Note] {
        var notes: [Note] = []
        for whole in body.components(separatedBy: .newlines) {
            var line = whole.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("**Install:") || line.hasPrefix("**To update:") { break }
            if line.isEmpty || line.hasPrefix("<") || line.hasPrefix("![") { continue }
            let isListed = line.hasPrefix("- ") || line.hasPrefix("* ")
            if isListed { line = String(line.dropFirst(2)) }
            // Names such as @someone stand out and open their GitHub page.
            line = line.replacingOccurrences(
                of: #"(?<![\w\[/.])@([A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)"#,
                with: "**[@$1](https://github.com/$1)**", options: .regularExpression)
            let text = (try? AttributedString(markdown: line)) ?? AttributedString(line)
            notes.append(Note(text: text, isListed: isListed))
        }
        return notes
    }
}
