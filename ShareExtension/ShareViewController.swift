import AppKit
import LaterlyCore
import UniformTypeIdentifiers

/// Share › Laterly. Shows the page's title, takes optional tags, and on Save drops the link into the
/// App Group queue and closes at once. Laterly itself does the fetching.
final class ShareViewController: NSViewController {
    private let titleLabel = NSTextField(labelWithString: "")
    private let hostLabel = NSTextField(labelWithString: "")
    private let tagsField = NSTextField(string: "")
    private let saveButton = NSButton(title: "Save", target: nil, action: nil)
    private var links: [(URL, String?)] = []

    override var nibName: NSNib.Name? { nil }

    override func loadView() {
        let view = CanvasView(frame: NSRect(x: 0, y: 0, width: 380, height: 150))
        let heading = NSTextField(labelWithString: "Save to Laterly")
        // The app's card type: a grey line, then a bold title.
        heading.font = .systemFont(ofSize: 15)
        heading.textColor = .secondaryLabelColor
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        hostLabel.font = .systemFont(ofSize: 11)
        hostLabel.textColor = .secondaryLabelColor
        tagsField.placeholderString = "Tags, separated by commas (optional)"
        tagsField.setAccessibilityLabel("Tags")
        saveButton.target = self
        saveButton.action = #selector(save)
        saveButton.keyEquivalent = "\r"
        saveButton.bezelStyle = .push
        saveButton.bezelColor = NSColor(srgbRed: 0.027, green: 0.055, blue: 0.078, alpha: 1)
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"
        cancel.bezelStyle = .push
        let buttons = NSStackView(views: [NSView(), cancel, saveButton])
        buttons.distribution = .fill
        let stack = NSStackView(views: [heading, titleLabel, hostLabel, tagsField, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: view.topAnchor),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tagsField.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            titleLabel.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
        ])
        self.view = view
        loadItems()
    }

    private func loadItems() {
        saveButton.isEnabled = false
        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        let group = DispatchGroup()
        let found = FoundLinks()
        for item in items {
            let title = item.attributedContentText?.string ?? item.attributedTitle?.string
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    group.enter()
                    provider.loadItem(forTypeIdentifier: UTType.url.identifier) { value, _ in
                        if let url = (value as? URL) ?? (value as? Data).flatMap({ URL(dataRepresentation: $0, relativeTo: nil) }), !url.isFileURL {
                            found.add([(url, title)])
                        }
                        group.leave()
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    group.enter()
                    provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) { value, _ in
                        if let text = value as? String {
                            let urls = LinkCleaner.links(in: text)
                            found.add(urls.map { ($0, nil) })
                        }
                        group.leave()
                    }
                }
            }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            let links = found.all
            self.links = links
            if let first = links.first {
                self.titleLabel.stringValue = links.count == 1 ? (first.1 ?? first.0.absoluteString) : "\(links.count) links"
                self.hostLabel.stringValue = LinkCleaner.displayHost(first.0)
                self.saveButton.isEnabled = true
            } else {
                self.titleLabel.stringValue = "There's no web link to save here."
            }
            self.view.window?.makeFirstResponder(self.tagsField)
        }
    }

    @objc private func save() {
        let group = Bundle.main.object(forInfoDictionaryKey: "LaterlyAppGroup") as? String ?? "group.com.macloving.laterly"
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            fail("Laterly's shared folder isn't available.")
            return
        }
        let queue = SaveQueue(directory: container.appendingPathComponent("Queue", isDirectory: true))
        let tags = tagsField.stringValue.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        do {
            for (url, title) in links {
                try queue.enqueue(QueuedSave(url: url.absoluteString, title: title, tags: tags, source: .share))
            }
        } catch {
            fail("The link couldn't be handed to Laterly: \(error.localizedDescription)")
            return
        }
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(SaveQueue.darwinNotification as CFString), nil, nil, true)
        extensionContext?.completeRequest(returningItems: nil)
        // Open Laterly in the background if it isn't running, so the page is fetched soon.
        if NSRunningApplication.runningApplications(withBundleIdentifier: "com.macloving.laterly").isEmpty,
           let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.macloving.laterly") {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.addsToRecentItems = false
            NSWorkspace.shared.openApplication(at: app, configuration: configuration)
        }
    }

    private func fail(_ message: String) {
        titleLabel.stringValue = message
        saveButton.isEnabled = false
    }

    @objc private func cancel() {
        extensionContext?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
    }
}

/// Collects links from item providers, which answer on background queues.
private final class FoundLinks: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [(URL, String?)] = []

    func add(_ new: [(URL, String?)]) { lock.withLock { items += new } }
    var all: [(URL, String?)] { lock.withLock { items } }
}

/// Laterly's flat grey-blue canvas (ColorRole.canvas in the app), light and dark.
private final class CanvasView: NSView {
    override var wantsUpdateLayer: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    override func updateLayer() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let value: UInt32 = dark ? 0x1B2023 : 0xC3CACE
        layer?.backgroundColor = CGColor(srgbRed: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
                                         blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }
}
