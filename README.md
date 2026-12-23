<p align="center">
  <a href="https://macloving.app/apps/laterly"><img src="docs/icon.png" width="128" height="128" alt="Laterly app icon"></a>
</p>

<h1 align="center">Laterly for Mac</h1>

<p align="center"><strong>Save links to read later, and keep a clean copy of every article on your Mac.</strong></p>

<p align="center">
  <img alt="macOS: 26+" src="https://img.shields.io/badge/macOS-26%2B-1f6feb">
  <img alt="Mac: Apple silicon" src="https://img.shields.io/badge/Mac-Apple%20silicon-444">
  <img alt="License: GPL-3.0" src="https://img.shields.io/badge/License-GPL--3.0-2ea043">
  <img alt="Price: Free" src="https://img.shields.io/badge/Price-Free-8957e5">
</p>

<p align="center">
  <a href="https://macloving.app/download/laterly"><strong>Download</strong></a> ·
  <a href="https://macloving.app/apps/laterly">Website</a> ·
  <a href="#features">Features</a> ·
  <a href="#questions">Questions</a> ·
  <a href="https://macloving.app/support">Support</a>
</p>

A read-later app for the Mac. Saves a clean, searchable copy of each page with its pictures, so it stays yours even if the page disappears.

<!-- screenshot: docs/screenshot-light.png and docs/screenshot-dark.png go here once they exist -->

## What it does

Laterly saves links to read later and keeps them. Each page you save is fetched once and stored on your Mac as a clean article: the text, headings, quotes, lists, code, tables and pictures, without navigation, adverts, share bars, cookie banners or comments. It reads offline and stays in your library even if the original page goes away.

Save from the Share menu in any app, with a keyboard shortcut that saves your browser's front tab, by pasting or dropping a link, from the menu bar, or with a Shortcuts action. Saving returns at once and the page is fetched in the background. Then read in a calm reader, highlight what matters, add notes, and find anything again with search across titles, sites, tags, highlights and the full text.

Use it to:

- Keep every article you save, even after the page changes or disappears
- Read saved pages offline in a clean, distraction-free view
- Find any article again by a word in its text, a tag or a highlight
- Bring an existing reading list over from an export file in a few seconds

## Features

- **Save from anywhere:** Share menu in any app, a shortcut (Control-Option-L by default) for the browser's front tab, paste or drop a link, the menu bar panel, a laterly:// link or the Save Link to Laterly Shortcuts action.
- **A clean copy of every page:** Title, author, site, date, reading time and the article itself with its pictures, with the clutter removed. Pictures are stored so articles read offline.
- **Handles awkward pages:** Failed fetches are retried later, pages that are gone are marked and kept, paywalled pages keep their opening and say so, PDFs are stored with searchable text, and videos keep their title, description and picture.
- **A calm reader:** Four typefaces, adjustable text size, narrow, medium or wide columns, and Paper, Manila, Night or matching the system appearance.
- **Highlights and notes:** Highlight in four colours and add notes. Every highlight is in one place, searchable, and exportable to Markdown or CSV.
- **Search everything:** Search titles, sites, authors, tags, highlights, notes and the full text of every article, with results as you type.
- **Tags, stars and saved searches:** Coloured tags, a star, Unread and Archive, and saved searches. Untagged, Long reads, Quick reads and Videos come built in.
- **Import and export:** Import CSV and HTML exports from other read-later services, browser bookmark files and plain lists of links, with duplicates merged. Export to HTML pages, Markdown files with pictures, CSV or a bookmarks file.
- **Made for the keyboard:** Arrow keys move through cards, Return reads, Escape goes back, and single keys star, archive, tag or open the original. Every command is in the menu bar.

## Install

1. [Download Laterly](https://macloving.app/download/laterly) from macloving.app.
2. Open the disk image and drag Laterly to Applications.
3. Open it. Laterly checks macloving.app for updates and installs them when you agree.

The download is signed and notarized by Apple. It's free, with no Macloving account.

## Requirements

- macOS 26 or later
- A Mac with Apple silicon
- The Share menu entry may need to be turned on once in System Settings > General > Login Items & Extensions > Sharing.

### Permissions

| Permission | Why |
| --- | --- |
| Automation (your browser) | Optional. Asked by macOS the first time you use the save-tab shortcut in each browser, so Laterly can ask that browser for the front tab's address and title. Nothing else is read. Without it, use the Share menu or paste links. |
| Login Items | Only if you turn on Open at Login in Settings. Off by default. |

## Privacy

- **Network:** Laterly downloads only the pages you save and their pictures, signed out and without cookies, and checks macloving.app for updates. Tracking parameters are removed from links before they are stored.
- **Your data:** Your library, articles, highlights and settings stay on your Mac in Laterly's own folder. No accounts, analytics or telemetry, and nothing about what you save is sent anywhere.

Read the full [privacy policy](https://macloving.app/privacy).

## Questions

### Does Laterly work offline?

Yes. Each saved page is stored on your Mac with its pictures, so you can read and search it without a connection. New links are fetched when you are back online.

### What happens if a page needs a sign-in or has a paywall?

Laterly saves what it can see without signing in. A paywalled page keeps its opening and says so, and a sign-in page keeps the title and link. You can always open the original.

### Can I bring my existing reading list?

Yes. File > Import reads CSV and HTML exports from other read-later services, browser bookmark files and plain lists of links, merges duplicates and fetches the pages in the background.

### Is Laterly free?

Yes, Laterly is free, with no account needed.

## Build from source

You need Xcode 27 or later.

```bash
git clone https://github.com/maclovingapp-org/Laterly.git
cd Laterly
open Laterly.xcodeproj
```

Pick the **Laterly** scheme, choose your own team under Signing & Capabilities, and press Run.

[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) explains how the code is laid out and tested.

## Help and contributing

- Found a bug or have an idea? [Open an issue](https://github.com/maclovingapp-org/Laterly/issues).
- Want to send a change? Read [CONTRIBUTING.md](CONTRIBUTING.md) first.
- Found a security problem? Please report it privately. [SECURITY.md](SECURITY.md) explains how.

## More free Mac apps from Macloving

- [Capture Duo](https://macloving.app/apps/captureduo): Record your screen and yourself, then edit or share it.
- [ChatBase](https://macloving.app/apps/chatbase): Messenger and Instagram messages in one Mac window.
- [ClipboardPop](https://github.com/maclovingapp-org/ClipboardPop): A fast, private clipboard history in your menu bar.
- [MailSure](https://github.com/maclovingapp-org/MailSure): Find out whether an email address will bounce before you send to it.

See [all apps](https://macloving.app/apps).

## License

Laterly is released under the [GPL-3.0 license](LICENSE). Third-party parts keep their own licenses.

The Macloving and Laterly names, logos and icons are not covered by that license. Please use your own if you publish a changed version.

© 2026 Macloving, a Space Cherries LLC product.
