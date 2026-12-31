// After npm run build in web, install playwright-core locally and run with Node + Edge.
// Offline smoke test of Vite output. No running application, sign-in or real RPC.
import { chromium } from 'playwright-core';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import assert from 'node:assert/strict';
import vm from 'node:vm';
const source='SearchChecks';
const root=path.resolve(path.dirname(fileURLToPath(import.meta.url)),'../..');
const site=path.join(root,'PureTune/wwwroot');
const defaults=readFileSync(path.join(root,'web/src/App.tsx'),'utf8');

const fixture = {};
for (const id of ['SETTINGS','ACCOUNTS','PLAYER']) {
  const literal = defaults.split('const DEFAULT_'+id+':')[1].split('= ')[1].split('\n};')[0]+'\n}';
  fixture[id] = vm.runInNewContext('('+literal+')',{INITIAL_IS_DARK:true, INITIAL_PRESET:'Obsidian'},{timeout:500});
}

const browser=await chromium.launch({executablePath: process.env.EDGE_EXE || 'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
  headless:true, args:['--disable-background-networking','--disable-sync','--no-first-run','--disable-component-update']});
console.log('Engine '+browser.version()+', Vite '+source);
try {
  const context=await browser.newContext({viewport:{width:1400,height:900}, serviceWorkers:'block'});
  const errors=[], blocked=[];
  await context.route('**/*',async route=>{
    const url=new URL(route.request().url());
    const p=url.pathname.slice(1)||'index.html';
    if(url.origin!=='https://test.invalid'||! /^(index\.html|assets\/[\w.\-]+)$/.test(p)){
      blocked.push(url.hostname);return route.abort();
    }
    await route.fulfill({path:path.join(site,p)});
  });
  await context.addInitScript(({fixture})=>{
    localStorage.setItem('pt_whatsnew_v140','1');localStorage.setItem('pt_onboarding_v140_r2','1');
    let listener;
    const cover='data:image/svg+xml,'+encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100"><rect width="100" height="100" fill="teal"/></svg>');
    const track={source:'Local',id:123,name:'Fixture',artists:'Test',album:'Local',coverUrl:cover,thumbCoverUrl:cover,durationMs:120000,externalId:'123',artistList:[]};
    const player={...fixture.PLAYER,track,isPlaying:true,durationMs:120000,positionMs:100};
    const lyrics=Array.from({length:12},(_,i)=>({timeMs:i*10000,durationMs:10000,text:'Alpha Beta '+i,translation:'',romaji:'',hasTimedWords:true,words:[{text:'Alpha ',startMs:i*10000,durationMs:5000},{text:'Beta '+i,startMs:i*10000+5000,durationMs:5000}]}));
    let settings={...fixture.SETTINGS,enableLyricBlur:true,lyricsBackgroundStyle:'CinematicCover',enableLyricsVisualizer:true,enableWordByWordLyrics:true,autoHideImmersiveControls:false,lyricsPerformance:2,rhythmHz:45,flowHz:24};
    window.requests=[];
    window.emit=(event,data)=>listener({data:{event,data}});
    window.patch=data=>{Object.assign(settings,data);window.emit('settings.updated',{...settings})};
    window.play=flag=>window.emit('player.state',{...player,isPlaying:flag});
    window.chrome=window.chrome||{};
    window.chrome.webview={addEventListener:(_,cb)=>listener=cb,postMessage:({id,method,params})=>{
      window.requests.push({method,params});
      if(!id)return;
      let result=null;
      if(method==='app.bootstrap') result={version:'Fixture',activeSource:'Netease',accounts:fixture.ACCOUNTS,playlists:[],settings:{...settings},player,lyrics};
      if(method==='discover.load')result={source:'Netease',dailyCount:0,dailyPreview:[],featured:[],charts:[],recommendPlaylists:[],newSongs:[]};
      if(method==='search.run'){
        const source=params.source;
        const reply={keyword:params.keyword,source,tracks:Array.from({length:45},(_,i)=>({...track,id:i+1,name:source+' song '+i,source,isLiked:source==='QQ'&&i===0})),albums:[],playlists:[],artists:[{name:source+' singer',id:9,source,avatarUrl:cover}]};
        if(source==='Netease' && !window.firstRejected){window.firstRejected=true;queueMicrotask(()=>listener({data:{id,error:'搜索暂时失败'}}));return;}
        if(source==='Netease' && !window.delayed){window.delayed=()=>listener({data:{id,result:reply}});return;}
        result=reply;
      }
      queueMicrotask(()=>listener({data:{id,result}}));
    }};

  },{fixture});
  const page=await context.newPage();
  page.setDefaultTimeout(4000);
  page.on('pageerror',e=>{errors.push(e.message);console.log(e.message)});
  await page.goto('https://test.invalid/');
  try {

      const input=page.locator('input[placeholder^="搜索歌曲"]').first();await input.fill('fixture');await input.press('Enter');
      const tab=v=>page.locator('nav[aria-label="搜索平台"]').getByText(v);
      await page.getByText('搜索暂时失败').first().waitFor();await tab('网易云音乐').click();
      await page.waitForFunction(()=>!!window.delayed);await tab('QQ 音乐').click();
      await page.getByText('QQ singer',{exact:true}).first().waitFor();
      await page.evaluate(()=>window.delayed());await page.waitForTimeout(450);
      assert.ok(await page.getByText('QQ singer',{exact:true}).first().isVisible());
      assert.ok(await page.locator('[title="取消喜欢"]').count()>0);
      const pane=page.locator('.page-scene[data-active="true"] .page-scroll');
      const saved=await pane.evaluate(el=>{el.scrollTop=130;return el.scrollTop});
      assert.ok(saved>0);
      await tab('网易云音乐').click();await page.getByText('Netease singer',{exact:true}).first().waitFor();
      assert.equal(await pane.evaluate(el=>el.scrollTop),0);
      await tab('QQ 音乐').click();await page.getByText('QQ singer',{exact:true}).first().waitFor();
      await page.waitForTimeout(300);
      assert.equal(await pane.evaluate(el=>el.scrollTop),saved);
      console.log('scroll preserved',saved);
      assert.equal(await page.evaluate(()=>window.requests.filter(x=>x.method==='search.run').length),3);
      console.log('retry, pending isolation, liked and artist cards passed');
    assert.deepEqual(errors,[]);
  } catch(e) {console.log((await page.locator('body').innerText()).slice(0,350));throw e;}
} finally {await browser.close()}
