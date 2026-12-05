"""Generate a compact GBK (CP936) -> Unicode BMP mapping table as a Dart const.

Layout: one uint16 per slot, index = (lead - 0x81) * 190 + trailIndex
        where trailIndex = trail - 0x40 for trail < 0x7F else trail - 0x41
        0 means "not a valid GBK two-byte code".

126 leads (0x81..0xFE) * 190 trails (0x40..0xFE minus 0x7F) = 23940 slots.
Every valid GBK code maps to exactly one BMP code unit, so uint16 suffices.
"""
import base64
import struct
import sys

vals = []
for lead in range(0x81, 0xFF):
    for trail in range(0x40, 0xFF):
        if trail == 0x7F:
            continue
        try:
            ch = bytes([lead, trail]).decode("gbk")
        except UnicodeDecodeError:
            vals.append(0)
            continue
        vals.append(ord(ch) if len(ch) == 1 and ord(ch) <= 0xFFFF else 0)

assert len(vals) == 23940, len(vals)
raw = struct.pack("<23940H", *vals)
b64 = base64.b64encode(raw).decode("ascii")

# sanity: 你=C4E3, 好=BAC3, 第=B5DA, 章=D5C2
def look(lead, trail):
    ti = trail - 0x40 if trail < 0x7F else trail - 0x41
    return vals[(lead - 0x81) * 190 + ti]

for lead, trail, expect in ((0xC4, 0xE3, "你"), (0xBA, 0xC3, "好"),
                            (0xB5, 0xDA, "第"), (0xD5, 0xC2, "章"),
                            (0xA1, 0xA1, "　")):
    got = chr(look(lead, trail))
    print(f"{lead:02X}{trail:02X} -> {got!r} expect {expect!r} "
          f"{'OK' if got == expect else 'MISMATCH'}", file=sys.stderr)

header = """// GENERATED FILE - DO NOT EDIT.
// GBK (CP936) -> Unicode table, packed as little-endian uint16 and base64 encoded.
// index = (lead - 0x81) * 190 + (trail - 0x40 if trail < 0x7F else trail - 0x41)
// A zero entry means the two-byte code is not valid GBK.
"""

lines = [header, "const String kGbkTableB64 =", ""]
CHUNK = 96
for i in range(0, len(b64), CHUNK):
    lines.append("    '" + b64[i:i + CHUNK] + "'")
lines[-1] += ";"
lines.append("")

out = "".join(line + "\n" for line in lines)
with open(sys.argv[1], "w", encoding="utf-8", newline="\n") as f:
    f.write(out)

print(f"wrote {sys.argv[1]}: {len(b64)} b64 chars, {len(out)/1024:.0f} KiB source",
      file=sys.stderr)
