# Working on Shelfwright

## What it does (1.0)

- **Adding books**: drag files or folders onto the window, File › Add Books (⌘O), Open With, or a
  watched folder. EPUB, PDF, MOBI, AZW3 and CBZ. Books are copied into a library folder organised by
  author and title, or left where they are (Settings › Library). Identical files are recognised and
  skipped.
- **Details** read from the file and editable on the catalogue card: title, subtitle, authors, series
  and number, publisher, date, language, ISBN, description, tags, rating, cover. Edit many books at once.
  Write details back into EPUB files; the original is kept until you choose Keep Changes or Restore
  Original. Undo works for edits and cover changes.
- **Open Library lookups** by ISBN, or title and author, with a side-by-side comparison before anything
  changes. Only the ISBN, or title and author, is sent.
- **Views**: a bookcase of spines and covers grouped by author, series or title; a list with sortable
  columns; indexes of authors, series and tags; collections (drag books onto them); saved searches.
  Search covers every detail with field syntax: `author:austen`, `tag:poetry`, `series:`, `format:pdf`,
  `lang:fr`, `year:<1900`, `rating:4`, `missing:cover`, `read:started`, `-word`, `"a phrase"`.
- **Reader** for EPUB (and MOBI/AZW3 through a cached conversion): typeface, size, margins, line spacing,
  four themes, pages or scrolling, contents, search, bookmarks, highlights and notes, position remembered.
  PDFs and comics open in simple viewers.
- **Conversion**: MOBI and AZW3 to EPUB, EPUB to PDF (with an outline), EPUB to MOBI for Kindles, CBZ to
  PDF, and Tidy EPUB (fixes the faults strict readers reject). Conversions keep the cover, contents and
  details, and add a format to the same book.
- **E-readers**: Kobo, Kindle, PocketBook and other readers that mount as a disk are recognised; books go to
  the right folder in a format the reader opens, converted if needed.
- **calibre import**: reads a calibre library's database and files, never modifying either.
- **Checks**: possible duplicates (identical files, same ISBN, same title and author), missing covers,
  missing details, protected books.
- **DRM**: protected books are detected and catalogued, never opened, converted or unlocked.

## Build, test, run

```bash
./script/build_and_run.sh              # Debug build and launch
./script/build_and_run.sh --release    # Release configuration
./script/build_and_run.sh --fixtures   # Debug, with a generated sample library (never the real one)
./script/test.sh                       # core package tests and app unit tests
```

DerivedData lives in `~/Library/Developer/Xcode/DerivedData/Shelfwright-local` (never on the SMB share).
`project.yml` is the source of truth (`xcodegen generate`); the generated project is committed.

## Architecture

- `Packages/ShelfwrightCore` (Swift package, no interface code)
  - `ShelfwrightCore`: ZIP reader and writer; EPUB reader, writer, builder and tidy; MOBI/KF8 reader
    (PalmDB, PalmDOC, HUFF/CDIC, EXTH, INDX, skeleton/fragment reassembly) and MOBI writer; PDF and CBZ
    details; the library store (SQLite, one actor), importer, search, duplicates; calibre import; Open
    Library; e-reader detection and sending; `FixtureFactory` for generated test books.
  - `ShelfwrightRender`: EPUB to PDF with the AppKit text system.
  - Tests (Swift Testing) against real Project Gutenberg books in `Tests/.../Fixtures` and generated ones.
- `Shelfwright` (the app): `App` (model, menus, settings, onboarding, devices, covers), `Design` (tokens,
  glyphs, controls), `Library` (window, sidebar, shelf, list, index, catalogue card, sheets), `Reader`
  (EPUB reader with its page script, PDF and comic viewers), `Debug` (fixture library, snapshots,
  acceptance journeys, performance; Debug builds only).
- `ShelfwrightTests`: design tokens, glyphs and shelf layout.

The design is documented in `docs/design-system.md`; decisions in `docs/DECISIONS.md`.

## Permissions

None at launch. Files and folders come from drag and drop or open panels (App Sandbox), remembered with
security-scoped bookmarks. The network is used only for Open Library lookups when you ask, and for
updates. Details in `docs/Permissions.md`.

## Data

Inside the sandbox container `~/Library/Containers/com.macloving.shelfwright/Data/`:

- `Library/Application Support/Shelfwright/Library.sqlite`: the library database (WAL).
- `…/Shelfwright/Covers/`: one JPEG per book. `…/Shelfwright/Originals/`: EPUBs kept until you confirm
  written details. `…/Shelfwright/Books/`: the library folder unless you chose another.
- `Library/Caches/Shelfwright/`: cover thumbnails and converted copies for reading MOBI/AZW3.
- Settings in the app's preferences (UserDefaults).

## Troubleshooting

- **A book won't open**: protected books show a lock and can't be opened. Otherwise use Tidy EPUB, or
  Show in Finder to check the file is still there (books left in place break if moved).
- **An e-reader doesn't appear**: plug it in and unlock it; choose Allow Access in the sidebar, or File ›
  Add E-reader… and pick its disk.
- **Lookups fail**: they need an internet connection; nothing else depends on it.
- **The library can't be opened**: the window says why; your files are untouched. A database from a newer
  Shelfwright is refused rather than changed.
