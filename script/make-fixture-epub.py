#!/usr/bin/env python3
"""Builds the test fixture lamplighter.epub: a short original story written for Shelfwright's tests
(no third-party text), with a cover, an EPUB 3 nav and an NCX. Run from anywhere:

    python3 script/make-fixture-epub.py

The cover is drawn here as a BMP and turned into JPEG with sips (macOS)."""
import os, struct, subprocess, tempfile, zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "Packages/ShelfwrightCore/Tests/ShelfwrightCoreTests/Fixtures/lamplighter.epub")

TITLE = "The Lamplighter's Almanac"
AUTHOR = "Marian Holt"
UID = "urn:uuid:5b0d6a52-3c1e-4a8e-9a57-2f6a1f0c7e11"

CHAPTERS = [
    ("The Lamp on Quarry Street", [
        "Every evening at a quarter to six, Tobias Wren took his ladder from the shed behind the chandler's shop and walked the length of Quarry Street, lighting the lamps one by one.",
        "He had done it for thirty-one years. He knew which lamp stuck, which one hissed, and which one the swifts liked to sit on in June. He wrote all of it down in a small brown almanac that he kept in his coat.",
        "The town council had voted that spring to replace the gas lamps with electric ones. Tobias read the notice twice, folded it into the almanac and said nothing to anyone.",
    ]),
    ("The Almanac", [
        "The almanac was not a diary. It was a record of weather, wicks and small events: the night the baker's cat climbed lamp nine, the frost that cracked the glass on lamp fourteen, the first snow of each winter.",
        "Children on the street believed it could predict the future. Tobias never told them otherwise. When they asked whether it would rain on the fair, he turned a few pages, frowned, and gave an answer. He was right more often than the newspaper.",
        "His niece Ada, who kept the books at the chandler's, said the almanac was the only accurate ledger in town.",
    ]),
    ("The Last Round", [
        "On the final evening before the electricians came, half the street walked behind him. Nobody had planned it. People simply came out of their doors as he passed and fell in behind the ladder.",
        "At the last lamp he stopped, struck the match, and waited for the mantle to catch. Then he opened the almanac, wrote the date and one line: Twenty-two lamps lit, fair and calm, many company.",
        "He gave the almanac to Ada the next morning. She keeps it on the shelf above the till, and on the first snow of every winter she still writes down the date.",
    ]),
    ("A Note on This Edition", [
        "This story was written for Shelfwright's test suite. It is not taken from any other work, and it may be copied freely.",
    ]),
]

def bmp(width, height, pixel):
    row_pad = (4 - (width * 3) % 4) % 4
    rows = []
    for y in range(height - 1, -1, -1):
        row = bytearray()
        for x in range(width):
            r, g, b = pixel(x, y)
            row += bytes((b, g, r))
        rows.append(bytes(row) + b"\0" * row_pad)
    data = b"".join(rows)
    header = b"BM" + struct.pack("<IHHI", 54 + len(data), 0, 0, 54)
    info = struct.pack("<IiiHHIIiiII", 40, width, height, 1, 24, 0, len(data), 2835, 2835, 0, 0)
    return header + info + data

def cover_jpeg():
    w, h = 400, 600
    def pixel(x, y):
        if 250 <= y < 330: return (232, 196, 104)          # the lamp-light band
        if abs(x - 200) < 6 and 330 <= y < 520: return (40, 40, 48)  # the lamp post
        return (28, 44, 72)
    with tempfile.TemporaryDirectory() as tmp:
        src, dst = os.path.join(tmp, "cover.bmp"), os.path.join(tmp, "cover.jpg")
        open(src, "wb").write(bmp(w, h, pixel))
        subprocess.run(["sips", "-s", "format", "jpeg", src, "--out", dst], check=True, capture_output=True)
        return open(dst, "rb").read()

def esc(s):
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("'", "&#8217;")

def chapter(i, title, paras):
    body = "\n".join(f"    <p>{esc(p)}</p>" for p in paras)
    return f"""<?xml version="1.0" encoding="utf-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="en" lang="en">
<head><title>{esc(title)}</title><link rel="stylesheet" type="text/css" href="style.css"/></head>
<body>
  <section epub:type="chapter" id="ch{i}">
    <h2 id="ch{i}-title">{esc(title)}</h2>
{body}
  </section>
</body>
</html>
"""

def main():
    files = {}
    files["META-INF/container.xml"] = """<?xml version="1.0" encoding="utf-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>
"""
    files["OEBPS/style.css"] = "body { font-family: serif; margin: 1em; } h1, h2 { text-align: center; } p { text-indent: 1.2em; }\n"
    files["OEBPS/title.xhtml"] = f"""<?xml version="1.0" encoding="utf-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xml:lang="en" lang="en">
<head><title>{esc(TITLE)}</title><link rel="stylesheet" type="text/css" href="style.css"/></head>
<body>
  <div id="cover"><img src="images/cover.jpg" alt="Cover"/></div>
  <h1>{esc(TITLE)}</h1>
  <p>by {esc(AUTHOR)}</p>
</body>
</html>
"""
    manifest = ['    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>',
                '    <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>',
                '    <item id="css" href="style.css" media-type="text/css"/>',
                '    <item id="cover-image" href="images/cover.jpg" media-type="image/jpeg" properties="cover-image"/>',
                '    <item id="title" href="title.xhtml" media-type="application/xhtml+xml"/>']
    spine = ['    <itemref idref="title"/>']
    nav, ncx = [], []
    for i, (title, paras) in enumerate(CHAPTERS, 1):
        name = f"chapter{i}.xhtml"
        files["OEBPS/" + name] = chapter(i, title, paras)
        manifest.append(f'    <item id="ch{i}" href="{name}" media-type="application/xhtml+xml"/>')
        spine.append(f'    <itemref idref="ch{i}"/>')
        nav.append(f'      <li><a href="{name}#ch{i}-title">{esc(title)}</a></li>')
        ncx.append(f'    <navPoint id="np{i}" playOrder="{i}"><navLabel><text>{esc(title)}</text></navLabel><content src="{name}#ch{i}-title"/></navPoint>')
    files["OEBPS/nav.xhtml"] = f"""<?xml version="1.0" encoding="utf-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="en" lang="en">
<head><title>Contents</title></head>
<body>
  <nav epub:type="toc" id="toc">
    <h1>Contents</h1>
    <ol>
{chr(10).join(nav)}
    </ol>
  </nav>
</body>
</html>
"""
    files["OEBPS/toc.ncx"] = f"""<?xml version="1.0" encoding="utf-8"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
  <head><meta name="dtb:uid" content="{UID}"/></head>
  <docTitle><text>{esc(TITLE)}</text></docTitle>
  <navMap>
{chr(10).join(ncx)}
  </navMap>
</ncx>
"""
    files["OEBPS/content.opf"] = f"""<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bookid" xml:lang="en">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:identifier id="bookid">{UID}</dc:identifier>
    <dc:title>{esc(TITLE)}</dc:title>
    <dc:creator id="author">{esc(AUTHOR)}</dc:creator>
    <dc:language>en</dc:language>
    <dc:publisher>Shelfwright test fixtures</dc:publisher>
    <dc:rights>Written for Shelfwright's tests; may be copied freely.</dc:rights>
    <meta property="dcterms:modified">2026-12-23T00:00:00Z</meta>
    <meta name="cover" content="cover-image"/>
  </metadata>
  <manifest>
{chr(10).join(manifest)}
  </manifest>
  <spine toc="ncx">
{chr(10).join(spine)}
  </spine>
</package>
"""
    cover = cover_jpeg()
    fixed = (2026, 1, 1, 0, 0, 0)
    with zipfile.ZipFile(OUT, "w") as z:
        z.writestr(zipfile.ZipInfo("mimetype", fixed), "application/epub+zip", compress_type=zipfile.ZIP_STORED)
        for path in sorted(files):
            z.writestr(zipfile.ZipInfo(path, fixed), files[path].encode("utf-8"), compress_type=zipfile.ZIP_DEFLATED)
        z.writestr(zipfile.ZipInfo("OEBPS/images/cover.jpg", fixed), cover, compress_type=zipfile.ZIP_STORED)
    print(OUT)

if __name__ == "__main__":
    main()
