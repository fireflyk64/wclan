# wclan

Two-player Wing Commander (1990, DOS) over IPX: the multiplayer goes into the DOS game itself, so it needs only a DOSBox
with IPX. It is meant for a pair of Miyoo Mini Plus handhelds, on RetroArch's netplay, and is not tied to them.

**Co-op, first playable cut; not yet tried by two people.** The two games find each other and fly the same mission:

- The guest starts in the wingman's place. Each game shows the other player's ship where the wingman's was, flown by
  what comes over the network, its AI held.
- The host's game flies the mission's other ships. The guest's has the same ships, from the same mission: it is told
  where each is every frame, and runs no AI for them.
- Shots are told both ways and fired again by the game's own function, so each sees the other's bolts and missiles,
  and the enemy's.
- What hits a player's ship is decided by that player's game. What the guest hits of the host's ships is told to the
  host and happens there; a ship destroyed on the host is destroyed on the guest, with the kill to who made it.
- A player killed or ejected: their ship is destroyed in the other's game. A player who is not in the flight (the
  rooms, a scene, another mission): the wingman's AI has the ship, and each game is on its own.

- The game moves its ships by the frame: the machine that is ahead waits for the other, so both fly at one speed.
- There is no friendly fire between the two players.

Not tried yet: the autopilot (after it the guest should take the wingman's place again), a player's death, a mission
with no wingman's ship (then nothing is shared), a campaign from the barracks (the tests start a mission directly),
RetroArch's netplay over Wi-Fi.

Each lands, and ends the mission, for itself; the autopilot is each player's own key. Not shared: a target's damage
as the guest's display shows it, the comm, the mission's score.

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
| `PADMAP.DBP` | The Miyoo's buttons, for DOSBox Pure 0.9.7 or newer: the D-pad is the arrow keys, A fires, X missile, Y target, L / R speed, L2 afterburner, R2 navigation, Start autopilot, Select DOSBox Pure's menu and keyboard; B held is a wheel of keys (C and 1 to 4 for communications, W, G, Esc). |
| `SPEED.BAT` | A speed test that flies by itself, to see whether a machine is fast enough. |

`WC.EXE` is an overlay program: most of its code is read from the file while it runs. The hooks are written into the
file, overlays included, so nothing has to be patched again in memory. `web/games.js` lists them; `web/exe.js` finds a
place in the file and refuses one that a relocation touches.

## The speed test on a Miyoo Mini

It needs one Miyoo and no network.

1. Put the zip in `Roms/DOS/` on the SD card.
2. In Onion, Apps > Package Manager > Verified: install **Microsoft - DOS (DOSBox-Pure)**, which is 0.21. Not the 0.9.7 of
   the Expert tab: on the one Miyoo Mini Plus tried it ran at about one frame a second while loading, and froze.
3. Open the zip under Games. In the start menu, hold Menu and tap Select for RetroArch's menu, and under Options >
   Performance set **Emulated Performance** to **386DX, 33 MHz (7800 cps)**. Go back and choose Restart.
4. Choose `SPEED.BAT` with **B** or **Start** (A does nothing), and leave it alone. It flies four times, and then shows
   four SPEED lines.

DOSBox Pure 0.21 ignores the speeds the test asks for (the "cycles" of its labels) and keeps the one set in step 3. On a
PC that keeps up, 7800 gives 19.9 frames a second. Flights 1 and 2 use the normal CPU core, 3 and 4 the dynamic one.

To play at that speed, set Options > System > **CPU Core** to **Dynamic** and Restart: with the normal core the sound
broke up at 7800 on that Miyoo (4720 was clean), with the dynamic one it did not. **Y** fires, the D-pad steers.

Measured in DOSBox 0.74-3 over the first 300 frames of a mission, the game needs about 3000 cycles for 15 frames a
second in a quiet one (series 1, mission 0) and 5000 in a busy one (series 4, mission 0); 4000 and 6500 for 20.

## Building and testing

- `bin/build.sh` assembles `dos/wclan.asm` (NASM) to `web/wclan.com`, which is committed.
- `bin/build-core.sh DIR` builds DOSBox Pure 1.0-preview8, which has IPX over RetroArch's netplay, for the Miyoo Mini
  (Cortex-A7, Debian 10's GCC 8.3 and libraries). On a Miyoo Mini Plus it runs
  the speed test at 18.1, 22.1, 21.0 and 36.0 frames a second, the third (dynamic core, 7000 cycles) with clean sound.
  Two copies of it under qemu-arm, joined through the libretro packet interface, passed the checks of `tests/duo.sh`,
  also with 40 ms of delay. Not tried yet: RetroArch's own netplay, and Wi-Fi.
- `npm test` checks the patcher on made-up programs.
- `tests/duo.sh SETUP.EXE` flies two stock DOSBoxes over IPXNET: seats, the other's ship in place, the host's ships
  placed on the guest, nothing lost. Nobody presses a key in it, so no shot is fired: the fights were tried with two
  DOSBox Pure cores joined by a small libretro frontend that presses buttons (`WCLAN /K200`: the guest's hits
  destroyed four fighters on the host, and the four were destroyed on the guest). That frontend is not in here yet.
- `bin/build-innoextract.sh DIR` builds the WebAssembly `innoextract` that `web/` carries (Emscripten).

## License

BSD 2-Clause (`LICENSE`). `web/innoextract.js` and `.wasm` are a build of
[innoextract](https://constexpr.org/innoextract/) 1.9 (zlib license) with Boost (Boost Software License), liblzma
(public domain), zlib and bzip2 (their own licenses). Wing Commander is Electronic Arts'; this project has nothing to do
with them or with GOG.
