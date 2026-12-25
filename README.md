# wclan

Two-player Wing Commander (1990, DOS) over IPX: the multiplayer goes into the DOS game itself, so it needs only a DOSBox
with IPX. It is meant for a pair of Miyoo Mini Plus handhelds, on RetroArch's netplay, and is not tied to them.

**Work in progress.** The two games find each other, fly, and exchange their positions every frame. The other player's
ship is not drawn or simulated yet: there is no co-op to play so far.

No part of the game is in this repository. A patcher in JavaScript makes the two-player build from the player's own
copy, GOG's Windows installer of Wing Commander, on the player's own machine:

- **In a browser:** serve `web/` (`python3 -m http.server -d web 8000`) and open it. It takes the Legacy Edition's or the
  35th Anniversary Edition's `setup_....exe` and gives a zip.
- **On the command line:** `bin/patch.mjs SETUP.EXE OUT.zip` (Node 20.12 or newer; installers need `innoextract`), or
  give it the game's folder.

## What is in the zip

| File | |
| --- | --- |
| `WCLAN.COM` | The multiplayer: finds the other player over IPX, stays in memory, runs `WCLAN.BIN`. |
| `WCLAN.BIN` | `WC.EXE` with the hooks written in: three bytes each, `CD 61 nn`. |
| `WC.EXE` | The game as it was, for one player. |
| `SPEED.BAT` | A speed test that flies by itself, to see whether a machine is fast enough. |

`WC.EXE` is an overlay program: most of its code is read from the file while it runs. The hooks are written into the
file, overlays included, so nothing has to be patched again in memory. `web/games.js` lists them; `web/exe.js` finds a
place in the file and refuses one that a relocation touches.

## The speed test on a Miyoo Mini

It needs one Miyoo and no network.

1. Put the zip in `Roms/DOS/` on the SD card.
2. In Onion, Apps > Package Manager > Expert: install **Microsoft - DOS (DOSBox-Pure 0.9.7)**. The DOSBox Pure of the
   ordinary list is 0.21, which ignores the test's speed settings: all its results come out the same.
3. In Apps > Expert, open DOSBox Pure and the zip. `SPEED.BAT` is chosen already: press **B** or **Start** (A does nothing).
4. Leave it alone. It flies four times, and then shows four SPEED lines.

Measured in DOSBox 0.74-3 over the first 300 frames of a mission, the game needs about 3000 cycles for 15 frames a
second in a quiet one (series 1, mission 0) and 5000 in a busy one (series 4, mission 0); 4000 and 6500 for 20.

## Building and testing

- `bin/build.sh` assembles `dos/wclan.asm` (NASM) to `web/wclan.com`, which is committed.
- `npm test` checks the patcher on made-up programs.
- `tests/duo.sh SETUP.EXE` flies two stock DOSBoxes over IPXNET and checks that each has the other's position.
- `bin/build-innoextract.sh DIR` builds the WebAssembly `innoextract` that `web/` carries (Emscripten).

## License

BSD 2-Clause (`LICENSE`). `web/innoextract.js` and `.wasm` are a build of
[innoextract](https://constexpr.org/innoextract/) 1.9 (zlib license) with Boost (Boost Software License), liblzma
(public domain), zlib and bzip2 (their own licenses). Wing Commander is Electronic Arts'; this project has nothing to do
with them or with GOG.
