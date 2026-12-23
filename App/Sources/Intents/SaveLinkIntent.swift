import AppIntents
import Foundation
import LaterlyCore

/// Shortcuts: "Save Link to Laterly". Returns at once; Laterly fetches the page in the background.
struct SaveLinkIntent: AppIntent {
    static let title: LocalizedStringResource = "Save Link to Laterly"
    static let description = IntentDescription("Saves a web link to Laterly to read later. Laterly keeps a clean copy of the page.")
    static let openAppWhenRun = false

    @Parameter(title: "Link")
    var url: URL

    @Parameter(title: "Tags", description: "Separate tags with commas.")
    var tags: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Save \(\.$url) to Laterly") {
            \.$tags
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let model = AppModel.shared
        if model.store == nil { model.start() }
        guard let link = LinkCleaner.parse(url.absoluteString) else {
            throw $url.needsValueError("That isn't a web address. Give Laterly an http or https link.")
        }
        let list = (tags ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let outcome = model.save(link, tags: list, source: .shortcut, announce: false) else {
            throw $url.needsValueError("Laterly couldn't save that link.")
        }
        return .result(value: outcome.isNew ? "Saved" : "Already saved")
    }
}

struct LaterlyShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SaveLinkIntent(), phrases: ["Save a link to \(.applicationName)", "Read later with \(.applicationName)"],
                    shortTitle: "Save Link", systemImageName: "bookmark")
    }
}
