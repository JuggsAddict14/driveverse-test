const fs=require('fs');
const all=JSON.parse(fs.readFileSync(process.argv[2],'utf8'));
const groups={
 location:/\blocation\b|定位|地理位置|GPS|always allow|始终允许/i,
 battery:/battery|耗电|电量|充电/i,
 audiokeep:/silent|background audio|后台音频|静音|无声音|浮窗|悬浮窗|画中画|PiP|picture.in.picture/i,
 mic:/microphone|麦克风|mic\b/i,
 permissions:/permission|权限|后台运行|background/i,
 shortcuts:/shortcut|快捷指令|捷径|automation|自动化/i
};
for(const [name,re] of Object.entries(groups)){
 const hits=all.filter(x=>re.test(x.content||''));
 console.log(`\n===== ${name}: ${hits.length} =====`);
 const seen=new Set();
 for(const x of hits){ const k=x.title+'|'+x.content; if(seen.has(k))continue; seen.add(k); console.log(`[${x.country} ${x.rating}* v${x.version} ${String(x.updated).slice(0,10)}] ${x.title}: ${(x.content||'').replace(/\s+/g,' ').trim().slice(0,900)}`); if(seen.size>=14) break; }
}
