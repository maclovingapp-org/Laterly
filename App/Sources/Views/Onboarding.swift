import AppKit
import LaterlyCore
import MaclovingOnboarding
import SwiftUI

/// Laterly's first-run onboarding: the shared Macloving template with Laterly's canvas, paper and pills.
enum Onboarding {
    @MainActor static var style: OnboardingStyle {
        var style = OnboardingStyle()
        style.titleFont = .system(size: 30, weight: .semibold)
        style.messageFont = .system(size: 15)
        style.itemTitleFont = .system(size: 13, weight: .semibold)
        style.primaryText = ColorRole.ink
        style.secondaryText = ColorRole.secondaryLabel
        style.accent = ColorRole.ink
        style.groupBackground = ColorRole.paper
        style.separator = ColorRole.separator
        style.cornerRadius = Radius.card
        style.background = AnyView(ColorRole.canvas)
        style.primaryButton = OnboardingButtonStyle { PillButtonStyle(kind: .main).makeBody(configuration: $0) }
        style.secondaryButton = OnboardingButtonStyle { PillButtonStyle().makeBody(configuration: $0) }
        return style
    }

    @MainActor @OnboardingBuilder
    static func pages() -> [OnboardingPage] {
        OnboardingPage.welcome(
            title: "Welcome to Laterly",
            message: "Save links to read later. Laterly keeps a clean copy of each article on your Mac, so it's yours even if the page disappears.",
            items: [
                OnboardingItem(symbol: "doc.text", title: "A clean reading view", detail: "Text and pictures, no clutter, readable offline."),
                OnboardingItem(symbol: "highlighter", title: "Highlights and notes", detail: "Mark what matters and find it again in one place."),
                OnboardingItem(symbol: "magnifyingglass", title: "Search everything", detail: "Titles, sites, tags, highlights and full text."),
            ]
        )
        OnboardingPage.shortcut(
            title: "Save from any browser",
            message: "Press this in Safari, Chrome, Arc or another browser to save the page you're on. You can change it in Settings.",
            keys: Preferences.saveTabShortcut?.keys ?? Shortcut.defaultSaveTab.keys,
            note: "Share \u{203A} Laterly works in every app too, and you can paste links straight into Laterly."
        )
        OnboardingPage.permission(.automation(
            of: "your browser",
            reason: "To save the front tab, Laterly asks your browser for that tab's address. macOS asks you once per browser; Laterly reads nothing else.",
            instructions: "Optional. Without it, use the Share menu or paste links.",
            isGranted: { BrowserTab.anyGranted },
            request: { Task { await BrowserTab.requestFromRunningBrowser() } }
        ))
        OnboardingPage.done(
            title: "Start with one link",
            message: "Paste a link into Laterly, or bring your saves from Pocket, Instapaper or Raindrop with File \u{203A} Import.",
            items: [
                OnboardingItem(symbol: "arrow.down.doc", title: "Import", detail: "File \u{203A} Import merges duplicates and fetches in the background."),
                OnboardingItem(symbol: "menubar.arrow.up.rectangle", title: "Menu bar", detail: "Click the bookmark icon to save a link without opening the window."),
            ],
            finishTitle: "Open Laterly"
        )
    }
}

extension BrowserTab {
    /// Sends one harmless Apple Event to a running browser so macOS shows its permission prompt.
    static func requestFromRunningBrowser() async {
        guard let browser = browsers.first(where: { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.bundleID).isEmpty }) else {
            AppModel.shared.post("Open your browser first, then try again.", kind: .problem)
            return
        }
        let source = "tell application id \"\(browser.bundleID)\" to return name"
        _ = await Task.detached { () -> Bool in
            var error: NSDictionary?
            return NSAppleScript(source: source)?.executeAndReturnError(&error) != nil
        }.value
    }
}
