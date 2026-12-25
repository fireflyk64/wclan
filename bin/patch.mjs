#!/usr/bin/env node
// The patcher without a browser:  bin/patch.mjs SETUP.EXE|GAME_FOLDER OUT.zip|OUT_FOLDER
// (an installer is unpacked with the innoextract program)
import { execFileSync } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { patchGame } from "../web/patcher.js";
import { zip } from "../web/zip.js";

const [, , from, to] = process.argv;
if (!from || !to) { console.error("patch.mjs SETUP.EXE|GAME_FOLDER OUT.zip|OUT_FOLDER"); process.exit(2); }
const read = (dir) => readdirSync(dir, { recursive: true, withFileTypes: true }).filter((e) => e.isFile())
  .map((e) => join(e.parentPath, e.name)).map((p) => ({ path: p.slice(dir.length + 1).replace(/\\/g, "/"), data: new Uint8Array(readFileSync(p)) }));
let temporary = null;
try {
  let folder = from.replace(/[\\/]+$/, "");
  if (statSync(from).isFile()) {
    folder = temporary = mkdtempSync(join(tmpdir(), "wclan-"));
    execFileSync("innoextract", ["--silent", "--exclude-temp", "--language", "en-US", "--output-dir", folder, from], { stdio: "inherit" });
  }
  const game = await patchGame(read(folder), new Uint8Array(readFileSync(new URL("../web/wclan.com", import.meta.url))));
  if (/\.zip$/i.test(to)) writeFileSync(to, zip(game.files));
  else for (const f of game.files) { mkdirSync(dirname(join(to, f.path)), { recursive: true }); writeFileSync(join(to, f.path), f.data); }
  console.log(`${game.title}: ${game.files.length} files in ${to}`);
} catch (e) {
  console.error(e.message); process.exitCode = 1;
} finally {
  if (temporary) rmSync(temporary, { recursive: true });
}
