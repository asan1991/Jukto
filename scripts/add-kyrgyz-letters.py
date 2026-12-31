#!/usr/bin/env python3
"""Adds the Kyrgyz letter Ң ң to the bundled fonts (Manrope and JetBrains Mono come without it): Н with the tail of Ц.
Without it macOS and Windows take that one letter from another font. Run once per font file; needs `pip install fonttools`."""
import sys
from fontTools.pens.recordingPen import DecomposingRecordingPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTFont


def points(glyphs, name):
    pen = DecomposingRecordingPen(glyphs)
    glyphs[name].draw(pen)
    return [args[0] for op, args in pen.value if op in ("moveTo", "lineTo")]


for path in sys.argv[1:]:
    font = TTFont(path)
    cmap, glyphs = font.getBestCmap(), font.getGlyphSet()
    order = font.getGlyphOrder()
    for new, name, en, tse in ((0x4A3, "uni04A3", "н", "ц"), (0x4A2, "uni04A2", "Н", "Ц")):
        if new in cmap:
            continue
        n, c = points(glyphs, cmap[ord(en)]), points(glyphs, cmap[ord(tse)])
        stem = max(x for x, _ in n)
        # the tail of Ц: how far it sticks out of the stem, how thick and how deep it is
        low = min(y for _, y in c)
        out, inner = max(x for x, y in c if y == low), min(x for x, y in c if y == low)
        foot = min(y for x, y in c if x == out and y > 0)
        c_stem = max(x for x, y in c if y > foot * 2)
        right = stem + out - c_stem
        if glyphs[cmap[ord(en)]].width == glyphs[cmap[ord(tse)]].width:      # a monospaced font: stay inside the cell
            right = min(right, out)
        i = n.index((stem, 0))
        tail = [(stem, foot), (right, foot), (right, low), (right - (out - inner), low), (right - (out - inner), 0)]
        shape = n[:i] + tail + n[i + 1:]
        pen = TTGlyphPen(None)
        pen.moveTo(shape[0])
        for p in shape[1:]:
            pen.lineTo(p)
        pen.closePath()
        width, bearing = font["hmtx"][cmap[ord(tse)]][0] + right - out, font["hmtx"][cmap[ord(en)]][1]
        if glyphs[cmap[ord(en)]].width == glyphs[cmap[ord(tse)]].width:
            width = glyphs[cmap[ord(en)]].width
        order = order + [name]
        font.setGlyphOrder(order)
        font["glyf"].glyphs[name] = pen.glyph()
        font["glyf"].glyphOrder = order
        font["hmtx"][name] = (width, bearing)
        for table in font["cmap"].tables:
            if table.isUnicode():
                table.cmap[new] = name
        gdef = font["GDEF"].table.GlyphClassDef if "GDEF" in font and font["GDEF"].table.GlyphClassDef else None
        if gdef:
            gdef.classDefs[name] = 1
    font.save(path)
    print(path)
