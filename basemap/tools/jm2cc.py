#!/usr/bin/env python3
"""jm2cc.py - turn JourneyMap's top-down map images into a file the CC "strike" program can draw.

JourneyMap saves the map you explored as 512x512 region images (1 pixel = 1 block):
    <instance>/minecraft/journeymap/data/<sp|mp>/<world>/<dimension>/day/<rx>,<rz>.png

    python jm2cc.py <dimension folder> -o strike.img [--size 320] [--center X Z --radius R]

It stitches the "day" regions, crops to the area you ask for (or everything explored), shrinks it to at most
--size pixels on the long side, reduces it to 11 colours and writes a small text file (run-length encoded: a letter = colour, digits = repeat).
Put the file on the computer with:   wget <url> strike.img     (or pastebin / drag and drop)

Needs Pillow:  pip install pillow
"""
import argparse, os, re, sys
from PIL import Image

COLORS = 11          # the strike program keeps 5 palette slots for its own interface
REGION = 512


def load_regions(dim_dir, slice_name):
    folder = os.path.join(dim_dir, slice_name)
    if not os.path.isdir(folder):
        sys.exit(f"No '{slice_name}' folder in {dim_dir}. Folders found: {', '.join(sorted(os.listdir(dim_dir)))}")
    regions = {}
    for name in os.listdir(folder):
        m = re.fullmatch(r"(-?\d+),(-?\d+)\.png", name)
        if m:
            regions[(int(m.group(1)), int(m.group(2)))] = os.path.join(folder, name)
    if not regions:
        sys.exit(f"No region images in {folder}")
    return regions


def stitch(regions, center, radius):
    rxs = [r[0] for r in regions]; rzs = [r[1] for r in regions]
    if center:
        cx, cz = center
        x0, z0, x1, z1 = cx - radius, cz - radius, cx + radius, cz + radius
    else:
        x0, z0 = min(rxs) * REGION, min(rzs) * REGION
        x1, z1 = (max(rxs) + 1) * REGION, (max(rzs) + 1) * REGION
    canvas = Image.new("RGBA", (x1 - x0, z1 - z0), (0, 0, 0, 0))
    for (rx, rz), path in regions.items():
        bx, bz = rx * REGION, rz * REGION
        if bx + REGION <= x0 or bx >= x1 or bz + REGION <= z0 or bz >= z1:
            continue
        canvas.alpha_composite(Image.open(path).convert("RGBA"), (bx - x0, bz - z0))
    return canvas, x0, z0


def rle(row):
    out, i = [], 0
    while i < len(row):
        j = i
        while j + 1 < len(row) and row[j + 1] == row[i] and j - i < 998:
            j += 1
        n = j - i + 1
        out.append(chr(ord("a") + row[i]) + (str(n) if n > 1 else ""))
        i = j + 1
    return "".join(out)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("dimension_dir")
    ap.add_argument("-o", "--out", default="strike.img")
    ap.add_argument("--slice", default="day", help="day, night or topo (default day)")
    ap.add_argument("--size", type=int, default=320, help="longest side in pixels (default 320)")
    ap.add_argument("--center", nargs=2, type=int, metavar=("X", "Z"), help="crop around this block")
    ap.add_argument("--radius", type=int, default=512, help="half-width of the crop in blocks (default 512)")
    ap.add_argument("--preview", help="also save a PNG preview")
    a = ap.parse_args()

    regions = load_regions(a.dimension_dir, a.slice)
    canvas, x0, z0 = stitch(regions, a.center, a.radius)
    w, h = canvas.size
    bpp = max(1, -(-max(w, h) // a.size))             # blocks per output pixel
    ow, oh = -(-w // bpp), -(-h // bpp)
    # unexplored (transparent) stays black; box filter averages the blocks inside each output pixel
    rgb = Image.new("RGB", canvas.size, (0, 0, 0))
    rgb.paste(canvas, mask=canvas.split()[3])
    small = rgb.resize((ow, oh), Image.BOX)
    q = small.quantize(colors=COLORS, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
    pal = q.getpalette()[:COLORS * 3]
    pal += [0] * (COLORS * 3 - len(pal))
    px = list(q.get_flattened_data() if hasattr(q, "get_flattened_data") else q.getdata())

    with open(a.out, "w", newline="\n") as f:
        f.write(f"strikemap1 {ow} {oh} {x0} {z0} {bpp}\n")
        f.write(" ".join(f"{pal[i*3]:02x}{pal[i*3+1]:02x}{pal[i*3+2]:02x}" for i in range(COLORS)) + "\n")
        for y in range(oh):
            f.write(rle(px[y * ow:(y + 1) * ow]) + "\n")
    if a.preview:
        q.convert("RGB").resize((ow * 3, oh * 3), Image.NEAREST).save(a.preview)
    print(f"{a.out}: {ow}x{oh} px, 1 px = {bpp} block(s), top-left block {x0},{z0}, {os.path.getsize(a.out)} bytes, "
          f"{len(regions)} region file(s) read")


if __name__ == "__main__":
    main()
