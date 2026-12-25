// The player's own game in, the two-player game out.  Nothing of the game is in this repository, and nothing leaves
// the machine the patcher runs on.  No dependencies: the page (app.js) and the command line (bin/patch.mjs) use it.
import { GAMES, PATCHED, LAUNCHER } from "./games.js";
import { Exe } from "./exe.js";

// The speed test: a busy mission on both of DOSBox's CPU cores, at a speed that would do for playing (7000 cycles: about
// 20 frames a second if the machine keeps up) and at one no handheld reaches, which shows what it has.  Fixed speeds:
// DOSBox's "max" finds its way too slowly to be measured, and "auto" is 3000 for a game of 1990.
const RUNS = [["normal", 7000], ["normal", 30000], ["dynamic", 7000], ["dynamic", 30000]];
const SPEED = ["@ECHO OFF", "IF EXIST SPEED.TXT DEL SPEED.TXT", ...RUNS.flatMap(([core, cycles], i) => [
  "CLS", `ECHO Speed test ${i + 1} of ${RUNS.length}: hands off, it flies by itself.`,
  `CONFIG -set "cpu core=${core}" > NUL`, `CONFIG -set "cpu cycles=${cycles}" > NUL`,
  `ECHO ${i + 1}. ${core} core, ${cycles} cycles >> SPEED.TXT`, "WCLAN /S /T400 Origin l s4 m0 > NUL"]),
"CLS", "TYPE SPEED.TXT", "ECHO Done: note the four SPEED lines.", "PAUSE", ""].join("\r\n");

// DOSBox Pure's button layout (from 0.9.7 on; 0.21 does not read it): keys and not a joystick, since the game eases a
// turn in with the arrow keys and a D-pad as a stick is always hard over -- the user, as are the afterburner on the
// left trigger and the autopilot on Start.  A version byte, the count, then a button (libretro's numbers; 20 = an item
// of the wheel) and a key (DOSBox's KBD_KEYS; 225 = DOSBox Pure's menu and keyboard, 226 = its wheel of keys) each.
const PADMAP = Uint8Array.of(0, 22,
  4, 84, 5, 85, 6, 83, 7, 86, // the D-pad: the arrow keys
  8, 53, 9, 52, 1, 15, 0, 226, // A fire (space), X missile (Enter), Y target (T), B held: the wheel
  10, 64, 11, 65, 12, 50, 13, 35, // L slower, R faster, L2 afterburner (Tab), R2 navigation (N)
  3, 21, 2, 225, // Start autopilot (A), Select the menu with the keyboard
  20, 32, 20, 1, 20, 2, 20, 3, 20, 4, 20, 12, 20, 25, 20, 49); // the wheel: C, 1 2 3 4, W, G, Esc

const hex = (bytes) => [...bytes].map((b) => b.toString(16).padStart(2, "0")).join("");
const baseName = (path) => path.slice(path.lastIndexOf("/") + 1).toUpperCase();
const dirName = (path) => (path.includes("/") ? path.slice(0, path.lastIndexOf("/") + 1) : "");
export const sha256 = async (bytes) => hex(new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)));

export function patchProgram(bytes, hooks) {
  const exe = new Exe(bytes), out = bytes.slice();
  for (const h of hooks) {
    const at = exe.locate(h.at, 3), there = hex(bytes.subarray(at, at + 3));
    if (there !== h.was) throw new Error(`${h.at}: ${there} there, not ${h.was}`);
    out.set([0xCD, 0x61, h.id], at);
  }
  return out;
}

// files: [{ path, data: Uint8Array }] as unpacked -> the game's folder, patched: [{ path, data }], paths from the
// folder and upper case, as DOS has them.  The program itself stays as it was, for one player.
export async function patchGame(files, launcher) {
  let found = null, near = null;
  for (const f of files) {
    const game = GAMES.find((g) => g.program === baseName(f.path));
    if (!game) continue;
    if (await sha256(f.data) === game.sha256) { found = { game, dir: dirName(f.path), program: f }; break; }
    near = f.path;
  }
  if (!found) throw new Error(near ? `${near} is another release than GOG's: it cannot be patched.` : "No WC.EXE of Wing Commander in there.");
  const { game, dir, program } = found;
  const out = files.filter((f) => f.path.startsWith(dir) && wanted(f.path.slice(dir.length)))
    .map((f) => ({ path: f.path.slice(dir.length).toUpperCase(), data: f.data }))
    .map((f) => (/^[^/]+\.CFG$/.test(f.path) ? { ...f, data: onAdLib(f.data) } : f));
  if (!out.some((f) => f.path.startsWith("GAMEDAT/"))) throw new Error("WC.EXE is there, but not its GAMEDAT folder.");
  out.push({ path: PATCHED, data: patchProgram(program.data, game.hooks) }, { path: LAUNCHER, data: launcher },
    { path: "SPEED.BAT", data: new TextEncoder().encode(SPEED) }, { path: "PADMAP.DBP", data: PADMAP });
  return { title: game.title, files: out };
}

// The 35th Anniversary Edition's settings ask for a Roland MT-32 ("v r z"), silent without its ROMs: AdLib, as the
// Legacy Edition has it.
function onAdLib(data) {
  const text = new TextDecoder("latin1").decode(data);
  return /^v r z[\s\0]*$/.test(text) ? new TextEncoder().encode("v a904 z\r\n\0") : data;
}

// Of GOG's folder only what the game itself reads: its programs, settings and data.
function wanted(path) {
  const p = path.toUpperCase();
  return p.startsWith("GAMEDAT/") || /^[^/]+\.CFG$/.test(p) || p === "WC.EXE";
}
