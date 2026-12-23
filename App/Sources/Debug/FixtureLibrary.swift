#if DEBUG
import AppKit
import LaterlyCore
import LaterlyFetch
import LaterlyStore

/// Debug-only sample library (`--fixtures`): original text and generated pictures, in a temporary folder.
/// It never touches the real library.
@MainActor
enum FixtureLibrary {
    struct Sample {
        var title: String
        var site: String
        var author: String?
        var path: String
        var tags: [String]
        var daysAgo: Double
        var starred = false
        var archived = false
        var read = false
        var state: FetchState = .ready
        var completeness: Completeness = .full
        var kind: LinkKind = .article
        var paragraphs = 8
        var pictures = 1
        var failure: String?
    }

    static let paragraphs = [
        "The harbour wakes before the town does. By six the first boats have cleared the breakwater, engines low and steady, decks stacked with crates that smell of rope, diesel and cold water.",
        "Nobody planned the market that grew along the quay, yet every stall seems to know its place, from the baker who arrives with flour on her sleeves to the man who sharpens knives, scissors and the occasional garden spade.",
        "People who study small towns often say that routine is a kind of infrastructure, as real as roads or pipes, because it carries information, trust and help from one household to the next without anyone writing it down.",
        "When the storm came in late October, the tide rose higher than anyone could remember. It flooded cellars, lifted benches from the promenade and carried a blue rowing boat all the way to the steps of the library.",
        "Restoring an old bicycle teaches patience in a way few hobbies do. Every rusted bolt has its own history, and forcing one usually means a long evening with penetrating oil and a bruised thumb.",
        "Good soup starts with onions cooked slowly, salted early and stirred often, until they turn soft and golden, sweet enough to taste like a decision rather than an ingredient.",
        "Software teams rarely fail because of one bad decision. They fail because of a hundred small ones that each seemed reasonable: skipping a test, postponing a migration, keeping an old flag for one more release.",
        "A well written error message tells you what happened, why it matters and what to do next, in plain words, without blame, and it never asks you to contact an administrator who does not exist.",
        "Train timetables are a quiet miracle of coordination, balancing freight, passengers, repairs and weather. The people who build them talk about minutes the way poets talk about syllables.",
        "Archivists say the most fragile records are not the oldest ones, but the ones from the last thirty years, stored on formats nobody can read anymore, in folders named by people who have since left.",
        "Long walks are good for thinking because they give the mind something simple to do, one foot after another, while the harder parts of a problem untangle themselves just out of view.",
        "Every printed map is a set of choices about what to leave out, which is why two maps of the same city can feel like portraits of different places, one made of streets, the other of parks and water.",
    ]

    static let samples: [Sample] = [
        Sample(title: "How a harbour market grew without a plan", site: "The Daily Quay", author: "Mara Ellison", path: "harbour-market", tags: ["Towns", "Long reads"], daysAgo: 0.1, paragraphs: 14, pictures: 2),
        Sample(title: "Restoring forty bicycles in one winter", site: "Spoke and Sprocket", author: "Dana Whitlow", path: "forty-bicycles", tags: ["Workshop"], daysAgo: 0.6, starred: true, pictures: 1),
        Sample(title: "Why small teams should write their decisions down", site: "Field Notes", author: "Riley Okafor", path: "decisions", tags: ["Work"], daysAgo: 1.2, read: true, paragraphs: 10, pictures: 0),
        Sample(title: "Notes on making soup in a small kitchen", site: "The Slow Letter", author: "Amara Quinn", path: "soup", tags: ["Cooking"], daysAgo: 2, pictures: 1),
        Sample(title: "A field guide to train timetables", site: "Rail Notes", author: "Esme Ward", path: "timetables", tags: ["Travel", "Long reads"], daysAgo: 3, read: true, paragraphs: 16, pictures: 1),
        Sample(title: "Rates hold steady as the harbour budget grows", site: "The Ledger", author: "Priya Nandi", path: "budget", tags: [], daysAgo: 3.5, completeness: .partial, paragraphs: 2, pictures: 0),
        Sample(title: "Truing a wheel in ten minutes", site: "YouTube", author: "Workshop Sam", path: "watch", tags: ["Workshop"], daysAgo: 4, kind: .video, paragraphs: 1, pictures: 1),
        Sample(title: "The quiet work of archivists", site: "Records Review", author: nil, path: "archivists", tags: ["Work"], daysAgo: 5, starred: true, read: true, pictures: 0),
        Sample(title: "Team board", site: "plannerly.example", author: nil, path: "board", tags: [], daysAgo: 6, completeness: .titleOnly, paragraphs: 0, pictures: 0),
        Sample(title: "https://old.example.org/trip-report", site: "old.example.org", author: nil, path: "trip-report", tags: ["Travel"], daysAgo: 6.5, state: .failed,
               paragraphs: 0, pictures: 0, failure: "The page is gone (error 404)."),
        Sample(title: "Every map leaves something out", site: "Paper Atlas", author: "Jonas Feld", path: "maps", tags: ["Towns"], daysAgo: 8, archived: true, read: true, pictures: 1),
        Sample(title: "Why I walk to work", site: "Ana Lopes", author: "Ana Lopes", path: "walk", tags: [], daysAgo: 12, archived: true, read: true, paragraphs: 6, pictures: 0),
    ]

    static func populate(store: LibraryStore, images: ImageStore, paths: LibraryPaths) {
        let now = Date()
        for (index, sample) in samples.enumerated() {
            let url = URL(string: "https://\(sample.site.lowercased().replacingOccurrences(of: " ", with: ""))\(sample.site.contains(".") ? "" : ".example")/\(sample.path)")!
            guard let outcome = try? store.save(url: url, title: sample.title, tags: sample.tags, source: .window,
                                                savedAt: now.addingTimeInterval(-sample.daysAgo * 86400)) else { continue }
            let id = outcome.id
            if sample.state == .failed {
                try? store.markFailed(id, reason: sample.failure ?? "Failed", gone: false, now: now)
                continue
            }
            var blocks: [Block] = []
            var sources: [String] = []
            for paragraph in 0..<sample.paragraphs {
                if paragraph == 3 && sample.paragraphs > 8 {
                    blocks.append(.heading(level: 2, runs: [InlineRun("What changed")]))
                }
                if paragraph == 5 && sample.paragraphs > 8 {
                    blocks.append(.quote(blocks: [.paragraph(runs: [InlineRun("We kept every bolt in a jar, labelled by year, and the jars told the story better than we could.")])]))
                }
                if paragraph == 1, sample.pictures > 0 {
                    let source = "https://images.example/\(sample.path)/1.jpg"
                    sources.append(source)
                    blocks.append(.image(ArticleImage(source: source, alt: "Morning at the quay", caption: [InlineRun("The quay at seven, before the market opens.")], width: 1600, height: 1000)))
                }
                let text = paragraphs[(index * 3 + paragraph) % paragraphs.count]
                if paragraph == 2 {
                    blocks.append(.paragraph(runs: [InlineRun(String(text.prefix(60))), InlineRun(String(text.dropFirst(60).prefix(30)), style: .italic),
                                                    InlineRun(String(text.dropFirst(90)), link: nil)]))
                } else {
                    blocks.append(.paragraph(runs: [InlineRun(text)]))
                }
                if paragraph == 6 && sample.pictures > 1 {
                    let source = "https://images.example/\(sample.path)/2.jpg"
                    sources.append(source)
                    blocks.append(.image(ArticleImage(source: source, alt: "Stalls along the water", width: 1600, height: 900)))
                }
            }
            if sample.paragraphs >= 10 {
                blocks.append(.list(ordered: false, start: 1, items: [
                    [.paragraph(runs: [InlineRun("Arrive before seven if you want the bread.")])],
                    [.paragraph(runs: [InlineRun("Bring a bag; the stalls don't hand them out.")])],
                    [.paragraph(runs: [InlineRun("The knife sharpener takes cash only.")])],
                ]))
            }
            let content = ArticleContent(blocks: blocks)
            let words = sample.kind == .video ? nil : max(content.wordCount, sample.paragraphs * 160)
            let excerpt = sample.completeness == .titleOnly ? nil : content.firstParagraph.map { String($0.prefix(200)) }
            try? store.storePage(StoredPage(title: sample.title, author: sample.author, siteName: sample.site,
                                            publishedAt: now.addingTimeInterval(-sample.daysAgo * 86400 - 86400 * Double(index + 2)),
                                            excerpt: excerpt, kind: sample.kind, completeness: sample.completeness,
                                            content: sample.completeness == .titleOnly ? nil : content, plainText: content.plainText, wordCount: words,
                                            videoDuration: sample.kind == .video ? 612 : nil), for: id)
            for (offset, source) in sources.enumerated() {
                if let file = writePicture(seed: index * 7 + offset, size: CGSize(width: 1600, height: offset == 0 ? 1000 : 900), to: paths.images, name: "\(id)/\(offset).jpg") {
                    try? store.recordImage(linkId: id, source: source, file: file.name, bytes: file.bytes)
                }
            }
            if sample.pictures > 0 || sample.kind == .video,
               let thumb = writePicture(seed: index * 7, size: CGSize(width: 480, height: 300), to: paths.images, name: "thumbs/\(id).jpg") {
                try? store.setLeadImageFile(id, file: thumb.name)
            }
            if sample.starred { try? store.setStarred([id], true) }
            if sample.archived { try? store.setArchived([id], true) }
            if sample.read { try? store.setRead([id], true) }
            // Highlights on the first two articles.
            if index < 2, let text = try? store.detail(id: id)?.content?.canonicalText {
                let nsText = text as NSString
                let picks: [(String, HighlightColor, String?)] = index == 0
                    ? [("routine is a kind of infrastructure", .yellow, "True of every small team too."), ("carried a blue rowing boat all the way to the steps of the library", .blue, nil)]
                    : [("Restoring an old bicycle teaches patience", .green, nil)]
                for (quote, color, note) in picks {
                    let range = nsText.range(of: quote)
                    if range.location != NSNotFound, let anchor = HighlightAnchor.make(range: range, in: text) {
                        _ = try? store.addHighlight(linkId: id, anchor: anchor, color: color, note: note)
                    }
                }
            }
        }
    }

    /// An abstract picture in the app's palette: sky, water and a quay, so screenshots have real images.
    static func writePicture(seed: Int, size: CGSize, to root: URL, name: String) -> (name: String, bytes: Int)? {
        let skies: [UInt32] = [0xD9E4EE, 0xF1E4C8, 0xE7D3C7, 0xD6E3D3]
        let waters: [UInt32] = [0x2F5EA8, 0x3E7450, 0x22314A, 0xB5432F]
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.hex(skies[seed % skies.count]).setFill()
            rect.fill()
            NSColor.hex(0xD9A53E, alpha: 0.9).setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.width * (0.15 + Double(seed % 5) * 0.12), y: rect.height * 0.55, width: rect.height * 0.22, height: rect.height * 0.22)).fill()
            NSColor.hex(waters[seed % waters.count]).setFill()
            NSRect(x: 0, y: 0, width: rect.width, height: rect.height * 0.42).fill()
            NSColor.hex(0xFBF7EC, alpha: 0.35).setFill()
            for line in 0..<6 {
                NSRect(x: rect.width * 0.1 * Double(line % 3), y: rect.height * (0.06 + 0.06 * Double(line)), width: rect.width * 0.5, height: 3).fill()
            }
            NSColor.hex(0x1F2A3C).setFill()
            NSRect(x: rect.width * 0.55, y: rect.height * 0.42, width: rect.width * 0.45, height: rect.height * 0.08).fill()
            return true
        }
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { return nil }
        let url = root.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? data.write(to: url)) != nil else { return nil }
        return (name, data.count)
    }
}
#endif
