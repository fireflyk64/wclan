// innoextract (WebAssembly) on the player's installer, in this worker: { blob } -> { files } or { error }.  The
// installer is read where it is, 4 MB at a time (the 35th Anniversary Edition's is 1.1 GB), and only the directory of
// the DOS game is unpacked.
import createInnoextract from "./innoextract.js";
import { GAMES } from "./games.js";

const WINDOW = 4 * 1048576;
function mount(FS, blob) {
  const node = FS.createFile(FS.lookupPath("/in").node, "setup.exe", {}, true, false);
  const reader = new FileReaderSync();
  let at = -1, win = null;
  node.usedBytes = blob.size;   // (its size, as the memory file system reports and seeks by it)
  node.stream_ops = {
    llseek: node.stream_ops.llseek,
    read(stream, buffer, offset, length, position) {
      let done = 0;
      while (done < length && position < blob.size) {
        if (!win || position < at || position >= at + win.length) {
          at = position - (position % WINDOW);
          win = new Uint8Array(reader.readAsArrayBuffer(blob.slice(at, at + WINDOW)));
        }
        const n = Math.min(length - done, at + win.length - position);
        buffer.set(win.subarray(position - at, position - at + n), offset + done);
        done += n; position += n;
      }
      return done;
    },
  };
}

async function innoextract(blob, args, print) {
  const errors = [];
  const M = await createInnoextract({ print, printErr: (line) => errors.push(line), locateFile: (p) => new URL(p, import.meta.url).href });
  M.FS.mkdir("/in"); M.FS.mkdir("/out");
  mount(M.FS, blob);
  if (M.callMain([...args, "--exclude-temp", "--language", "en-US", "/in/setup.exe"])) throw new Error(errors.pop() || "the installer could not be read");
  return M.FS;
}

self.onmessage = async ({ data: { blob } }) => {
  try {
    const paths = [];
    await innoextract(blob, ["--list", "--color=false", "--progress=false"], (line) => {
      if (/^\s*- "/.test(line)) for (const m of line.matchAll(/"([^"]+)"/g)) paths.push(m[1].replace(/\\/g, "/"));
    });
    // the folders with a program we know and its GAMEDAT; the nearest the top, the DOS release's before others
    const programs = new Set(GAMES.map((g) => g.program));
    const dirs = paths.filter((p) => programs.has(p.slice(p.lastIndexOf("/") + 1).toUpperCase()))
      .map((p) => p.slice(0, p.lastIndexOf("/") + 1))
      .filter((d) => paths.some((p) => p.toUpperCase().startsWith((d + "GAMEDAT/").toUpperCase())))
      .sort((a, b) => /^DOS\//i.test(b) - /^DOS\//i.test(a) || a.split("/").length - b.split("/").length);
    if (!dirs.length) throw new Error("no DOS Wing Commander in this installer");
    const include = dirs[0] ? ["--include", "/" + dirs[0].slice(0, -1)] : [];
    const FS = await innoextract(blob, ["--extract", "--quiet", ...include, "--output-dir", "/out"], () => {});
    const files = [];
    const walk = (dir, rel) => {
      for (const name of FS.readdir(dir)) {
        if (name === "." || name === "..") continue;
        if (FS.isDir(FS.stat(`${dir}/${name}`).mode)) walk(`${dir}/${name}`, `${rel}${name}/`);
        else files.push({ path: rel + name, data: FS.readFile(`${dir}/${name}`) });
      }
    };
    walk("/out", "");
    self.postMessage({ files }, files.map((f) => f.data.buffer));
  } catch (e) {
    self.postMessage({ error: (e && e.message) || String(e) });
  }
};
