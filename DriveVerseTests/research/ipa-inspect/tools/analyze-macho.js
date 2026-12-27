// Read-only Mach-O inspection. No network, no execution of inspected code.
'use strict';
const fs = require('fs');

const CPU = { 0x0100000c: 'arm64', 0x01000007: 'x86_64', 7: 'x86', 12: 'arm' };
const FILETYPE = { 1: 'OBJECT', 2: 'EXECUTE', 6: 'DYLIB', 8: 'BUNDLE', 10: 'DSYM' };

function parseBindOpcodes(buf, start, end, imports) {
  let off = start;
  let ordinal = 0, symbol = null, seg = 0, addr = 0n;
  const rd = () => {
    let v = 0n, shift = 0n;
    while (off < end) {
      const b = buf[off++];
      v |= BigInt(b & 0x7f) << shift;
      if (!(b & 0x80)) break;
      shift += 7n;
    }
    return v;
  };
  while (off < end) {
    const b = buf[off++];
    const op = b & 0xf0, imm = b & 0x0f;
    if (op === 0x00) break; // DONE
    if (op === 0x10) ordinal = imm;
    else if (op === 0x20) { const d = rd(); ordinal = d < 0xf0n ? Number(d) : Number(d) - 0xf0; }
    else if (op === 0x30) ordinal = 0;
    else if (op === 0x40) {
      const s = off; while (off < end && buf[off] !== 0) off++;
      symbol = buf.subarray(s, off).toString('latin1'); off++;
    } else if (op === 0x50) { /* type */ }
    else if (op === 0x60) { const d = rd(); if (d <= 0x0fn) ordinal = Number(d); }
    else if (op === 0x70) { const d = rd(); ordinal = Number(d); }
    else if (op === 0x80) { const d = rd(); }
    else if (op === 0x90 || op === 0xa0 || op === 0xb0 || op === 0xc0) {
      if (symbol) imports.push({ symbol, library: ordinal });
    }
    else if (op === 0x00 || op === 0xd0) { /* no-op */ }
    else {
      // Unknown binding opcode; stop rather than misparse.
      break;
    }
  }
}

function inspect(file) {
  const buf = fs.readFileSync(file);
  const out = { file, size: buf.length };
  if (buf.length < 32) throw new Error('Too small');
  const magic = buf.readUInt32LE(0);
  if (magic !== 0xfeedfacf) {
    throw new Error(`Not a thin 64-bit little-endian Mach-O (magic=0x${magic.toString(16)})`);
  }
  const cputype = buf.readInt32LE(4), cpusubtype = buf.readInt32LE(8);
  const filetype = buf.readUInt32LE(12), ncmds = buf.readUInt32LE(16);
  const sizeofcmds = buf.readUInt32LE(20), flags = buf.readUInt32LE(24);
  out.header = { magic: 'MH_MAGIC_64', cpu: CPU[cputype] || cputype, cpusubtype, filetype: FILETYPE[filetype] || filetype, ncmds, sizeofcmds, flags: '0x' + flags.toString(16) };
  let off = 32;
  const segments = [], sections = [], dylibs = [], rpaths = [], linkedit = [], buildVersions = [], imports = [], exports = [];
  let symtab = null, chained = null, dyldInfo = null, uuid = null, main = null, encryption = null;
  let versionMin = null, sourceVersion = null;
  const dylibCmds = new Set([0x0c, 0x0d, 0x80000018, 0x8000001f, 0x20]);
  for (let i = 0; i < ncmds; i++) {
    if (off + 8 > buf.length) throw new Error('Truncated load command');
    const cmd = buf.readUInt32LE(off), cmdsize = buf.readUInt32LE(off + 4);
    if (cmdsize < 8 || off + cmdsize > buf.length) throw new Error(`Bad load command size at ${off}`);
    if (cmd === 0x19) { // LC_SEGMENT_64
      const segname = buf.subarray(off + 8, off + 24).toString('latin1').replace(/\0.*$/, '');
      const seg = {
        name: segname, vmaddr: '0x' + buf.readBigUInt64LE(off + 24).toString(16),
        vmsize: buf.readBigUInt64LE(off + 32), fileoff: buf.readBigUInt64LE(off + 40),
        filesize: buf.readBigUInt64LE(off + 48), maxprot: buf.readUInt32LE(off + 56),
        initprot: buf.readUInt32LE(off + 60), nsects: buf.readUInt32LE(off + 64), flags: buf.readUInt32LE(off + 68)
      };
      seg.vmaddr = '0x' + buf.readBigUInt64LE(off + 24).toString(16);
      segments.push(seg);
      let so = off + 72;
      for (let s = 0; s < seg.nsects; s++) {
        const sectname = buf.subarray(so, so + 16).toString('latin1').replace(/\0.*$/, '');
        const sseg = buf.subarray(so + 16, so + 32).toString('latin1').replace(/\0.*$/, '');
        sections.push({
          segment: sseg, section: sectname,
          addr: '0x' + buf.readBigUInt64LE(so + 32).toString(16),
          size: buf.readBigUInt64LE(so + 40), offset: buf.readUInt32LE(so + 48),
          flags: '0x' + buf.readUInt32LE(so + 64).toString(16), reserved1: buf.readUInt32LE(so + 68)
        });
        so += 80;
      }
    } else if (dylibCmds.has(cmd)) {
      const nameOff = buf.readUInt32LE(off + 8);
      const end = buf.indexOf(0, off + nameOff); const name = buf.subarray(off + nameOff, end < 0 ? off + cmdsize : end).toString('latin1');
      const kind = cmd === 0x0c ? 'LOAD' : cmd === 0x80000018 ? 'LOAD_WEAK' : cmd === 0x8000001f ? 'REEXPORT' : cmd === 0x20 ? 'LAZY_LOAD' : cmd === 0x1f ? 'UPWARD' : 'ID';
      dylibs.push({ kind, name });
    } else if (cmd === 0x8000001c) {
      const pathOff = buf.readUInt32LE(off + 8); const end = buf.indexOf(0, off + pathOff);
      rpaths.push(buf.subarray(off + pathOff, end < 0 ? off + cmdsize : end).toString('latin1'));
    } else if ([0x1d, 0x26, 0x29, 0x80000033].includes(cmd)) {
      linkedit.push({ cmd: '0x' + cmd.toString(16), dataoff: buf.readUInt32LE(off + 8), datasize: buf.readUInt32LE(off + 12) });
    } else if (cmd === 0x32) {
      const decodeVer = v => `${v >>> 16}.${(v >>> 8) & 0xff}.${v & 0xff}`;
      const ntools = buf.readUInt32LE(off + 20);
      const tools = [];
      for (let t = 0; t < ntools; t++) {
        const to = off + 24 + t * 8;
        tools.push({ tool: buf.readUInt32LE(to), version: decodeVer(buf.readUInt32LE(to + 4)) });
      }
      buildVersions.push({ platform: buf.readUInt32LE(off + 8), minos: decodeVer(buf.readUInt32LE(off + 12)), sdk: decodeVer(buf.readUInt32LE(off + 16)), tools });
    } else if (cmd === 0x25) {
      const decodeVer = v => `${v >>> 16}.${(v >>> 8) & 0xff}.${v & 0xff}`;
      versionMin = { cmd: 'LC_VERSION_MIN_IPHONEOS', version: decodeVer(buf.readUInt32LE(off + 8)), sdk: decodeVer(buf.readUInt32LE(off + 12)) };
    } else if (cmd === 0x2) {
      symtab = { symoff: buf.readUInt32LE(off + 8), nsyms: buf.readUInt32LE(off + 12), stroff: buf.readUInt32LE(off + 16), strsize: buf.readUInt32LE(off + 20) };
    } else if (cmd === 0x22 || cmd === 0x80000022) {
      const fields = ['rebase_off','rebase_size','bind_off','bind_size','weak_bind_off','weak_bind_size','lazy_bind_off','lazy_bind_size','export_off','export_size'];
      dyldInfo = {}; fields.forEach((f, idx) => dyldInfo[f] = buf.readUInt32LE(off + 8 + idx * 4));
    } else if (cmd === 0x80000034) {
      chained = { dataoff: buf.readUInt32LE(off + 8), datasize: buf.readUInt32LE(off + 12) };
    } else if (cmd === 0x1b) {
      uuid = buf.subarray(off + 8, off + 24).toString('hex').replace(/^(.{8})(.{4})(.{4})(.{4})(.{12})$/, '$1-$2-$3-$4-$5');
    } else if (cmd === 0x80000028) {
      main = { entryoff: buf.readBigUInt64LE(off + 8).toString(), stacksize: buf.readBigUInt64LE(off + 16).toString() };
    } else if (cmd === 0x2c) {
      encryption = { cryptoff: buf.readUInt32LE(off + 8), cryptsize: buf.readUInt32LE(off + 12), cryptid: buf.readUInt32LE(off + 16), pad: buf.readUInt32LE(off + 20) };
    } else if (cmd === 0x2a) {
      sourceVersion = buf.readBigUInt64LE(off + 8).toString();
    }
    off += cmdsize;
  }
  out.uuid = uuid; out.main = main; out.buildVersions = buildVersions; out.versionMin = versionMin;
  out.encryption = encryption; out.sourceVersion = sourceVersion; out.rpaths = rpaths; out.dylibs = dylibs;
  out.segments = segments; out.sections = sections; out.linkedit = linkedit; out.chained = chained; out.dyldInfo = dyldInfo;
  // Chained fixups imports
  if (chained && chained.datasize >= 28) {
    const b = chained.dataoff;
    const importsCount = buf.readUInt32LE(b + 16), importsFormat = buf.readUInt32LE(b + 20), symbolsFormat = buf.readUInt32LE(b + 24);
    const importsOff = buf.readUInt32LE(b + 8), symbolsOff = buf.readUInt32LE(b + 12);
    const libs = [];
    for (let i = 0; i < importsCount; i++) {
      let libOrdinal, nameOff;
      if (importsFormat === 1 || importsFormat === 2) {
        const raw = buf.readUInt32LE(b + importsOff + i * (importsFormat === 1 ? 4 : 8));
        libOrdinal = raw & 0xff; nameOff = raw >>> 9;
      } else if (importsFormat === 3) {
        const raw = buf.readBigUInt64LE(b + importsOff + i * 16);
        libOrdinal = Number(raw & 0xffffn); nameOff = Number((raw >> 32n) & 0xffffffffn);
      } else throw new Error('Unknown chained imports format ' + importsFormat);
      const s = b + symbolsOff + nameOff; const e = buf.indexOf(0, s);
      imports.push({ symbol: buf.subarray(s, e).toString('latin1'), library: libOrdinal });
    }
    out.chainedInfo = { importsCount, importsFormat, symbolsFormat, version: buf.readUInt32LE(b), startsOffset: buf.readUInt32LE(b + 4) };
  } else if (dyldInfo && dyldInfo.bind_size > 0) {
    parseBindOpcodes(buf, dyldInfo.bind_off, dyldInfo.bind_off + dyldInfo.bind_size, imports);
  }
  // Undefined symbols from symtab as fallback/supplement
  const undefinedSyms = [];
  if (symtab && symtab.nsyms > 0 && symtab.stroff + symtab.strsize <= buf.length) {
    for (let i = 0; i < symtab.nsyms; i++) {
      const no = symtab.symoff + i * 16;
      if (no + 16 > symtab.stroff) break;
      const strx = buf.readUInt32LE(no), ntype = buf.readUInt8(no + 4);
      if ((ntype & 0x0e) === 0 && (ntype & 0x01) === 1 && strx > 0 && strx < symtab.strsize) {
        const s = symtab.stroff + strx; const e = buf.indexOf(0, s);
        undefinedSyms.push(buf.subarray(s, Math.min(e < 0 ? s : e, symtab.stroff + symtab.strsize)).toString('latin1'));
      }
    }
  }
  out.symtab = symtab ? { nsyms: symtab.nsyms, strsize: symtab.strsize, undefinedCount: undefinedSyms.length } : null;
  out.imports = imports.map(x => x.symbol);
  out.undefinedSyms = [...new Set(undefinedSyms)];
  return out;
}

for (const f of process.argv.slice(2)) {
  try {
    console.log(JSON.stringify(inspect(f), (k, v) => (typeof v === 'bigint' ? v.toString() : v), 2));
  } catch (e) {
    console.error(`${f}: ${e.stack || e}`);
    process.exitCode = 1;
  }
}
