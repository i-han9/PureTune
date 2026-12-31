// After npm run build in web, install playwright-core locally and run with Node + Edge.
// Offline smoke test of Vite output. No running application, sign-in or real RPC.
import { chromium } from 'playwright-core';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import assert from 'node:assert/strict';
import vm from 'node:vm';
const source='PlaylistChecks';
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
    const track={source:'Netease',id:123,name:'Demo Song',artists:'Test',album:'Local',coverUrl:cover,thumbCoverUrl:cover,durationMs:120000,externalId:'123',artistList:[]};
    const player={...fixture.PLAYER,track:null,isPlaying:false,durationMs:120000,positionMs:100};

  const lyrics=[];
    const settings=fixture.SETTINGS;
    const lists=['Source List','Target List'].map((name,i)=>({name,id:101+i,source:'Netease',externalId:'',externalKind:0,creatorName:'Example',isMine:true,isLikedPlaylist:false,coverUrl:cover,trackCount:1}));
    Object.assign(fixture.ACCOUNTS.netease,{isLoggedIn:true,userId:33,nickname:'Example'});
    window.fixtureSettings=settings;
  window.requests=[];
    window.emit=(event,data)=>listener({data:{event,data}});


    window.chrome=window.chrome||{};
    window.chrome.webview={addEventListener:(_,cb)=>listener=cb,postMessage:({id,method,params})=>{
      window.requests.push({method,params});
      if(!id)return;
      let result=null;
      if(method==='app.bootstrap') result={version:'Fixture',activeSource:'Netease',accounts:fixture.ACCOUNTS,playlists:lists,settings:{...settings},player,lyrics};
      if(method==='discover.load')result={source:'Netease',dailyCount:0,dailyPreview:[],featured:[],charts:[],recommendPlaylists:[],newSongs:[]};
      if(method==='playlist.load')result={...lists.find(x=>x.id===params.id),tracks:[track]};
      if(method==='playlist.targets')result={token:'mock',targets:lists.map(playlist=>({playlist,kind:'写入平台'}))};
      if(method==='playlist.edit')result='ok';
      queueMicrotask(()=>listener({data:{id,result}}));
    }};

  },{fixture});
  const page=await context.newPage();
  page.setDefaultTimeout(4000);
  page.on('pageerror',e=>{errors.push(e.message);console.log(e.message)});
  await page.goto('https://test.invalid/');
  try {
    const label=s=>page.getByText(s,{exact:true}).first();
    await page.locator('button[title="Source List"]').first().click();
    const dialog=page.getByRole('dialog',{name:'管理歌单'});
    async function openEditor(){
      await label('Demo Song').click({button:'right'});
      await label('复制或移除歌曲').click();
      await dialog.waitFor();
    }
    const edits=()=>page.evaluate(()=>window.requests.filter(x=>x.method==='playlist.edit').map(x=>x.params));
    await openEditor();
    await dialog.getByRole('button',{name:/Target List/}).click();
    await dialog.getByText(/确认复制到/).waitFor();
    await dialog.getByText('取消',{exact:true}).click();
    assert.equal((await edits()).length,0);
    await dialog.getByRole('button',{name:/Target List/}).click();
    await dialog.getByText('确认',{exact:true}).click();
    await dialog.waitFor({state:'hidden'});
    assert.deepEqual(await edits(),[{token:'mock',action:'edit',from:0,to:1}]);
    await openEditor();
    await dialog.getByRole('button',{name:/从「Source List」移除/}).click();
    await dialog.getByText(/确认从/).waitFor();
    await dialog.getByText('确认',{exact:true}).click();
    await dialog.waitFor({state:'hidden'});
    assert.deepEqual((await edits())[1],{token:'mock',action:'edit',from:0,to:-1});
    await page.locator('button[title="新建 / 本机歌单"]').click();
    await dialog.getByPlaceholder('新歌单名称').fill('Example');
    await dialog.getByRole('button',{name:'新建',exact:true}).click();
    await page.waitForFunction(()=>window.requests.filter(r=>r.method==='playlist.edit').length===3);
    assert.deepEqual((await edits())[2],{token:'mock',action:'create',name:'Example',source:'Local'});
    await page.evaluate(()=>window.emit('library.updated',{
      activeSource:'Netease',accounts:{netease:{isLoggedIn:true,userId:99,nickname:'Example'},qq:{isLoggedIn:false}},
      playlists:[],settings:window.fixtureSettings
    }));
    await dialog.waitFor({state:'hidden'});
    assert.equal((await edits()).length,3);
    assert.deepEqual(errors,[]);
    console.log('PASS right-click, cancel, copy only, separate removal, device list creation, account switch');
  } catch(e) {console.log((await page.locator('body').innerText()).slice(0,350));throw e;}
} finally {await browser.close()}
