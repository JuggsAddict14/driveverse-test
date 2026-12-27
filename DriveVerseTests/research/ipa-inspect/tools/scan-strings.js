// Read-only string / URL / domain scanner for extracted IPA files.
'use strict';
const fs = require('fs');
const path = require('path');

function walk(p) {
  const st = fs.statSync(p);
  if (st.isFile()) return [p];
  const out = [];
  for (const name of fs.readdirSync(p)) out.push(...walk(path.join(p, name)));
  return out;
}

function asciiStrings(buf, min = 4) {
  const out = [];
  let start = -1;
  for (let i = 0; i <= buf.length; i++) {
    const b = i < buf.length ? buf[i] : 0;
    const ok = b >= 0x20 && b <= 0x7e;
    if (ok && start < 0) start = i;
    if (!ok && start >= 0) {
      if (i - start >= min) out.push(buf.subarray(start, i).toString('latin1'));
      start = -1;
    }
  }
  return out;
}

function utf16leStrings(buf, min = 4) {
  const out = [];
  let start = -1;
  for (let i = 0; i + 1 < buf.length; i += 2) {
    const a = buf[i], b = buf[i + 1];
    const ok = b === 0 && a >= 0x20 && a <= 0x7e;
    if (ok && start < 0) start = i;
    if (!ok && start >= 0) {
      const len = (i - start) / 2;
      if (len >= min) out.push(buf.subarray(start, i).toString('utf16le'));
      start = -1;
    }
  }
  if (start >= 0 && (buf.length - start) / 2 >= min) out.push(buf.subarray(start).toString('utf16le'));
  return out;
}

const urlRe = /\b(?:https?|ftp|wss?|file|data|javascript|itms-services|driveverse|tel|sms|mailto):[^\s"'<>\\]+/gi;
const domainRe = /\b(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+(?:com|net|org|io|dev|app|co|me|ly|gg|xyz|top|ru|cn|info|biz|site|online|club|shop|link|cloud|tech|pro|us|uk|de|fr|ca|au|in|jp|br|tk|ml|ga|cf|gq|ai|so|to|cc|tv|fm|am|sh)\b/gi;
const ipRe = /\b(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)\b/g;
const strongRe = new RegExp([
  'curl\\s', 'wget\\s', '/bin/(?:sh|bash|zsh)', '/usr/bin/', '/sbin/', 'launchctl', 'osascript', 'osacompile',
  'python[23]?\\s', 'perl\\s', 'ruby\\s', 'bash\\s+-c', 'sh\\s+-c', 'netcat', '\\bnc\\s', '\\bssh\\b', '\\bscp\\b',
  'embedded\\.mobileprovision', 'mobileprovision', 'jailbreak', 'cydia', 'mobileSubstrate', 'substrate', 'tweak',
  'DYLD_[A-Z_]+', 'NSClassFromString', 'NSTask', 'posix_spawn', 'popen\\(', 'system\\(', 'ptrace', 'sysctl',
  'MGCopyAnswer', 'identifierForVendor', 'advertisingIdentifier', 'ASIdentifierManager', 'UIPasteboard', 'WKWebView',
  'evaluateJavaScript', 'child_process', 'fromCharCode', 'atob\\(', 'btoa\\(', 'ngrok', 'pastebin', 'webhook',
  'telegram', 'discord\\.com', 't\\.me', 'bit\\.ly', 'tinyurl', 'firebase', 'sentry', 'mixpanel', 'amplitude',
  'appsflyer', 'adjust\\.com', 'onesignal', 'googletagmanager', 'google-analytics', 'doubleclick', 'ads\\.',
  'keylogger', 'ransom', 'exfil', 'reverse shell', 'http://'
].map(x => `(?:${x})`).join('|'), 'gi');

const files = process.argv.slice(2).flatMap(walk).filter(p => fs.statSync(p).isFile());
for (const file of files) {
  const buf = fs.readFileSync(file);
  const strings = [...new Set([...asciiStrings(buf), ...utf16leStrings(buf)])];
  const urls = new Set(), domains = new Set(), ips = new Set(), suspicious = new Map();
  for (const s of strings) {
    for (const m of s.matchAll(urlRe)) urls.add(m[0].replace(/[),.;]+$/, ''));
    for (const m of s.matchAll(domainRe)) domains.add(m[0]);
    for (const m of s.matchAll(ipRe)) ips.add(m[0]);
    strongRe.lastIndex = 0;
    let m;
    while ((m = strongRe.exec(s)) !== null) {
      const key = m[0].toLowerCase();
      if (!suspicious.has(key)) suspicious.set(key, s.slice(0, 300));
      if (m[0].length === 0) strongRe.lastIndex++;
    }
  }
  console.log(`=== ${file} (${buf.length} bytes) ===`);
  console.log('URLS:');
  if (urls.size) for (const u of [...urls].sort()) console.log('  ' + u); else console.log('  (none)');
  console.log('DOMAINS:');
  if (domains.size) for (const d of [...domains].sort()) console.log('  ' + d); else console.log('  (none)');
  console.log('IPV4:');
  if (ips.size) for (const ip of [...ips].sort()) console.log('  ' + ip); else console.log('  (none)');
  console.log('SUSPICIOUS KEYWORDS:');
  if (suspicious.size) for (const [k, s] of [...suspicious.entries()].slice(0, 80)) console.log(`  [${k}] ${JSON.stringify(s)}`);
  else console.log('  (none)');
  console.log('');
}
