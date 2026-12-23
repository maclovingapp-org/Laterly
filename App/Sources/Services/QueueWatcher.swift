import Foundation
import LaterlyCore

/// Wakes Laterly when the Share extension drops a link into the App Group queue: a Darwin notification
/// from the extension, and a file-system watch on the folder as a backup. No polling.
@MainActor
final class QueueWatcher {
    private let directory: URL
    private let onChange: @MainActor () -> Void
    private var source: DispatchSourceFileSystemObject?

    init(directory: URL, onChange: @escaping @MainActor () -> Void) {
        self.directory = directory
        self.onChange = onChange
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let descriptor = open(directory.path, O_EVTONLY)
        if descriptor >= 0 {
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename], queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.fire() }
            }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            self.source = source
        }
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), observer, { _, observer, _, _, _ in
            guard let observer else { return }
            let watcher = Unmanaged<QueueWatcher>.fromOpaque(observer).takeUnretainedValue()
            DispatchQueue.main.async { MainActor.assumeIsolated { watcher.fire() } }
        }, SaveQueue.darwinNotification as CFString, nil, .deliverImmediately)
    }

    private var pending = false

    fileprivate func fire() {
        // Coalesce bursts (a file write raises several events).
        guard !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            MainActor.assumeIsolated {
                self?.pending = false
                self?.onChange()
            }
        }
    }

    deinit {
        source?.cancel()
        CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passUnretained(self).toOpaque())
    }
}
