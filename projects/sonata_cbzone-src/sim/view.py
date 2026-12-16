# view.py BUFFER OUT.png [FB.hex]: the simulated LCD picture from fb.hex (or FB.hex: a shot) and palette.hex (a viewing
# aid, not part of any build)
import sys, zlib, struct
words = [l.strip() for l in open(sys.argv[3] if len(sys.argv) > 3 else 'fb.hex') if l.strip() and not l.startswith('//')]
pal = [int(l, 16) for l in open('palette.hex') if l.strip()]
buf = int(sys.argv[1]); rows = []
for y in range(128):
    row = bytearray([0])
    for x in range(160):
        i = y * 160 + x
        n = (int(words[buf * 2048 + (i >> 4)], 16) >> ((i & 15) * 4)) & 15
        p = pal[n]
        r, g, b = (p >> 11) << 3, ((p >> 5) & 63) << 2, (p & 31) << 3
        for _ in range(4): row += bytes([r, g, b])
    for _ in range(4): rows.append(bytes(row))
raw = b''.join(rows)
def chunk(t, d): return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 640, 512, 8, 2, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b'')
open(sys.argv[2], 'wb').write(png)
