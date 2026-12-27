const fs=require('fs');
const s=fs.readFileSync(process.argv[2],'utf8');
for(const n of ['privacy','agreement']){
  const m=s.indexOf(n+':');
  console.log('=== '+n+' @ '+m+' ===');
  if(m>=0) console.log(s.slice(m,m+9000));
}
