// Minimal read-only binary plist parser for inspection. No network, no execution.
'use strict';
const fs = require('fs');

function parseBplist(buf) {
  if (buf.length < 40 || buf.subarray(0, 8).toString('latin1') !== 'bplist00') {
    throw new Error('Not a bplist00 file');
  }
  const t = buf.subarray(buf.length - 32);
  const offsetSize = t[6];
  const refSize = t[7];
  const numObjects = Number(t.readBigUInt64BE(8));
  const topObject = Number(t.readBigUInt64BE(16));
  const offsetTableOffset = Number(t.readBigUInt64BE(24));
  if (![1, 2, 4, 8].includes(offsetSize) || ![1, 2, 4, 8].includes(refSize)) {
    throw new Error('Unsupported bplist integer sizes');
  }
  const readUInt = (off, size) => {
    let v = 0n;
    for (let i = 0; i < size; i++) v = (v << 8n) | BigInt(buf[off + i]);
    return v;
  };
  const offsets = [];
  for (let i = 0; i < numObjects; i++) {
    offsets.push(Number(readUInt(offsetTableOffset + i * offsetSize, offsetSize)));
  }
  const active = new Set();
  function readLength(off, info) {
    if (info !== 0x0f) return { len: info, next: off + 1 };
    const marker = buf[off + 1];
    if ((marker & 0xf0) !== 0x10) throw new Error('Expected integer length');
    const n = 1 << (marker & 0x0f);
    return { len: Number(readUInt(off + 2, n)), next: off + 2 + n };
  }
  function parseObject(index) {
    if (index < 0 || index >= numObjects) throw new Error(`Bad object ref ${index}`);
    if (active.has(index)) throw new Error('Cycle in bplist');
    active.add(index);
    const off = offsets[index];
    const marker = buf[off];
    const type = marker >> 4;
    const info = marker & 0x0f;
    let value;
    if (type === 0x0) {
      if (info === 0x0) value = null;
      else if (info === 0x8) value = false;
      else if (info === 0x9) value = true;
      else value = `<fill/bool 0x${marker.toString(16)}>`;
    } else if (type === 0x1) {
      const n = 1 << info;
      let v = 0n;
      for (let i = 0; i < n; i++) v = (v << 8n) | BigInt(buf[off + 1 + i]);
      if (n === 8 && v >= (1n << 63n)) v -= (1n << 64n);
      value = Number(v);
    } else if (type === 0x2) {
      const n = 1 << info;
      if (n === 4) value = buf.readFloatBE(off + 1);
      else if (n === 8) value = buf.readDoubleBE(off + 1);
      else throw new Error('Unsupported real size');
    } else if (type === 0x3) {
      const seconds = buf.readDoubleBE(off + 1);
      value = new Date(Date.UTC(2001, 0, 1) + seconds * 1000).toISOString();
    } else if (type === 0x4) {
      const { len, next } = readLength(off, info);
      value = `<data length=${len} sha256=${require('crypto').createHash('sha256').update(buf.subarray(next, next + len)).digest('hex')}>`;
    } else if (type === 0x5) {
      const { len, next } = readLength(off, info);
      value = buf.subarray(next, next + len).toString('latin1');
    } else if (type === 0x6) {
      const { len, next } = readLength(off, info);
      const bytes = Buffer.from(buf.subarray(next, next + len * 2));
      for (let i = 0; i + 1 < bytes.length; i += 2) {
        const tmp = bytes[i]; bytes[i] = bytes[i + 1]; bytes[i + 1] = tmp;
      }
      value = bytes.toString('utf16le');
    } else if (type === 0x8) {
      const n = info + 1;
      value = Number(readUInt(off + 1, n));
    } else if (type === 0xa || type === 0xc) {
      const { len, next } = readLength(off, info);
      const arr = [];
      for (let i = 0; i < len; i++) {
        arr.push(parseObject(Number(readUInt(next + i * refSize, refSize))));
      }
      value = arr;
    } else if (type === 0xd) {
      const { len, next } = readLength(off, info);
      const obj = {};
      for (let i = 0; i < len; i++) {
        const k = parseObject(Number(readUInt(next + i * refSize, refSize)));
        const v = parseObject(Number(readUInt(next + (len + i) * refSize, refSize)));
        obj[String(k)] = v;
      }
      value = obj;
    } else {
      value = `<unsupported marker 0x${marker.toString(16)} at ${off}>`;
    }
    active.delete(index);
    return value;
  }
  return { top: parseObject(topObject), stats: { numObjects, offsetSize, refSize, offsetTableOffset } };
}

for (const file of process.argv.slice(2)) {
  const buf = fs.readFileSync(file);
  let result;
  if (buf.subarray(0, 6).toString('latin1') === 'bplist') {
    result = parseBplist(buf).top;
  } else {
    throw new Error(`${file}: not bplist (XML plists can be read directly)`);
  }
  console.log(`=== ${file} ===`);
  console.log(JSON.stringify(result, null, 2));
}
