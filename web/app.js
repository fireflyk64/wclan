import { patchGame } from "./patcher.js";
import { zip } from "./zip.js";

const input = document.getElementById("setup"), drop = document.getElementById("drop");
const status = document.getElementById("status"), save = document.getElementById("save");
const say = (text, bad) => { status.textContent = text; status.className = bad ? "bad" : ""; };

const unpack = (blob) => new Promise((resolve, reject) => {
  const w = new Worker(new URL("./unpack-worker.js", import.meta.url), { type: "module" });
  const end = (f, v) => { w.terminate(); f(v); };
  w.onmessage = ({ data }) => (data.error ? end(reject, new Error(data.error)) : end(resolve, data.files));
  w.onerror = (e) => end(reject, new Error(e.message || "the unpacker did not start"));
  w.postMessage({ blob });
});

async function patch(file) {
  input.disabled = true; save.hidden = true;
  if (save.href) URL.revokeObjectURL(save.href);
  try {
    say(`Unpacking ${file.name}...`);
    const files = await unpack(file);
    say("Patching...");
    const launcher = await fetch(new URL("./wclan.com", import.meta.url));
    if (!launcher.ok) throw new Error("wclan.com did not load");
    const game = await patchGame(files, new Uint8Array(await launcher.arrayBuffer()));
    save.href = URL.createObjectURL(new Blob([zip(game.files)], { type: "application/zip" }));
    save.hidden = false;
    say(`${game.title} is ready.`);
  } catch (e) {
    say(`Not patched: ${e.message}`, true);
  } finally {
    input.disabled = false; input.value = "";
  }
}

input.onchange = () => input.files[0] && patch(input.files[0]);
drop.ondragover = (e) => { e.preventDefault(); drop.classList.add("over"); };
drop.ondragleave = () => drop.classList.remove("over");
drop.ondrop = (e) => {
  e.preventDefault(); drop.classList.remove("over");
  if (!input.disabled && e.dataTransfer.files[0]) patch(e.dataTransfer.files[0]);
};
