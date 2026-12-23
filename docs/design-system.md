# Shelfwright design system: Plaster and spines

Shelfwright draws its own interface instead of Liquid Glass or system materials (owner decision for
the 13 Nov 2026 pack), while staying a native Mac app: SwiftUI and AppKit, real menus, keyboard,
VoiceOver, Light and Dark, Increase Contrast, Reduce Motion and larger text. It must not look like
Fontwell or any other Macloving app.

Code: `Shelfwright/Design/DesignSystem.swift` (tokens), `Glyphs.swift` (icons), `Controls.swift`
(controls). Views never use literal colours, fonts or sizes.

## The idea

A bookcase of spines on a plain, pale wall. Books stand on thin graphite ledges in their own cover
colours; groups (an author, a series, a letter) stand side by side along a shelf, and each group has a
typeset label on the shelf edge below it, as in a library. The first book of a group of three or more
faces out. The details panel is a library catalogue card: shelf mark, author heading, title paragraph
with imprint, collation, series in brackets, notes, ISBN, numbered tracings for tags, and the hole for
the drawer rod. No wood, no textures, no gradients, no fake 3D.

## Where the colours come from

The app icon (`Design/icon/generate.py`, original artwork): four spines (oxblood, deep teal, ochre with
a cream label, graphite navy) and a leaning cream spine on a graphite ledge, against pale plaster. The
interface takes those colours as roles.

## Colour roles

| Role | Light | Dark | Used for |
|---|---|---|---|
| `wall` | #F3EFE7 | #18191B | Window background, behind the shelves |
| `sidebar` | #EAE4D8 | #121315 | The index on the left |
| `card` | #FCFAF5 | #222220 | Catalogue cards, sheets, popovers |
| `field` | #FFFFFF | #2A2A28 | Text fields |
| `hover` | #E6DFD1 | #2A2B2D | Pointer-over wash |
| `selectedRow` | #E9DED9 | #3A2A27 | Selected sidebar row, selected segment |
| `ink` | #1E2326 | #EEE8DC | Text and icons |
| `ink2` | #4B5055 | #C2BBAE | Secondary text |
| `ink3` | #5A5E62 | #A39D92 | Captions, counts, hints |
| `accent` (oxblood) | #8E2B25 | #D9786C | What is chosen: the primary button, the selected book's mark on the ledge, check boxes and switches that are on, the selected segment's underline |
| `accentText` | #8E2B25 | #E58B7F | Index letters, selected sidebar glyph |
| `onAccent` | #FCFAF5 | #1B1513 | Text on oxblood |
| `focus` (teal) | #2F6B66 | #7DBDB5 | Keyboard focus rings only |
| `tealText` | #2A5E59 | #86C2BA | Links on the card (series, tracings) |
| `ochre` / `ochreText` | #C38B2C / #835A12 | #D9A443 / #E1B05A | Reading progress, ratings, highlights |
| `control` | #7B7468 | #837D72 | Outlines of buttons, fields and segments |
| `rule` | #D9D1C3 | #34332F | Decorative hairlines (never the only boundary of a control) |
| `ledge` | #2A2F33 | #D8D0C2 | Shelf ledges |
| `cardRule` | #C9A9A2 | #5B3A35 | The red rule across the top of a catalogue card |
| `warningText`, `dangerText`, `successText` | #8A4B0C, #A0281F, #2D6A3E | #E7A65C, #EF8A7E, #8FCB9D | Notices, always with words |

Increase Contrast swaps ink, accents, focus, control and rule for darker (light) or brighter (dark)
values; see `Palette` in DesignSystem.swift.

**Spines** use the cover's characteristic colour (a saturation-weighted average, `ImageCodec.spineColor`),
held in a calm range, and then nudged lighter or darker until the title on the spine (cream or graphite,
whichever contrasts more) reaches 4.5:1. The unit test `spineTextAlwaysReadable` checks every colour
in a 16-step RGB cube in both appearances.

## Contrast (WCAG 2.x, measured)

`Design/tools/contrast.py` measures every text colour (needs 4.5:1) and every control and ledge colour
(needs 3:1) against every surface it can sit on. All pass. Lowest values:

| Mode | Lowest text | Lowest control |
|---|---|---|
| Light | ink3 on hover 4.9:1 | control on hover 3.5:1 |
| Dark | ink3 on selectedRow 5.1:1 | control on selectedRow 3.0:1 |
| Light, Increase Contrast | ink3 on hover 7.6:1 | control on hover 6.6:1 |
| Dark, Increase Contrast | ink3 on selectedRow 7.6:1 | control on selectedRow 5.3:1 |

Text on oxblood: 8.0:1 (light), 5.9:1 (dark). Re-run the script after changing any colour.

## Type

Two bundled typefaces, both SIL Open Font License (licences in `Shelfwright/Resources/Fonts`):

- **EB Garamond** for titles, shelf labels, the catalogue card, index entries and book titles in lists.
  Shelf labels use its true small caps, tracked +0.6.
- **Jost** for controls, the sidebar, captions and counts.

| Style | Face | Size (pt) |
|---|---|---|
| display (place title) | Garamond 400 | 30 |
| cardTitle | Garamond 500 | 19 |
| cardBody | Garamond 400 | 15 |
| cardSmall | Garamond 500 | 13.5 |
| shelfLabel | Garamond 500 small caps | 15.5 |
| indexEntry / indexLetter | Garamond 400 | 16 / 24 |
| spine | Garamond 600 | up to 12.5 |
| bookTitle | Garamond 400 | 15.5 |
| control | Jost 500 | 13 |
| body | Jost 400 | 13 |
| sidebar | Jost 400 | 13.5 |
| caption | Jost 400 | 11.5 |
| micro | Jost 500 | 10.5 |
| section | Jost 600 | 11 |

Sizes scale with View › Text Size (Small, Standard, Large, Larger: 0.92 to 1.26) and with the
system's text size through `relativeTo:`. Book content keeps its own fonts unless the reader
chooses another.

## Space, shape, motion

- Spacing: 2, 4, 8, 12, 16, 24, 32, 48.
- Radii: spine 2.5, cover 2, card 4, control and field 5, sheet 8. Deliberately square-ish; nothing
  is pill-shaped.
- Strokes: hairline 1, control 1, focus 2, ledge 3.
- Layout: sidebar 228, catalogue card 336, header 76. The card steps aside automatically when the
  window is too narrow for it.
- Motion: a selected book lifts 10 pt and a hovered one 4 pt with a short spring (0.26 s); panels
  slide in 0.2 s. Reduce Motion turns all of it off.

## Glyphs

`Glyphs.swift`: 46 icons on a 16-point grid, one stroke weight (1.4 pt at 16 pt), round caps and
joins, outlines except the filled star, filled bookmark and the three dots. A unit test checks that
every glyph stays inside its grid. No SF Symbols in Shelfwright's own windows (the shared
onboarding template's icon tiles are not used).

## Controls

| Control | Look |
|---|---|
| Primary button | Oxblood fill, cream Jost 500 text, radius 5, one per surface |
| Secondary button | Card fill, 1 pt control outline |
| Quiet button | No fill; hover wash |
| Destructive | Danger-red text and outline |
| Icon button | 28 pt square, glyph in ink2; on = selectedRow fill with oxblood glyph |
| Segmented | Outlined group; the selected segment is card-coloured with a 2 pt oxblood underline |
| Switch | 32 × 18; off: outlined track, control-coloured knob; on: oxblood track, cream knob |
| Check box | 15 pt square, radius 3; on: oxblood with a cream check |
| Text field | White field, 1 pt control outline, 2 pt teal outline while focused |
| Rating | Five ochre stars, adjustable with VoiceOver and arrow keys |
| Progress | A 3 pt line: oxblood for work, ochre for reading |
| Menus, alerts, open and save panels, tooltips, the list's table header | The system's |
| Focus ring | 2 pt teal, 3 pt outside the control |

Disabled controls fade to 45% and say why in their help tag.

## Screens

- **Library window**: sidebar (Library, Browse, Collections, Saved Searches, Checks, E-readers),
  header (place title in Garamond, count, search, Shelf/List, Arrange, Add Books, card toggle),
  shelf or list, footer strip for progress and messages, catalogue card on the right.
- **Shelf**: groups side by side; spines vary in height by title and width by length; selected
  books lift and get an oxblood mark on the ledge; focus is a teal ring. Covers view shows every
  book face out.
- **Index** (Authors, Series, Tags): letter headings in oxblood Garamond, entries with leader dots
  and counts, in columns.
- **Catalogue card**: as above. Edit turns it into a form on the same card stock; several selected
  books get the batch card.
- **Reader**: its own themes (Paper, Sepia, Dusk, Night), a thin top strip and a bottom strip with
  chapter, progress and page; sidebar with Contents, Marks, Notes and Search.
- **Settings**: four sections in Shelfwright's controls.
- **Onboarding**: the shared MaclovingOnboarding template through its style hook, in Garamond and
  Jost, plaster background, oxblood buttons, with a live piece of shelf on the welcome page.

## States

Every place has loading, empty, populated and error states: an empty library shows an empty
dashed shelf with Add Books, Import calibre Library and Watch a Folder; a search with no matches says
so and offers Clear Search; Reading Now, Recently Added, collections, saved searches and the checks
each explain themselves when empty; a library that can't open says the files are untouched.
Protected books carry a lock on the shelf and a notice on the card. E-readers that need access show
Allow Access.

## Owner decisions

- 13 Nov 2026: own look, no Liquid Glass; EB Garamond and Jost (from the build prompt).
- 13 Nov 2026 (run notes): build the whole app in this look without waiting for approval; the owner
  reviews `docs/design-review/` later.
