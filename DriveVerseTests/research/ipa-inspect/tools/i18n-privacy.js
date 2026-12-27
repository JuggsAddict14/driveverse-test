const fs=require('fs');
const s=fs.readFileSync(process.argv[2],'utf8');
for(const re of [/privacy\s*:\s*\{/g,/agreement\s*:\s*\{/g,/sections\s*:\s*\{/g]){
  console.log('=== '+re+' ===');
  let m, c=0;
  while((m=re.exec(s)) && c<8){ console.log('at '+m.index+': '+s.slice(m.index,m.index+1800).replace(/\s+/g,' ')); console.log('---'); c++; }
}
console.log('=== tail ==='); console.log(s.slice(-5000));
