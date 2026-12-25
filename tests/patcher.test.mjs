// The patcher on made-up programs: no game file is needed (tests/duo.sh takes a real one).
import assert from "node:assert/strict";
import { test } from "node:test";
import { Exe } from "../web/exe.js";
import { patchGame, patchProgram } from "../web/patcher.js";
import { zip } from "../web/zip.js";

// An overlay program: a 32-byte header with one relocation, a 64-byte image (segment 0: code; segment 1: the stub of an
// overlay; the segment table at image offset 48), the FBOV block, the overlay's 16 bytes and its one relocation.
function program() {
  const b = new Uint8Array(32 + 64 + 16 + 16 + 2), v = new DataView(b.buffer);
  v.setUint16(0, 0x5A4D, true); v.setUint16(2, 96, true); v.setUint16(4, 1, true); v.setUint16(6, 1, true);
  v.setUint16(8, 2, true); v.setUint16(0x18, 28, true); v.setUint16(28, 8, true);   // (relocation at 0000:0008)
  b.set([0x3D, 0xFF, 0xFF], 32 + 2);
  v.setUint16(32 + 16, 0x3FCD, true); v.setUint32(32 + 20, 0, true); v.setUint16(32 + 24, 16, true); v.setUint16(32 + 26, 2, true);
  v.setUint16(32 + 48 + 4, 1, true);
  v.setUint16(32 + 56, 1, true); v.setUint16(32 + 56 + 4, 3, true);
  v.setUint32(96, 0x564F4246, true); v.setUint32(104, 32 + 48, true); v.setUint32(108, 2, true);
  b.set([0x55, 0x8B, 0xEC], 112 + 4); v.setUint16(112 + 16, 10, true);
  return b;
}

test("hooks go into the image and into an overlay, and nowhere else", () => {
  const was = program();
  const now = patchProgram(was, [{ id: 1, at: "seg000:0002", was: "3dffff" }, { id: 2, at: "ovr001:0004", was: "558bec" }]);
  const changed = [...now.keys()].filter((i) => now[i] !== was[i]);
  assert.deepEqual(changed, [34, 35, 36, 116, 117, 118]);
  assert.deepEqual([...now.subarray(34, 37), ...now.subarray(116, 119)], [0xCD, 0x61, 1, 0xCD, 0x61, 2]);
});
test("other bytes than expected are left alone", () =>
  assert.throws(() => patchProgram(program(), [{ id: 1, at: "seg000:0003", was: "3dffff" }]), /not 3dffff/));
test("a place with a relocation is refused", () => {
  const exe = new Exe(program());
  for (const at of ["seg000:0006", "seg000:0009", "ovr001:0008", "ovr001:000B"]) assert.throws(() => exe.locate(at, 3), /relocation/);
  assert.throws(() => exe.locate("ovr001:000E", 3), /outside/);
  assert.throws(() => exe.locate("ovr000:0000", 3), /no overlay/);
});
test("a game that is not GOG's release is refused, and so is none", async () => {
  await assert.rejects(patchGame([{ path: "app/WC.EXE", data: program() }], new Uint8Array()), /another release/);
  await assert.rejects(patchGame([{ path: "README.TXT", data: new Uint8Array() }], new Uint8Array()), /No WC.EXE/);
});
test("the zip holds what was put in", () => {
  const z = zip([{ path: "A.TXT", data: new TextEncoder().encode("123456789") }]), v = new DataView(z.buffer);
  assert.equal(v.getUint32(14, true), 0xCBF43926);   // (CRC-32's check value)
  assert.equal(v.getUint32(z.length - 6, true), 30 + 5 + 9);
  assert.equal(v.getUint32(30 + 5 + 9 + 42, true), 0);
});
