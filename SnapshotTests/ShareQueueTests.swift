import Foundation
import LaterlyCore
import Testing

/// Runs with the whole app compiled in and a throwaway folder (LATERLY_OFFSCREEN), without the snapshots.
@MainActor
@Suite("Share queue", .enabled(if: ProcessInfo.processInfo.environment["LATERLY_OFFSCREEN"] != nil
        && ProcessInfo.processInfo.environment["LATERLY_SNAPSHOTS_OUT"] == nil))
struct ShareQueueTests {
    @Test("Shared links wait while the library isn't open")
    func linksWait() throws {
        let model = AppModel.shared
        try #require(model.store == nil)
        let queue = SaveQueue(directory: model.paths.queue)
        defer { try? FileManager.default.removeItem(at: model.paths.root) }
        try queue.enqueue(QueuedSave(url: "https://example.com/story", title: "Story", source: .share))
        model.drainShareQueue()
        #expect(queue.pending().map(\.save.url) == ["https://example.com/story"])
    }
}
