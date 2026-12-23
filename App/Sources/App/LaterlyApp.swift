import AppKit
import LaterlyCore
import MaclovingKit
import MaclovingOnboarding
import SwiftUI

/// Laterly's place on Macloving.
enum MaclovingSetup {
    /// Sparkle refuses to start without the app's update key, which the website session adds at the first
    /// release (Config/Version.xcconfig). Until then Laterly runs without the updater.
    static var updatesConfigured: Bool {
        !((Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String) ?? "").isEmpty
    }

    /// Laterly's Macloving object, created here and nowhere else.
    @MainActor static let shared: Macloving? = updatesConfigured
        ? Macloving(appSlug: "laterly")
        : nil
}

/// The shared About window always; updates and Report a Problem from the kit once it runs.
struct MaclovingMenus: Commands {
    var body: some Commands {
        if let macloving = MaclovingSetup.shared {
            MaclovingCommands(macloving: macloving)
        } else {
            MaclovingAboutCommand()
            CommandGroup(after: .help) {
                Button("Report a Problem\u{2026}") { NSWorkspace.shared.open(URL(string: "https://macloving.app/support")!) }
            }
        }
    }
}

@main
struct LaterlyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared

    var body: some Scene {
        Window("Laterly", id: "main") {
            MainWindow()
                .environment(model)
                .environment(\.textScale, CGFloat(model.textScale))
                .frame(minWidth: Metrics.minimumWindow.width, minHeight: Metrics.minimumWindow.height)
                .onOpenURL { delegate.handle(url: $0) }
                .maclovingOnboarding(style: Onboarding.style, pages: Onboarding.pages, onFinish: { _ in AppModel.shared.focusListToken += 1 })
        }
        .defaultLaunchBehavior(.presented)
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 820)
        .commands {
            MaclovingMenus()
            MaclovingOnboardingCommand(style: Onboarding.style, pages: Onboarding.pages)
            LaterlyCommands(model: model)
        }

        Settings {
            SettingsView()
                .environment(model)
                .environment(\.textScale, CGFloat(model.textScale))
                .toolbar(removing: .title) // Settings scenes draw it even with a hidden title bar.
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The delegate SwiftUI created (NSApp.delegate is SwiftUI's own adaptor, not this object).
    private(set) static weak var shared: AppDelegate?

    override init() {
        super.init()
        AppDelegate.shared = self
    }
    private var statusItem: StatusItemController?
    private var queueWatcher: QueueWatcher?
    private var hotKey: HotKey?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Typeface.registerBundledFonts()
        _ = MaclovingSetup.shared
        let model = AppModel.shared
        model.start()
        queueWatcher = QueueWatcher(directory: model.paths.queue) { AppModel.shared.drainShareQueue() }
        model.drainShareQueue()
        updateStatusItem()
        updateHotKey()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                self.updateStatusItem()
                self.updateHotKey()
            }
        }
        #if DEBUG
        DebugAutomation.startIfRequested()
        #endif
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        AppModel.shared.drainShareQueue()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // With the menu bar icon on, Laterly keeps running for quick saves.
        !Preferences.showMenuBarIcon
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showMainWindow() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.shutDown()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { handle(url: url) }
    }

    func showMainWindow() {
        NSApp.activate()
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true || $0.title == "Laterly" }) {
            window.makeKeyAndOrderFront(nil)
        } else {
            AppModel.shared.openMainWindow?()
        }
    }

    /// `laterly://save?url=…&title=…&tags=a,b`, `laterly://open`.
    func handle(url: URL) {
        guard url.scheme == "laterly" else {
            // A web link opened with Laterly (from Finder, a .webloc, the Dock): save it.
            if url.scheme == "http" || url.scheme == "https" { AppModel.shared.save(url, source: .urlScheme) }
            return
        }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let items = components?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        switch url.host() ?? "" {
        case "save", "add":
            guard let raw = value("url"), let link = LinkCleaner.parse(raw) else {
                AppModel.shared.post("That laterly:// link has no web address to save.", kind: .problem)
                return
            }
            let tags = value("tags")?.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) } ?? []
            AppModel.shared.save(link, title: value("title"), tags: tags, source: .urlScheme)
        default:
            showMainWindow()
        }
    }

    func updateStatusItem() {
        if Preferences.showMenuBarIcon {
            if statusItem == nil { statusItem = StatusItemController() }
        } else {
            statusItem?.remove()
            statusItem = nil
        }
    }

    func updateHotKey() {
        let shortcut = Preferences.saveTabShortcut
        if hotKey?.shortcut == shortcut { return }
        hotKey = nil
        guard let shortcut else { return }
        hotKey = HotKey(shortcut: shortcut) {
            Task { @MainActor in await BrowserTab.saveFrontTab() }
        }
    }
}

/// Small settings kept in UserDefaults.
enum Preferences {
    static var showMenuBarIcon: Bool {
        get { UserDefaults.standard.object(forKey: "showMenuBarIcon") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "showMenuBarIcon") }
    }

    /// The global shortcut that saves the front browser tab. Default ⌃⌥L; nil turns it off.
    static var saveTabShortcut: Shortcut? {
        get {
            if UserDefaults.standard.bool(forKey: "saveTabShortcutOff") { return nil }
            guard let data = UserDefaults.standard.data(forKey: "saveTabShortcut"),
                  let shortcut = try? JSONDecoder().decode(Shortcut.self, from: data) else { return .defaultSaveTab }
            return shortcut
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: "saveTabShortcut")
                UserDefaults.standard.set(false, forKey: "saveTabShortcutOff")
            } else {
                UserDefaults.standard.set(true, forKey: "saveTabShortcutOff")
            }
        }
    }
}
