# Shelfwright's icon: four spines and one leaning, on a plain ledge, against a pale plaster wall.
# Original artwork. One geometry, three colourings (light, dark, tinted) for the Icon Composer file.
W = 1024

def svg(bg, wallshade, ledge, spines, lean, labelcol, name):
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{W}" viewBox="0 0 {W} {W}">']
    out.append(f'<rect width="{W}" height="{W}" fill="{bg}"/>')
    out.append(f'<rect x="0" y="752" width="{W}" height="{W - 752}" fill="{wallshade}"/>')
    out.append('<g transform="translate(-30 48)">')
    base = 690
    x = 214
    for (w, h, col, band, label) in spines:
        top = base - h
        out.append(f'<rect x="{x}" y="{top}" width="{w}" height="{h}" rx="7" fill="{col}"/>')
        for y in (top + 34, top + 50, base - 58, base - 42):
            out.append(f'<rect x="{x + 12}" y="{y}" width="{w - 24}" height="7" rx="3.5" fill="{band}"/>')
        if label:
            out.append(f'<rect x="{x + 18}" y="{top + 104}" width="{w - 36}" height="{int(h * 0.30)}" rx="5" fill="{labelcol}"/>')
        x += w + 14
    (w, h, col, band) = lean
    lx = x - 6
    top = base - h
    out.append(f'<g transform="rotate(16 {lx} {base})">')
    out.append(f'<rect x="{lx}" y="{top}" width="{w}" height="{h}" rx="7" fill="{col}"/>')
    for y in (top + 34, top + 50, base - 58, base - 42):
        out.append(f'<rect x="{lx + 12}" y="{y}" width="{w - 24}" height="7" rx="3.5" fill="{band}"/>')
    out.append('</g>')
    out.append(f'<rect x="150" y="{base}" width="{W - 240}" height="30" rx="6" fill="{ledge}"/>')
    out.append('</g>')
    out.append('</svg>')
    open(name, 'w').write('\n'.join(out))

light = [(104, 430, '#8E2B25', '#E2B866', False), (88, 488, '#2F5F5B', '#E2B866', False),
         (122, 392, '#C38B2C', '#7A4F12', True), (94, 452, '#26313F', '#E2B866', False)]
svg('#F1ECE2', '#E8E1D3', '#1F2428', light, (92, 410, '#E6DCC6', '#8E2B25'), '#F3E7CB', 'shelfwright-light.svg')
dark = [(104, 430, '#B4483E', '#F0CF85', False), (88, 488, '#3F7F78', '#F0CF85', False),
        (122, 392, '#D9A443', '#5E3C0B', True), (94, 452, '#5A6B84', '#F0CF85', False)]
svg('#1A1C1F', '#15171A', '#E9E2D4', dark, (92, 410, '#EDE4D0', '#B4483E'), '#F6EBD2', 'shelfwright-dark.svg')
tint = [(104, 430, '#5A5A5A', '#D0D0D0', False), (88, 488, '#3C3C3C', '#D0D0D0', False),
        (122, 392, '#8C8C8C', '#4A4A4A', True), (94, 452, '#2A2A2A', '#D0D0D0', False)]
svg('#F2F2F2', '#E6E6E6', '#202020', tint, (92, 410, '#DADADA', '#5A5A5A'), '#E8E8E8', 'shelfwright-tinted.svg')
