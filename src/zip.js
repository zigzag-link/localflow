'use strict';
// A ZIP of files streamed as they are read. Photos and videos are already compressed, so entries are
// stored without compression. That makes the exact size of the whole ZIP known before the first byte
// (the phone shows a real progress bar), and each file's checksum is read just before the file itself
// is sent, so no entry needs a trailing "data descriptor", which Apple's unzip does not handle for
// stored entries. Past 4 GB, or 65535 files, the ZIP64 fields are used.
const fs = require('fs');
const { crc32 } = require('zlib');

const MAX32 = 0xffffffff;
const MADE_BY = (3 << 8) | 45; // Unix, so the file mode below is used; ZIP spec 4.5
const MODE = (0o100644 << 16) >>> 0; // a regular file, rw-r--r--
const CHUNK = 1 << 20;

function dosTime(ms) {
  const d = new Date(ms);
  const y = Math.min(Math.max(d.getFullYear(), 1980), 2107);
  return {
    time: (d.getHours() << 11) | (d.getMinutes() << 5) | (d.getSeconds() >> 1),
    date: ((y - 1980) << 9) | ((d.getMonth() + 1) << 5) | d.getDate(),
  };
}

// files: [{ name, path, size, mtimeMs }] -> the layout, and the exact size of the ZIP
function planZip(files) {
  let offset = 0;
  const entries = files.map((f) => {
    const e = { ...f, nameBuf: Buffer.from(f.name, 'utf8'), offset, big: f.size >= MAX32, ...dosTime(f.mtimeMs) };
    e.version = e.big || offset >= MAX32 ? 45 : 20;
    offset += 30 + e.nameBuf.length + (e.big ? 20 : 0) + f.size;
    return e;
  });
  const cdStart = offset;
  const cdSize = entries.reduce((a, e) => a + 46 + e.nameBuf.length + centralExtra(e), 0);
  const zip64 = entries.length >= 0xffff || cdStart >= MAX32 || cdSize >= MAX32;
  return { entries, cdStart, cdSize, zip64, size: cdStart + cdSize + (zip64 ? 56 + 20 : 0) + 22 };
}

function centralExtra(e) {
  const n = (e.big ? 16 : 0) + (e.offset >= MAX32 ? 8 : 0);
  return n ? 4 + n : 0;
}

function localHeader(e) {
  const b = Buffer.alloc(30 + e.nameBuf.length + (e.big ? 20 : 0));
  b.writeUInt32LE(0x04034b50, 0);
  b.writeUInt16LE(e.version, 4);
  b.writeUInt16LE(0x0800, 6); // the name is UTF-8
  b.writeUInt16LE(0, 8); // stored
  b.writeUInt16LE(e.time, 10);
  b.writeUInt16LE(e.date, 12);
  b.writeUInt32LE(e.crc, 14);
  b.writeUInt32LE(e.big ? MAX32 : e.size, 18);
  b.writeUInt32LE(e.big ? MAX32 : e.size, 22);
  b.writeUInt16LE(e.nameBuf.length, 26);
  b.writeUInt16LE(e.big ? 20 : 0, 28);
  e.nameBuf.copy(b, 30);
  if (e.big) {
    const x = 30 + e.nameBuf.length;
    b.writeUInt16LE(0x0001, x);
    b.writeUInt16LE(16, x + 2);
    b.writeBigUInt64LE(BigInt(e.size), x + 4);
    b.writeBigUInt64LE(BigInt(e.size), x + 12);
  }
  return b;
}

function centralHeader(e) {
  const extra = centralExtra(e);
  const farOffset = e.offset >= MAX32;
  const b = Buffer.alloc(46 + e.nameBuf.length + extra);
  b.writeUInt32LE(0x02014b50, 0);
  b.writeUInt16LE(MADE_BY, 4);
  b.writeUInt16LE(e.version, 6);
  b.writeUInt16LE(0x0800, 8);
  b.writeUInt16LE(0, 10);
  b.writeUInt16LE(e.time, 12);
  b.writeUInt16LE(e.date, 14);
  b.writeUInt32LE(e.crc, 16);
  b.writeUInt32LE(e.big ? MAX32 : e.size, 20);
  b.writeUInt32LE(e.big ? MAX32 : e.size, 24);
  b.writeUInt16LE(e.nameBuf.length, 28);
  b.writeUInt16LE(extra, 30);
  // comment length, disk number and internal attributes stay 0
  b.writeUInt32LE(MODE, 38);
  b.writeUInt32LE(farOffset ? MAX32 : e.offset, 42);
  e.nameBuf.copy(b, 46);
  if (extra) {
    let x = 46 + e.nameBuf.length;
    b.writeUInt16LE(0x0001, x);
    b.writeUInt16LE(extra - 4, x + 2);
    x += 4;
    if (e.big) { b.writeBigUInt64LE(BigInt(e.size), x); b.writeBigUInt64LE(BigInt(e.size), x + 8); x += 16; }
    if (farOffset) b.writeBigUInt64LE(BigInt(e.offset), x);
  }
  return b;
}

function endRecords({ entries, cdStart, cdSize, zip64 }) {
  const n = entries.length;
  const parts = [];
  if (zip64) {
    const z = Buffer.alloc(56);
    z.writeUInt32LE(0x06064b50, 0);
    z.writeBigUInt64LE(44n, 4); // size of the rest of this record
    z.writeUInt16LE(MADE_BY, 12);
    z.writeUInt16LE(45, 14);
    z.writeBigUInt64LE(BigInt(n), 24);
    z.writeBigUInt64LE(BigInt(n), 32);
    z.writeBigUInt64LE(BigInt(cdSize), 40);
    z.writeBigUInt64LE(BigInt(cdStart), 48);
    const loc = Buffer.alloc(20);
    loc.writeUInt32LE(0x07064b50, 0);
    loc.writeBigUInt64LE(BigInt(cdStart + cdSize), 8);
    loc.writeUInt32LE(1, 16);
    parts.push(z, loc);
  }
  const end = Buffer.alloc(22);
  end.writeUInt32LE(0x06054b50, 0);
  end.writeUInt16LE(Math.min(n, 0xffff), 8);
  end.writeUInt16LE(Math.min(n, 0xffff), 10);
  end.writeUInt32LE(Math.min(cdSize, MAX32), 12);
  end.writeUInt32LE(Math.min(cdStart, MAX32), 16);
  parts.push(end);
  return Buffer.concat(parts);
}

async function* readFile(p, size) {
  if (size) yield* fs.createReadStream(p, { end: size - 1, highWaterMark: CHUNK });
}

// The ZIP's bytes, in order. onData(n) is told how many bytes of file content went out.
async function* zipChunks(plan, onData = () => {}) {
  for (const e of plan.entries) {
    e.crc = 0;
    for await (const c of readFile(e.path, e.size)) e.crc = crc32(c, e.crc);
    yield localHeader(e);
    let crc = 0;
    let got = 0;
    for await (const c of readFile(e.path, e.size)) { crc = crc32(c, crc); got += c.length; onData(c.length); yield c; }
    // the header already went out with the size and checksum: a file edited meanwhile must not slip in
    if (got !== e.size || crc !== e.crc) throw new Error(`${e.name} changed while it was being sent`);
  }
  yield Buffer.concat(plan.entries.map(centralHeader));
  yield endRecords(plan);
}

module.exports = { planZip, zipChunks };
