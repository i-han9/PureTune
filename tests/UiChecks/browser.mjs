// After npm run build in web, install playwright-core locally and run with Node + Edge.
// Offline smoke test of Vite output. No running application, sign-in or real RPC.
import { chromium } from 'playwright-core';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import assert from 'node:assert/strict';
import vm from 'node:vm';
const source='UiChecks';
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
      queueMicrotask(()=>listener({data:{id,result}}));
    }};

  },{fixture});
  const page=await context.newPage();
  page.setDefaultTimeout(4000);
  page.on('pageerror',e=>{errors.push(e.message);console.log(e.message)});
  await page.goto('https://test.invalid/');
  try {

      await page.locator('button[title="打开沉浸歌词页"]').first().click();
      const line=page.getByText('Alpha Beta 2',{exact:true}).first();
      await line.waitFor();
      const count=()=>page.evaluate(()=>[...document.querySelectorAll('div')].filter(e=>e.style.filter.startsWith('blur(')&&e.textContent.includes('Alpha Beta')).length);
      await page.waitForTimeout(600);
      const before=await count();assert.ok(before>0);
      await line.dispatchEvent('wheel',{deltaY:50});
      await page.waitForTimeout(160);
      assert.equal(await count(),0);console.log('lyrics before/wheel',before,0);
    assert.deepEqual(errors,[]);
  } catch(e) {console.log((await page.locator('body').innerText()).slice(0,350));throw e;}
} finally {await browser.close()}
