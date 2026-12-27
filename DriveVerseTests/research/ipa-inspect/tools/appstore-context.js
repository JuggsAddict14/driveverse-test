const fs=require('fs');
const html=fs.readFileSync(process.argv[2],'utf8');
const needles=['Optimized CarPlay Live Activities','CarPlay Live Activities','Version History','App Privacy','Data Not Linked to You','Data Used to Track You','Data Linked to You','Live Activities','battery','location','Floating Lyrics','PiP','Picture','Background','permission'];
for(const n of needles){
  const re=new RegExp('.{0,350}'+n.replace(/[.*+?^${}()|[\]\\]/g,'\\$&')+'.{0,650}','gis');
  const ms=[...html.matchAll(re)].slice(0,3);
  console.log('=== '+n+' ('+ms.length+') ===');
  for(const m of ms){
    console.log(m[0].replace(/<script[\s\S]*?<\/script>/gi,' ').replace(/<style[\s\S]*?<\/style>/gi,' ').replace(/<[^>]+>/g,' ').replace(/&nbsp;/g,' ').replace(/&amp;/g,'&').replace(/&quot;/g,'"').replace(/&#39;/g,"'").replace(/\\n/g,' ').replace(/\s+/g,' ').trim().slice(0,700));
    console.log('---');
  }
}
