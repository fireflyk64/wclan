// Where a place of a Borland overlay (VROOMM) program lies in its file.  After the MZ image comes an FBOV block: the
// overlays' code, and where the linker's segment table is in the image (8 bytes a segment: paragraph, size, flags,
// start).  A segment with flags 3 that begins with int 3Fh is an overlay's stub: its header says where the code is.
//   seg001:20E7   offset 20E7 of segment 1 of the image
//   ovr143:0A99   offset 0A99 of the code of overlay 143
export class Exe {
  constructor(bytes) {
    this.bytes = bytes;
    const v = this.view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    if (bytes.length < 28 || v.getUint16(0, true) !== 0x5A4D) throw new Error("not a DOS program");
    this.header = v.getUint16(8, true) * 16;
    // the image's end, as DOS computes it, and the block after it (on a paragraph)
    const pages = v.getUint16(4, true), last = v.getUint16(2, true);
    const end = pages * 512 - (last ? 512 - last : 0);
    this.fbov = -1;
    for (let at = end; at < Math.min(end + 16, bytes.length - 16); at++)
      if (v.getUint32(at, true) === 0x564F4246) { this.fbov = at; break; }
    if (this.fbov < 0) throw new Error("not an overlay program");
    const table = v.getUint32(this.fbov + 8, true), count = v.getUint32(this.fbov + 12, true);
    if (table + count * 8 > bytes.length) throw new Error("its segment table is outside the file");
    this.segments = [];
    for (let i = 0; i < count; i++)
      this.segments.push({ start: this.header + v.getUint16(table + 8 * i, true) * 16, flags: v.getUint16(table + 8 * i + 4, true) });
    // the image's relocations: words DOS adds the load segment to
    this.fixups = new Set();
    const n = v.getUint16(6, true), list = v.getUint16(0x18, true);
    for (let i = 0; i < n; i++)
      this.fixups.add(this.header + v.getUint16(list + 4 * i + 2, true) * 16 + v.getUint16(list + 4 * i, true));
  }
  overlay(n) {
    const s = this.segments[n], v = this.view;
    if (!s || s.flags !== 3 || v.getUint16(s.start, true) !== 0x3FCD) throw new Error(`segment ${n} is no overlay`);
    const code = this.fbov + 16 + v.getUint32(s.start + 4, true);
    const size = v.getUint16(s.start + 8, true), relocs = v.getUint16(s.start + 10, true);
    const fixups = new Set();   // (after the code: the offsets of the words the overlay manager fills in)
    for (let i = 0; i + 1 < relocs; i += 2) fixups.add(code + v.getUint16(code + size + i, true));
    return { code, size, fixups };
  }
  // The file offset of `length` bytes at an address, none of them touched by a relocation.
  locate(address, length) {
    const m = /^(seg|ovr)(\d+):([0-9A-F]{4})$/i.exec(address);
    if (!m) throw new Error(`${address}: no address`);
    const n = Number(m[2]), off = parseInt(m[3], 16);
    let at, fixups;
    if (m[1].toLowerCase() === "ovr") {
      const o = this.overlay(n);
      if (off + length > o.size) throw new Error(`${address}: outside its overlay`);
      at = o.code + off; fixups = o.fixups;
    } else {
      if (!this.segments[n]) throw new Error(`${address}: no such segment`);
      at = this.segments[n].start + off; fixups = this.fixups;
      if (at + length > this.fbov) throw new Error(`${address}: outside the image`);
    }
    for (let i = -1; i < length; i++) if (fixups.has(at + i)) throw new Error(`${address}: a relocation lies there`);
    return at;
  }
}
