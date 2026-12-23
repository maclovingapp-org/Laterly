import AppKit
import Carbon
import LaterlyCore

/// "Save Current Browser Tab": asks the front browser for its tab's address with one Apple Event.
/// macOS asks the person the first time (Automation permission); nothing else is read.
@MainActor
enum BrowserTab {
    struct Browser: Sendable {
        let bundleID: String
        let name: String
        let script: String
    }

    static let browsers: [Browser] = [
        Browser(bundleID: "com.apple.Safari", name: "Safari", script: safari("com.apple.Safari")),
        Browser(bundleID: "com.apple.SafariTechnologyPreview", name: "Safari Technology Preview", script: safari("com.apple.SafariTechnologyPreview")),
        Browser(bundleID: "com.google.Chrome", name: "Google Chrome", script: chromium("com.google.Chrome")),
        Browser(bundleID: "com.google.Chrome.beta", name: "Chrome Beta", script: chromium("com.google.Chrome.beta")),
        Browser(bundleID: "company.thebrowser.Browser", name: "Arc", script: chromium("company.thebrowser.Browser")),
        Browser(bundleID: "com.brave.Browser", name: "Brave", script: chromium("com.brave.Browser")),
        Browser(bundleID: "com.microsoft.edgemac", name: "Microsoft Edge", script: chromium("com.microsoft.edgemac")),
        Browser(bundleID: "com.vivaldi.Vivaldi", name: "Vivaldi", script: chromium("com.vivaldi.Vivaldi")),
        Browser(bundleID: "com.operasoftware.Opera", name: "Opera", script: chromium("com.operasoftware.Opera")),
        Browser(bundleID: "com.kagi.kagimacOS", name: "Orion", script: safari("com.kagi.kagimacOS")),
    ]

    private static func safari(_ id: String) -> String {
        "tell application id \"\(id)\" to return {URL, name} of front document"
    }

    private static func chromium(_ id: String) -> String {
        "tell application id \"\(id)\" to return {URL, title} of active tab of front window"
    }

    /// The browser that was in front before Laterly (the hot key keeps it in front).
    static func frontBrowser() -> Browser? {
        guard let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return nil }
        return browsers.first { $0.bundleID == front }
    }

    enum Permission { case granted, denied, notAsked, notRunning }

    /// The live Automation status for a browser, without asking.
    static func permission(for bundleID: String) -> Permission {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first != nil else { return .notRunning }
        var target = AEAddressDesc()
        let status = bundleID.withCString { pointer -> OSErr in
            AECreateDesc(DescType(typeApplicationBundleID), pointer, strlen(pointer), &target)
        }
        guard status == OSErr(noErr) else { return .notAsked }
        defer { AEDisposeDesc(&target) }
        let result = AEDeterminePermissionToAutomateTarget(&target, AEEventClass(typeWildCard), AEEventID(typeWildCard), false)
        switch result {
        case noErr: return .granted
        case OSStatus(errAEEventNotPermitted): return .denied
        default: return .notAsked
        }
    }

    /// Any supported browser already allowed.
    static var anyGranted: Bool {
        browsers.contains { permission(for: $0.bundleID) == .granted }
    }

    static func saveFrontTab() async {
        let model = AppModel.shared
        guard let browser = frontBrowser() else {
            let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "This app"
            model.post("\(front) can't share its tab with Laterly. Use its Share menu, or copy the link and paste it into Laterly.", kind: .problem)
            HUD.show(text: "Laterly can't read this app's tab", glyph: .warning)
            return
        }
        let script = browser.script
        let result: Result<(String, String?), TabFailure> = await Task.detached(priority: .userInitiated) {
            var error: NSDictionary?
            guard let output = NSAppleScript(source: script)?.executeAndReturnError(&error) else {
                let code = (error?[NSAppleScript.errorNumber] as? Int) ?? 0
                return .failure(code == -1743 ? .denied : .failed)
            }
            let url = output.atIndex(1)?.stringValue ?? output.stringValue ?? ""
            let title = output.atIndex(2)?.stringValue
            return .success((url, title))
        }.value
        switch result {
        case let .success((address, title)):
            guard let url = LinkCleaner.parse(address) else {
                model.post("\(browser.name)'s front tab has no web page to save.", kind: .problem)
                HUD.show(text: "No page to save", glyph: .warning)
                return
            }
            if model.save(url, title: title, source: .browserTab, announce: false) != nil {
                HUD.show(text: "Saved to Laterly", glyph: .check)
            }
        case let .failure(reason):
            if reason == .denied {
                model.post("Laterly isn't allowed to ask \(browser.name) for its tab. Allow it in System Settings › Privacy & Security › Automation.", kind: .problem)
                HUD.show(text: "Allow Laterly in Automation settings", glyph: .warning)
            } else {
                model.post("\(browser.name) didn't share its tab. Is a window open?", kind: .problem)
                HUD.show(text: "\(browser.name) didn't answer", glyph: .warning)
            }
        }
    }

    enum TabFailure: Error { case denied, failed }

    static let automationSettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!
}

