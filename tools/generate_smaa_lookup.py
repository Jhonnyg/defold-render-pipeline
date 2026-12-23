"""Pack the upstream SMAA 1x tables into DRP's lossless Lua resource."""
import argparse
import re
import textwrap
import zlib
from pathlib import Path

OUTPUT = Path(__file__).resolve().parents[1] / "drp/features/aa/lookup.lua"


def read_table(path, size):
    values = bytes(int(v, 16) for v in re.findall(r"0x[0-9a-fA-F]{2}", path.read_text()))
    if len(values) != size:
        raise ValueError(f"{path} expected {size} bytes, got {len(values)}")
    return values


def pack(directory):
    area = read_table(directory / "AreaTex.h", 160 * 560 * 2)
    search = read_table(directory / "SearchTex.h", 64 * 16)
    # SMAA 1x uses only the first of seven 80-row subpixel slices.
    rgba = bytearray(160 * 80 * 4)
    for channel in (0, 1):
        rgba[channel::4] = area[channel:160 * 80 * 2:2]
    for y in range(16):
        start = y * 160 * 4 + 2
        rgba[start:start + 64 * 4:4] = search[y * 64:(y + 1) * 64]
    return rgba


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("textures", type=Path, help="Textures directory of iryoku/smaa at 71c806a")
    parser.add_argument("--check", action="store_true", help="compare decoded bytes across zlib versions")
    args = parser.parse_args()
    rgba = pack(args.textures)
    prefix, data = OUTPUT.read_text().split("local packed = [[\n")
    packed, suffix = data.split("\n]]")
    if args.check:
        if zlib.decompress(bytes.fromhex(packed)) != rgba:
            parser.error(f"{OUTPUT} has stale SMAA tables")
    else:
        packed = textwrap.fill(zlib.compress(rgba, 9).hex(), 112)
        OUTPUT.write_text(prefix + "local packed = [[\n" + packed + "\n]]" + suffix)


if __name__ == "__main__":
    main()
