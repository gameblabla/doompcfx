# Doom PC-FX port

This is the source code for Doom PC-FX port. Game assets, disc images, music, all
generated folders and payloads, build output, emulator binaries, and tool
binaries are intentionally omitted.

## Requirements

- [gameblabla/pcfx_toolchain](https://github.com/gameblabla/pcfx_toolchain), which
  provides the whole cross toolchain: the V810 LLVM compiler
  ([v810-llvm-pcfx](https://github.com/gameblabla/v810-llvm-pcfx)),
  [libgamefx](https://github.com/gameblabla/libgamefx) and a newlib/libgcc sysroot
- A native C compiler, `make`, and Python 3 with Pillow and NumPy

The older GCC + libpcfx build is no longer supported.

## Toolchain setup

Clone the toolkit beside this repository (or point `PCFX_TOOLKIT_ROOT` at it):

```sh
git clone https://github.com/gameblabla/pcfx_toolchain.git ../pcfx_toolchain
cd ../pcfx_toolchain
git submodule update --init vendor/libgamefx vendor/v810-gcc
V810_LLVM_REF=439c4a46c9140be628c03a8a3b644ac6066e6256 \
    ./scripts/build-toolchain.sh --build --sysroot-build
cd -
```

`V810_LLVM_REF` selects the compiler revision this port was built and measured
with. `--sysroot-build` compiles v810-gcc once, only to obtain newlib and libgcc;
if you already have a v810-gcc install, use `--sysroot-from /path/to/it` instead.
Do not link the archives of a GNU v810 install directly with `ld.lld`: the link
succeeds and the game crashes. The toolkit's scripts convert them.

## Files you have to supply

| File | What it is |
|---|---|
| `doom1.wad` | The shareware Doom IWAD, v1.9 (`DOOM1WAD=/path/to/it`, default `../doom1.wad`) |
| `assets/gbadoom.wad` | [`GbaWadUtil/gbadoom.wad` from GBADoom](https://github.com/doomhack/GBADoom/tree/master/GbaWadUtil) (HUD digits) |
| `TRACK1.wav` | The CD's first audio track, played by audio CD players. Any short 44.1 kHz 16-bit stereo WAV, silence included |
| `3DOMusic/*.wav` | Optional soundtrack, 44.1 kHz 16-bit stereo, named `Song1.wav`, `Song3.wav`, `Song5.wav` to `Song15.wav`, `Song29.wav` (the 3DO Doom names) |

## Build

```sh
make DOOM1WAD=/path/to/doom1.wad
```

This produces `doom_pcfx.cue`, `doom_pcfx.bin` and the audio track files. The
Makefile's asset-generation rules create the omitted generated source and binary
payloads from the supplied files. Run `make clean` when changing `EXTRA=` flags.

The toolchain locations can be overridden one by one with `V810_LLVM`,
`V810_SYSROOT` and `LIBGAMEFX`.

After changing hot code or compiler flags, `make icache` retrains the
instruction-cache layout (`platform/icache.ld`). It needs the toolkit's headless
emulator and a PC-FX BIOS (`PCFX_BIOS_DIR`).

## Performance

Compared with the previous GCC 4.9 + libpcfx build, measured in the emulator on a
scripted walk-and-fire route over the same stretch of game time:

| Map | Before | After |
|---|---|---|
| E1M1 | 15.70 fps | 17.05 fps |
| E1M3 | 19.29 fps | 20.72 fps |
| E1M5 | 12.99 fps | 14.19 fps |
| E1M6 | 15.12 fps | 16.55 fps |

## Notes

I should note that this port was heavily AI-asssisted.

For context, a previous "human" made port was attempted here :

https://github.com/gameblabla/doom-pcfx

This attempt did not even boot ingame, it was quickly abandoned as i realized the difficulty of it.
As it turns out, even the initial C-based build only ran at 5 fps. Yikes.

I understand now why 3DO Doom was so difficult, the walls in particular destroy performance (they consume more than 30ms of CPU work), followed by the floors.