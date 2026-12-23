# Laterly design system: the desk

Since 19 Dec 2026 Laterly follows a reference image the owner chose (a spatial notes app): one flat grey-blue
canvas with paper cards, a folder and sticky notes lying on it, black pill toolbars, and tight grey-and-black
system type. It replaces the native macOS profile of 21 Nov 2026. The features, shortcuts and flows didn't change.

## Canvas and window

- `.windowStyle(.hiddenTitleBar)`; the whole window is `ColorRole.canvas`. No sidebar panel, container, separators,
  Liquid Glass or translucency.
- `canvasSurface()` sets the canvas, Laterly's text colours and tint on a window, sheet or panel.
- The 204 pt sidebar sits straight on the canvas. `SidebarRow` is 30 pt; the current place is a black pill.
- Window drags come only from `WindowDragArea` (sidebar top, empty top-bar space, the `Grip` dots). Never
  `isMovableByWindowBackground`. Minimum window 980 × 600.

## Objects (`Design/Paper.swift`)

- `PaperBackground`: a sheet with soft corners and a soft shadow. `spread` adds two turned sheets behind it. The top
  sheet stays straight, so its text stays sharp.
- `FolderHeader`: the current place as a folder with a notch, papers behind it, the count in grey over the name.
- `Sticky`: note colours (yellow, lime, blue, peach) with fixed dark writing in both modes, and a small steady tilt.

## Screens

- `TopBar`: a pill of list controls and the grip on the left, a bare + (Save Link) and search in the middle, a pill
  of article controls on the right, hidden while no article is open. The search field becomes a slip of paper while it's in use.
- Library: `FolderHeader`, then `LinkRow` cards (340 pt column, 310 compact): grey line (site, time, date), title,
  excerpt, picture, tags. The selected card has sheets behind it and an ink edge, grey when the list isn't focused.
- Reader: one large sheet on a loose stack. Grey facts line, then the title. Pictures have 12 pt corners.
- Highlights: sticky notes grouped by article. They straighten under the pointer.
- Floating bars and notices are black pills (`floatingPill()`), drawn with the dark variants of the colour roles.
- Settings: sidebar and search on the canvas, the page's native grouped form on a sheet of paper.
- Sheets and the menu bar panel: canvas, `paperField()` fields with permanent labels, `.pill` and `.mainPill`
  buttons. The note editor is a peach sticky note.
- Onboarding: the MaclovingKit template with Laterly's canvas, paper and pills (`Onboarding.style`).
- About is the shared `MaclovingAbout`. Menus and alerts are the system's.

## Type

The system font (SF), `.lfont(_:)` roles: 11 caption, 13 body and headline, 15 card title, 21 display. 15 and 21
are set tight. Sizes scale with Settings › General › Text size. The reader's default typeface is System; Bitter,
Charter, Georgia and Assistant stay available, and a typeface someone already chose is kept.

## Colour

`ColorRole` in `Design/DesignSystem.swift` is the only place interface colours live, each with light, dark and
(for text) Increase Contrast values.

| Role | Light | Dark |
|---|---|---|
| canvas | C3CACE | 1B2023 |
| paper / sheets behind | F0F4F7 / E3E9ED | 30383D / 272E32 |
| folder | D2D9DC | 3A4348 |
| ink | 0A1117 | F1F5F7 |
| grey line (kicker) | 60686D | A3ADB3 |
| pill | 070E14 | 070E14 with a grey edge |
| accent | ink | lime C4EC4E |

Highlights use the sticky colours in light mode and darker washes in dark mode. A test checks 4.5:1 for text on the
surfaces it's used on, and 3:1 for the large grey line on the folder.

## Icons

SF Symbols, mapped once in `Glyph`, thin (regular) in pills and medium on the canvas. A test checks each exists.

## Verifying

`./script/snapshots.sh` renders onboarding, every screen, Settings, the sheets, the pills and the menu bar panel,
light and dark, into `build/snapshots/`. It also checks that an article opens at its header and that a highlight
opens at the highlight. Hover, dragging and real popovers need the running app.
