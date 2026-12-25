// A zip of stored entries: [{ path, data }] -> its bytes.
const TABLE = Uint32Array.from({ length: 256 }, (_, n) => {
  for (let k = 0; k < 8; k++) n = n & 1 ? 0xEDB88320 ^ (n >>> 1) : n >>> 1;
  return n;
});
function crc32(data) {
  let c = 0xFFFFFFFF;
  for (let i = 0; i < data.length; i++) c = TABLE[(c ^ data[i]) & 0xFF] ^ (c >>> 8);
  return (c ^ 0xFFFFFFFF) >>> 0;
}
const DATE = (10 << 9) | (9 << 5) | 26;   // 26 September 1990: the same files make the same zip
export function zip(entries) {
  const parts = [], central = [];
  let offset = 0, directory = 0;
  for (const { path, data } of entries) {
    const name = new TextEncoder().encode(path);
    // (from "version needed" to "extra length": the same 26 bytes in both headers)
    const same = new DataView(new ArrayBuffer(26));
    same.setUint16(0, 20, true); same.setUint16(8, DATE, true);
    same.setUint32(10, crc32(data), true); same.setUint32(14, data.length, true); same.setUint32(18, data.length, true);
    same.setUint16(22, name.length, true);
    const common = new Uint8Array(same.buffer), at = new DataView(new ArrayBuffer(14));
    at.setUint32(10, offset, true);
    parts.push(Uint8Array.of(0x50, 0x4B, 3, 4), common, name, data);
    central.push(Uint8Array.of(0x50, 0x4B, 1, 2, 20, 0), common, new Uint8Array(at.buffer), name);
    offset += 30 + name.length + data.length; directory += 46 + name.length;
  }
  const end = new DataView(new ArrayBuffer(22));
  end.setUint32(0, 0x06054B50, true); end.setUint16(8, entries.length, true); end.setUint16(10, entries.length, true);
  end.setUint32(12, directory, true); end.setUint32(16, offset, true);
  const out = new Uint8Array(offset + directory + 22);
  let to = 0;
  for (const p of [...parts, ...central, new Uint8Array(end.buffer)]) { out.set(p, to); to += p.length; }
  return out;
}
