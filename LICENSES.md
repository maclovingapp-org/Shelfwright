# Licences

## Bundled

| Component | Licence | Where |
|---|---|---|
| EB Garamond (Octavio Pardo, The EB Garamond Project Authors) | SIL Open Font License 1.1 | `Shelfwright/Resources/Fonts/EBGaramond-*.ttf`, licence `EBGaramond-OFL.txt` |
| Jost (Owen Earl, indestructible type*) | SIL Open Font License 1.1 | `Shelfwright/Resources/Fonts/Jost-*.ttf`, licence `Jost-OFL.txt` |
| MaclovingKit 1.0.0 | MIT, https://github.com/maclovingapp-org/macloving-kit | Swift package |
| Sparkle 2.10.1 (through MaclovingKit) | MIT | Swift package |

No other third-party code. The EPUB, MOBI, KF8, ZIP and SQLite-access code is Shelfwright's own,
written from the published format descriptions. No calibre (GPL) code is used.

## Test fixtures (not shipped)

`Packages/ShelfwrightCore/Tests/ShelfwrightCoreTests/Fixtures`: Project Gutenberg editions of *Alice's
Adventures in Wonderland* (Lewis Carroll), *The Yellow Wallpaper* (Charlotte Perkins Gilman) and *A Modest
Proposal* (Jonathan Swift), public domain in the United States, distributed under the Project Gutenberg
License. `lamplighter.epub` is a short story written for these tests, built by `script/make-fixture-epub.py`.
All other test books are generated.
