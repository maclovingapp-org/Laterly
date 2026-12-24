# Third-party licences

| Component | Version | Licence | Use |
|---|---|---|---|
| [GRDB.swift](https://github.com/groue/GRDB.swift) | 7.12.1 (exact) | MIT | SQLite access, migrations and change observation (engine package) |
| [Sparkle](https://github.com/sparkle-project/Sparkle) | 2.11.x, through MaclovingKit | MIT | Updates (direct download) |
| MaclovingKit | 0.8.2 | MIT, https://github.com/maclovingapp-org/macloving-kit | About window, onboarding template, updates |
| [Bitter](https://github.com/solmatas/BitterPro) | variable, Google Fonts | SIL Open Font License 1.1 (`App/Resources/Fonts/Bitter-OFL.txt`) | Titles and reading |
| [Assistant](https://github.com/hafontia/Assistant) | variable, Google Fonts | SIL Open Font License 1.1 (`App/Resources/Fonts/Assistant-OFL.txt`) | Interface |
| ZIP reader | adapted from Fontwell (Macloving) | GPL-3.0 (see LICENSE). © 2026 Macloving, a Space Cherries LLC product. | Reading Pocket's ZIP export |

The article extractor follows the approach of Mozilla's [Readability](https://github.com/mozilla/readability)
(Apache 2.0): scoring blocks by text length, commas and class names. It is a new Swift implementation; no
Readability source is included. Laterly's icon and glyphs are original drawings (`design/icon/draw-icon.swift`,
`App/Sources/Design/Glyphs.swift`).
