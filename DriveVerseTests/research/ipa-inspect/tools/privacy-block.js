const fs=require('fs');
const s=fs.readFileSync(process.argv[2],'utf8');
const a=s.indexOf("    'privacy': {"), b=s.indexOf("    'agreement': {");
const block=s.slice(a,b);
console.log('privacy block length',block.length);
const out=[];
function add(x){out.push(x)}
let re=/'title':\s*'([^']*)'|'content':\s*'([^']*)'|'intro':\s*'([^']*)'|'contact':\s*'([^']*)'|'email':\s*'([^']*)'|'([^']{20,})'/g;
// simpler: dump all single-quoted strings >= 4 chars, in order, skipping keys
const strs=[...block.matchAll(/'((?:[^'\\]|\\.){4,})'/g)].map(m=>m[1]);
for(let i=0;i<strs.length;i++){ console.log(strs[i]); }
