const fs=require('fs');
const countries=['us','gb','ca','au','cn','hk','tw'];
const all=[];
async function run(){
 for(const country of countries){
  for(let p=1;p<=10;p++){
   const u=`https://itunes.apple.com/${country}/rss/customerreviews/page=${p}/id=6476125287/sortby=mostrecent/json`;
   try{
    const r=await fetch(u,{headers:{'User-Agent':'Mozilla/5.0'}});
    if(!r.ok){ console.log('HTTP',r.status,country,p); break; }
    const j=await r.json();
    let e=j?.feed?.entry; if(!e) break; if(!Array.isArray(e)) e=[e];
    const rows=e.filter(x=>x.content&&x.title).map(x=>({country,page:p,rating:x['im:rating']?.label,version:x['im:version']?.label,title:x.title?.label,content:x.content?.label,author:x.author?.name?.label,updated:x.updated?.label}));
    if(rows.length===0) break;
    all.push(...rows);
    if(rows.length<50) break;
   }catch(err){ console.log('ERR',country,p,err.message); break; }
  }
  console.log(country,'done, total',all.length);
 }
 fs.writeFileSync(process.argv[2],JSON.stringify(all,null,2));
 const pat=/shortcut|automation|permission|location|battery|background|live activit|always allow|settings|tutorial|help|babysit|set ?up|carplay|spotify|apple music|lock screen/i;
 const hits=all.filter(x=>pat.test(x.content));
 console.log('TOTAL',all.length,'HITS',hits.length);
 const seen=new Set();
 for(const x of hits){
  const key=x.title+'|'+x.content; if(seen.has(key)) continue; seen.add(key);
  console.log(`\n[${x.country} ${x.rating}* v${x.version} ${x.updated} ${x.author}] ${x.title}\n${x.content.replace(/\s+/g,' ').trim()}`);
 }
}
run();
