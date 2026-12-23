# Working on Laterly

## What it does

- **Save from anywhere**: Share › Laterly in any browser or app; a global shortcut (⌃⌥L) that saves the front
  tab of Safari, Chrome, Arc, Brave, Edge, Vivaldi, Opera or Orion; paste (⌘V) or drop links on the window or
  the menu bar icon; the menu bar panel; `laterly://save?url=…&title=…&tags=a,b`; and a Shortcuts action, Save
  Link to Laterly. Saving returns at once; the page is fetched in the background.
- **Keeps a clean copy**: title, author, site, date, lead picture and reading time, and the article itself:
  headings, paragraphs, links, quotes, lists, code, tables and pictures, with navigation, adverts, share bars,
  cookie banners, newsletters and comments removed. Pictures are stored too, so articles read offline.
- **Handles the awkward ones**: a page that fails to fetch is still saved, marked and retried later; a page
  that's gone (404) is marked and kept; a paywalled page keeps its opening and says so; a sign-in page or app
  keeps only the title and link and says so; PDFs are stored and shown with their text searchable; videos keep
  their title, channel, description and picture with Watch in Browser. The original always opens with ⌘O (or O).
- **A calm reader**: System, Bitter, Charter, Georgia or Assistant; size; narrow, medium or wide column; Paper, Manila,
  Night or matching the system. Highlights in four colours, with notes; all highlights in one place, searchable,
  exportable to Markdown or CSV.
- **Organise**: tags (each with a coloured tab), a star, Unread and Archive, and saved searches (Untagged, Long
  reads, Quick reads and Videos come built in; save any search of your own).
- **Search** across titles, sites, authors, tags, highlights, notes and the full text of every article.
- **A list** of links, compact or roomy, sorted by date saved, date published, length or site.
- **Import** from Pocket (the ZIP, CSV or older HTML export), Instapaper (CSV), Raindrop (CSV or HTML) and browser
  bookmark files; duplicates are merged. **Export** everything to HTML pages, Markdown files (both with pictures),
  CSV and a bookmarks file.

## Keyboard

↑ ↓ move through the list · Return reads · Escape back to the list · Space pages · S star · E archive · O open
original · T tags · U new/opened · ⌘F search · ⌘N save a link · ⇧⌘H highlight the selection · ⇧⌘N highlight
with a note · ⌘R fetch again · ⌘⌫ delete (undo with ⌘Z) · ⌘1–⌘6 places · ⌘+ ⌘− text size. The sidebar is always visible.
Every command is in the menu bar.

## Architecture

```
Packages/LaterlyKit          the engine, no interface code (Swift 6, Swift Testing)
  LaterlyCore                HTML parser, article extractor, page metadata, link cleaning, importers,
                             exporters, the stored article format, the Share queue
  LaterlyStore               SQLite (GRDB) with migrations and an FTS5 index; links, articles, tags,
                             highlights, saved searches, pictures
  LaterlyFetch               polite page fetching, PDF text, picture download and scaling
  LaterlyServices            the fetch queue: concurrency, per-site spacing, retries, offline pause, picture cache
App/Sources                  the app (SwiftUI with AppKit where it behaves better)
  App                        LaterlyApp (scenes, Macloving setup), AppModel (state and actions), menus
  Design                     DesignSystem (tokens), Glyphs (icons), Controls
  Views                      sidebar, library screen and link rows, reader (NSTextView renderer), highlights,
                             sheets, Settings, menu bar panel, onboarding
  Services                   global shortcut (Carbon), browser tab (Apple Events), Share queue watcher,
                             menu bar item, open at login
  Intents                    the Shortcuts action
  Debug                      sample library and in-app journeys (Debug builds only)
ShareExtension               Share › Laterly (writes to the App Group queue and returns)
AppTests                     reader rendering and contrast tests
```

- **Extraction** follows Mozilla Readability's approach: parse the page (Laterly's own tolerant HTML parser,
  scripts never kept), drop hidden and unlikely elements, score paragraphs by length and commas, give the
  points to their containers, pick the best container and its related siblings, clean what's left
  conditionally (link density, images per paragraph, forms), and convert it to structured blocks. If the first
  pass finds too little, looser passes run. The result is stored as versioned, compressed JSON
  (`ArticleContent`), never as HTML, and the reader draws it natively.
- **Storage**: one SQLite database in WAL mode with atomic transactions. A damaged database is set aside and
  reported; a database from a newer Laterly is refused and left untouched. Interrupted fetches resume after a
  force quit. Deleted links can be undone until Laterly quits.
- **Search** uses SQLite FTS5 with prefix indexes and BM25 ranking (title weighted highest).
- **Fetching** never blocks saving: the queue runs off the main thread, three at a time, one per site.

## Data locations

Everything lives in Laterly's sandbox container:
`~/Library/Containers/com.macloving.laterly/Data/Library/Application Support/Laterly/`
(`Library.sqlite`, `Images/`, `Documents/` for PDFs). The Share extension's queue is in the App Group container
`~/Library/Group Containers/group.com.macloving.laterly/Queue/`. Settings are in the app's defaults.
Settings › Library › Show in Finder opens the folder.

## Permissions

See `docs/Permissions.md`. In short: network access for the pages you save, the files you pick in Open and Save
panels, the App Group for the Share extension, and (optional, asked by macOS on first use) Automation to ask your
browser for its front tab's address.

## Build and test

`./script/build_and_run.sh`, `./script/test.sh`, and `docs/Verification.md` for the in-app journeys and screenshots.

## Troubleshooting

- **Laterly isn't in the Share menu**: System Settings › General › Login Items & Extensions › Sharing, turn on
  Laterly. Run Laterly once from /Applications first.
- **The shortcut says Laterly can't read the tab**: allow Laterly for that browser in System Settings › Privacy &
  Security › Automation. Firefox doesn't share its tabs; use its Share menu.
- **A card says "Link only"**: the page needs a sign-in or isn't an article. Open the original with ⌘O.
- **A card says "Not fetched"**: Laterly retries later on its own; Link › Fetch Again tries now.
- **Pictures are missing from an old article**: the picture cache limit was reached (Settings › Library). Fetch
  Again downloads them again.
