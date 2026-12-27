#!/usr/bin/env python3
"""gen_pcfx_sky.py — build the PC-FX RAINBOW sky asset from a Doom sky texture.

Decodes the SKY1 patch (256x128) to RGB via PLAYPAL, mirrors it (Doom samples
the sky at viewangle + xtoviewangle[x], which FALLS from left to right), tiles it
over the 192 view lines and encodes it to a HuC6271 RAINBOW YUV/DCT stream with
the trellis encoder in tools/rainbow_trellis.c, at the best quality that fits.
The view is lines 8..199 of the screen (doomdef.h: OVERSCAN), so the stream has 12 strips
and starts 8 rasters late.
Emits a CD asset plus a C header with its size and transfer parameters. At runtime
the stream is DMA'd into KRAM page 1 and shown behind the KING framebuffer wherever
the renderer leaves transparent (index-0) pixels.

The texture is 256 wide and wraps, so the chip's endless scroll pans it seamlessly.

Usage: gen_pcfx_sky.py <wad> <out.h> [--patch SKY1]
"""
import sys, struct, re, argparse, ctypes, math, os, shutil, subprocess, tempfile
from pathlib import Path

import numpy as np

import gen_pcfx_rainbow_bg as rb
from gen_pcfx_sfx import BANK_END_WORD, CD_SECTOR_BYTES

HERE = Path(__file__).resolve().parent
VIEWTOP = 8             # doomdef.h: first screen line of the view
STRIPS = 12             # 192 view lines / 16


def load_encoder(tmp):
    """Compile rainbow_trellis.c with the chip's tables and load it."""
    with open(os.path.join(tmp, 'rainbow_tables.h'), 'w') as f:
        for name in ('HUFF_DC_Y', 'HUFF_DC_UV', 'HUFF_AC_Y', 'HUFF_AC_UV'):
            f.write(f'static const int {name}[256][2] = {{')
            f.write(','.join(f'[{i}]={{{c},{n}}}' for i, (c, n) in getattr(rb, name).items()))
            f.write('};\n')
        f.write('static const int zig[64] = {%s};\n' % ','.join(map(str, rb.ZIGZAG)))
        # The chip's IDCT has 4x gain, hence a quarter of the orthonormal one.
        f.write('static const float basis[8][8] = {%s};\n' % ','.join(
            '{%s}' % ','.join(repr(math.cos((2 * k + 1) * j * math.pi / 16) / 4 if j
                                   else math.sqrt(2) / 8) for k in range(8))
            for j in range(8)))
    cc = os.environ.get('HOSTCC') or shutil.which('cc') or shutil.which('gcc')
    if not cc:
        sys.exit('SKY: no host C compiler for tools/rainbow_trellis.c (set HOSTCC)')
    so = os.path.join(tmp, 'rainbow_trellis.so')
    subprocess.run([cc, '-O2', '-shared', '-fPIC', '-I' + tmp,
                    str(HERE / 'rainbow_trellis.c'), '-o', so, '-lm'], check=True)
    fn = ctypes.CDLL(so).rainbow_encode
    fn.argtypes = [ctypes.c_char_p, ctypes.c_int, ctypes.c_float,
                   ctypes.c_int, ctypes.c_int, ctypes.c_char_p]
    return fn


def encode_best(rgb, budget, max_strip):
    """Finest stream of an RGB picture within the byte limits: (strength, stream)."""
    strips = rgb.shape[0] // 16
    yuv = rb.pcfx_yuv(rgb)
    half = yuv[:, :, 1:].reshape(strips * 8, 2, 128, 2, 2).astype(int).sum(axis=(1, 3)) + 2 >> 2
    planes = (yuv[:, :, 0].tobytes()
              + half.astype(np.uint8).transpose(2, 0, 1).tobytes())
    out = ctypes.create_string_buffer(budget + 8192)
    with tempfile.TemporaryDirectory() as tmp:
        encode = load_encoder(tmp)
        for step in range(16, 1200):            # strength in 1/40ths, finest first
            n = encode(planes, strips, step / 40, budget, max_strip, out)
            if n:
                return step / 40, out.raw[:n]
    sys.exit(f'SKY: no quality fits {budget} bytes, {max_strip} bytes a strip')


def strip_spans(stream):
    """Stored bytes of each strip (header + payload + guard)."""
    spans, pos = [], 0
    while pos < len(stream):
        assert stream[pos:pos + 2] == (b'\xff\xf8' if pos else b'\xff\xff')
        spans.append(4 + int.from_bytes(stream[pos + 2:pos + 4], 'big') + 6)
        pos += spans[-1]
    assert pos == len(stream) and len(spans) == STRIPS
    return spans


def wad_lump(path, name):
    d = open(path, 'rb').read()
    _, n, off = struct.unpack('<4sII', d[:12])
    for i in range(n):
        e = d[off + i * 16:off + i * 16 + 16]
        fp, sz = struct.unpack('<II', e[:8])
        nm = e[8:16].split(b'\0')[0].decode('latin1')
        if nm == name:
            return d[fp:fp + sz]
    return None


def decode_patch(data):
    w, h, lo, to = struct.unpack('<HHhh', data[:8])
    colofs = struct.unpack('<%dI' % w, data[8:8 + 4 * w])
    img = bytearray([0]) * (w * h)
    for x in range(w):
        o = colofs[x]
        while data[o] != 0xff:
            top = data[o]; ln = data[o + 1]
            src = o + 3
            for y in range(ln):
                yy = top + y
                if 0 <= yy < h:
                    img[yy * w + x] = data[src + y]
            o = src + ln + 1
    return w, h, bytes(img)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('wad')
    ap.add_argument('out_h')
    ap.add_argument('--patch', default='SKY1')
    ap.add_argument('--max-bytes', type=int, default=16384,
                    help='stream limit; 16384 = one hardware-proven KING DMA arm')
    ap.add_argument('--max-strip-bytes', type=int, default=2048,
                    help='most the HuC6271 takes in during a strip of 16 rasters')
    ap.add_argument('--sfx-header', type=Path,
                    help='generated SFX header (default: pcfx_sfx.h beside out.h)')
    a = ap.parse_args()
    sfx_header = a.sfx_header or Path(a.out_h).with_name('pcfx_sfx.h')
    try:
        defs = sfx_header.read_text()
    except OSError as exc:
        sys.exit(f'SKY: generate the SFX bank/header first: {exc}')
    match = re.search(r'^#define\s+PCFX_SFX_KRAM_BASE_WORD\s+(0x[0-9A-Fa-f]+|[0-9]+)u?\s*$',
                      defs, re.MULTILINE)
    if not match:
        sys.exit(f'SKY: PCFX_SFX_KRAM_BASE_WORD missing from {sfx_header}')
    base_word = int(match.group(1), 0)
    if not 0 < base_word <= BANK_END_WORD or base_word % (CD_SECTOR_BYTES // 2):
        sys.exit(f'SKY: invalid sector-aligned ADPCM base 0x{base_word:X}')
    budget = min(base_word * 2, a.max_bytes)

    from PIL import Image

    patch = wad_lump(a.wad, a.patch)
    if not patch:
        sys.exit(f'{a.patch} not found in {a.wad}')
    pal = wad_lump(a.wad, 'PLAYPAL')[:768]
    w, h, idx = decode_patch(patch)

    im = Image.frombytes('P', (w, h), idx)
    im.putpalette(pal)
    im = im.convert('RGB')
    rgb = np.asarray(im.resize((256, 128), Image.NEAREST))[:, ::-1]
    # Doom tiles the sky vertically too, below the horizon.
    rgb = np.tile(rgb, (2, 1, 1))[VIEWTOP:VIEWTOP + STRIPS * 16]
    strength, stream = encode_best(rgb, budget, a.max_strip_bytes)
    spans = strip_spans(stream)

    # The RAINBOW stream is NOT linked into the program — it is embedded on the CD
    # and DMA'd into KRAM at runtime (the HuC6271 only decodes CD-DMA'd KRAM data).
    # Emit the raw stream next to the header for the CD `append`, and a header with
    # just the sizes/params the loader needs.
    out_bin = os.path.splitext(a.out_h)[0] + '.bin'
    with open(out_bin, 'wb') as f:
        f.write(stream)

    with open(a.out_h, 'w') as f:
        f.write('/* Generated by tools/gen_pcfx_sky.py — do not edit. */\n')
        f.write('#ifndef PCFX_SKY_H\n#define PCFX_SKY_H\n\n')
        f.write(f'#define PCFX_SKY_BYTES {len(stream)}u\n')
        # No u suffix on these two: pcfx_timer_irq.S uses them.
        f.write(f'#define PCFX_SKY_TRANSFER_START {rb.TRANSFER_START + VIEWTOP}\n')
        f.write(f'#define PCFX_SKY_BLOCK_COUNT {STRIPS}\n')
        f.write('#endif\n')
    print(f'SKY: stream {len(stream)} bytes -> {out_bin} (CD-embedded) + {a.out_h}')

    print(f'SKY: {a.patch} {w}x{h}, strength {strength}, {len(stream)}/{budget} bytes, '
          f'largest strip {max(spans)}/{a.max_strip_bytes} bytes')


if __name__ == '__main__':
    main()
