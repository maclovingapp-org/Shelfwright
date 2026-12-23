<p align="center">
  <a href="https://macloving.app/apps/shelfwright"><img src="docs/icon.png" width="128" height="128" alt="Shelfwright app icon"></a>
</p>

<h1 align="center">Shelfwright for Mac</h1>

<p align="center"><strong>One tidy library for your ebooks, with a reader, format conversion and sending to your e-reader.</strong></p>

<p align="center">
  <img alt="macOS: 26+" src="https://img.shields.io/badge/macOS-26%2B-1f6feb">
  <img alt="Mac: Apple silicon" src="https://img.shields.io/badge/Mac-Apple%20silicon-444">
  <img alt="License: GPL-3.0" src="https://img.shields.io/badge/License-GPL--3.0-2ea043">
  <img alt="Price: Free" src="https://img.shields.io/badge/Price-Free-8957e5">
</p>

<p align="center">
  <a href="https://macloving.app/download/shelfwright"><strong>Download</strong></a> ·
  <a href="https://macloving.app/apps/shelfwright">Website</a> ·
  <a href="#features">Features</a> ·
  <a href="#questions">Questions</a> ·
  <a href="https://macloving.app/support">Support</a>
</p>

Keep EPUB, PDF, MOBI, AZW3 and comic files in one library with proper covers and details, read them, convert them and send them to an e-reader.

<!-- screenshot: docs/screenshot-light.png and docs/screenshot-dark.png go here once they exist -->

## What it does

Shelfwright gathers your ebooks into one library on your Mac. Drag in files or whole folders and it reads the title, authors, series, cover and other details from each book, files a copy by author and title, and skips files it already has. Your books appear as spines and covers on a bookcase, or in a sortable list.

Fix details one book at a time or many at once, look them up on Open Library when you ask, and write them back into EPUB files. Read EPUB, MOBI and AZW3 books in a reader with your choice of typeface, size and theme. Convert between formats, and send books to an e-reader connected with a cable in a format it can open.

Use it to:

- All your ebooks in one place, sorted by author and title, without duplicates
- Correct titles, authors, series and covers, fixed one book or many at a time
- Books ready for your e-reader, converted to a format it opens
- A comfortable place to read on your Mac, with bookmarks, highlights and notes

## Features

- **A bookcase for your library:** Books stand as spines and covers, grouped by author, series or title, or in a list with sortable columns. Browse by author, series and tag, and drag books into collections.
- **Adding books:** Drag in files or folders, choose File › Add Books (⌘O), or turn on a watched folder such as Downloads. EPUB, PDF, MOBI, AZW3 and CBZ comics. Identical files are recognised and skipped.
- **Details you can fix:** Edit title, authors, series, publisher, date, language, ISBN, description, tags, rating and cover on each book's catalogue card, or edit many books at once. Undo works for every edit.
- **Write details back into EPUBs:** Save your changes into the EPUB file itself. Shelfwright keeps the original until you choose Keep Changes or Restore Original.
- **Look up missing details:** Find details and covers on Open Library by ISBN, or by title and author, and compare them side by side before anything changes.
- **Search that understands fields:** Search every detail, or narrow it with author:, series:, tag:, format:, lang:, year:<1900, rating:, missing:cover and read:started. Save searches you use often.
- **A reader built for books:** Choose the typeface, size, margins and line spacing, four themes, and pages or scrolling. Contents, search, bookmarks, highlights and notes, and your place is remembered. PDFs and comics open in simple viewers.
- **Convert between formats:** Turn MOBI and AZW3 into EPUB, EPUB into PDF with an outline, EPUB into MOBI, and CBZ comics into PDF. Tidy EPUB fixes faults that strict readers reject. Covers, contents and details come along.
- **Send to your e-reader:** Connect an e-reader that shows up as a disk and allow access once. Shelfwright puts each book in the right folder, converted first if the reader needs another format.
- **Checks that keep it tidy:** Find possible duplicates by identical file, same ISBN, or same title and author, plus books missing covers or details. You can also import an existing ebook library database without changing it.

## Install

1. [Download Shelfwright](https://macloving.app/download/shelfwright) from macloving.app.
2. Open the disk image and drag Shelfwright to Applications.
3. Open it. Shelfwright checks macloving.app for updates and installs them when you agree.

The download is signed and notarized by Apple. It's free, with no Macloving account.

## Requirements

- macOS 26 or later
- A Mac with Apple silicon
- Books protected by DRM are recognised and listed, but can't be opened, converted or sent.

### Permissions

| Permission | Why |
| --- | --- |
| Files and folders you choose | Shelfwright can only reach books you drag in or pick in an open panel, plus the library and watched folders you choose. It remembers those choices so it can reach them next time. |
| E-reader disk | The first time you send books to a connected e-reader, you allow access to its disk once in an open panel. |

## Privacy

- **Network:** Shelfwright connects to the internet only to look up book details and covers on Open Library when you choose Look Up, and to check for updates. A lookup sends only the ISBN, or the title and author.
- **Your data:** Your library, covers and settings stay on your Mac. There is no account, no tracking and no analytics, and the reader never loads anything from the internet.

Read the full [privacy policy](https://macloving.app/privacy).

## Questions

### Does Shelfwright change my original files?

No. By default it works on copies kept in its library and leaves the files you add untouched. If you choose to keep books where they are, it only changes an EPUB when you ask it to write details into the file, and it keeps the original until you confirm.

### Which e-readers can I send books to?

E-readers that connect with a cable and appear as a disk on your Mac. Shelfwright recognises the common ones, picks the right folder and converts the book if the reader needs another format.

### Can it open books with DRM?

No. Protected books are recognised and kept in your library with a lock, but Shelfwright never opens, converts or unlocks them.

## Build from source

You need Xcode 27 or later.

```bash
git clone https://github.com/maclovingapp-org/Shelfwright.git
cd Shelfwright
open Shelfwright.xcodeproj
```

Pick the **Shelfwright** scheme, choose your own team under Signing & Capabilities, and press Run.

[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) explains how the code is laid out and tested.

## Help and contributing

- Found a bug or have an idea? [Open an issue](https://github.com/maclovingapp-org/Shelfwright/issues).
- Want to send a change? Read [CONTRIBUTING.md](CONTRIBUTING.md) first.
- Found a security problem? Please report it privately. [SECURITY.md](SECURITY.md) explains how.

## More free Mac apps from Macloving

- [ArchiveKit](https://macloving.app/apps/archivekit): A focused archive studio for the Mac.
- [DietPDF](https://macloving.app/apps/dietpdf): Make PDFs smaller without losing what matters.
- [Maestro PDF](https://github.com/maclovingapp-org/maestropdf): Read, edit and sign PDFs, all on your Mac.
- [Mountwell](https://github.com/maclovingapp-org/Mountwell): Put S3 buckets, SFTP servers and WebDAV shares in Finder's sidebar and work with them like a drive.

See [all apps](https://macloving.app/apps).

## License

Shelfwright is released under the [GPL-3.0 license](LICENSE). Third-party parts keep their own licenses.

The Macloving and Shelfwright names, logos and icons are not covered by that license. Please use your own if you publish a changed version.

© 2026 Macloving, a Space Cherries LLC product.
