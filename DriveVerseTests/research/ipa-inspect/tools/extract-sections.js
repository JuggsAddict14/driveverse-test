// Dump printable strings from selected Mach-O sections for manual review.
'use strict';
const fs = require('fs');
const [machoPath, reportPath] = process.argv.slice(2);
const buf = fs.readFileSync(machoPath);
const report = JSON.parse(fs.readFileSync(reportPath, 'utf8').replace(/^\uFEFF/, ''));

function printableRuns(sectionBuf, min = 2) {
  const out = [];
  let start = -1;
  for (let i = 0; i <= sectionBuf.length; i++) {
    const b = i < sectionBuf.length ? sectionBuf[i] : 0;
    const ok = (b >= 0x20 && b <= 0x7e) || b === 0x09 || b === 0x0a;
    if (ok && start < 0) start = i;
    if (!ok && start >= 0) {
      if (i - start >= min) out.push(sectionBuf.subarray(start, i).toString('latin1').trim());
      start = -1;
    }
  }
  return out.filter(Boolean);
}

const wanted = new Set(['__cstring', '__oslogstring', '__objc_methname', '__objc_classname', '__swift5_reflstr']);
for (const sec of report.sections) {
  if (!wanted.has(sec.section)) continue;
  const off = Number(sec.offset), size = Number(sec.size);
  if (!size) continue;
  const data = buf.subarray(off, off + size);
  console.log(`=== ${sec.segment},${sec.section} (${size} bytes) ===`);
  const vals = printableRuns(data, 2);
  for (const v of vals) console.log(JSON.stringify(v));
  console.log('');
}
