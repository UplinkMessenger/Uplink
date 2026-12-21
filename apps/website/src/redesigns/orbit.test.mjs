import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync,existsSync,readdirSync,rmSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {join} from 'node:path';
import {shipCopy} from '../../../../tool/lib/site_ship.mjs';
import {cardPath,cardImage} from '../../../../tool/lib/share_images.mjs';
import {Script,runInNewContext} from 'node:vm';
import {concepts} from './concepts.mjs';
import {render,pages} from './render.mjs';
import {frames,frameGallery,headerChat} from './orbit.mjs';
import {roomUpdates,snapshot} from './public/room-history.mjs';
import {visitorName} from './public/visitor-name.mjs';
import {intros} from './intro.mjs';
import {tours} from './tours.mjs';
import {letters} from './letters.mjs';
import {caverns} from './cavern.mjs';

const original=readFileSync(new URL('../../public/index.html',import.meta.url),'utf8');
const orbit=concepts.find(d=>d.id==='orbit');
const plain=render(original,orbit,'/',true,false);
const count=(html,part)=>html.split(part).length-1;

test('Orbit keeps its unframed view with all the original public chat controls',()=>{
  assert.ok(!plain.includes('id="sky-chat"'));
  assert.ok(!plain.includes('class="rd-window'));
  assert.ok(plain.includes('src="/hero-chat.js"'));
  assert.equal(count(plain,'id="hero-engine"'),1);
  assert.equal(count(plain,'class="rd-rock '),7);
  assert.equal(count(plain,'class="rd-rotor"'),3);
});

test('the gallery links to ten separate headers, each with desktop and mobile artwork',()=>{
  assert.equal(new Set(frames.map(f=>f.url)).size,10);
  const gallery=frameGallery();
  for(const frame of frames){
    assert.ok(gallery.includes('href="'+frame.url+'"'));
    for(const suffix of ['','-mobile'])
      assert.ok(existsSync(new URL('./frames/'+frame.number+suffix+'.webp',import.meta.url)));
  }
});

for(const frame of frames){
  test(frame.title+' uses one shared moderated room and keeps everything after the hero',()=>{
    const html=render(original,orbit,'/',true,false,frame);
    for(const unique of ['id="hero-engine"','id="hero-chat"','id="hc-list"','id="sky-chat"',
      'src="/sdk/uplink-chat.js"','src="/hero-automod.js"','src="/design/header-chat.js"',
      'src="/mock/mock.js"','id="inside"','id="call"','id="live"','id="features"']){
      assert.equal(count(html,unique),1,unique);
    }
    assert.ok(html.indexOf('id="sky-chat"')<html.indexOf('id="inside"'));
    assert.equal(count(html,'class="sky-name"'),1);
    const nickname=html.match(/<label class="sky-name">([\s\S]*?)<\/label>/)[1];
    assert.match(nickname,/<textarea rows="1"/);
    assert.doesNotMatch(nickname,/username|<input/i);
    for(const flag of ['autocomplete="off"','data-1p-ignore','data-lpignore','data-bwignore','data-form-type="other"']){
      assert.ok(nickname.includes(flag));
    }
    assert.equal(count(html,'aria-label="Send publicly"'),1);
    assert.equal(count(html,'class="sky-confirm"'),0);
    const afterHero=s=>s.slice(s.indexOf('<section class="rd-tour"'),s.indexOf('</main>'));
    assert.equal(afterHero(html),afterHero(plain));
    assert.equal(count(html,'data-getit'),count(plain,'data-getit'));
    assert.equal(count(html,'data-space='),count(plain,'data-space='));
  });
}
test('Island chat has one history slot per beacon, starting at the nearest island',()=>{
  const page=render(original,orbit,'/',true,false,frames.find(f=>f.id==='ribbon'));
  const stations=Array.from(page.matchAll(/data-station="(\w+)"/g),m=>m[1]);
  assert.equal(new Set(stations).size,9);
  assert.deepEqual(stations.slice(0,2),['west','east']);
  for(const station of stations){
    assert.ok(page.includes('rd-rock '+station+'"')||page.includes('rd-mesa '+station+'"'));
  }
  assert.equal(count(page,'class="sky-history"'),9);
  assert.equal(count(page,'class="sky-room"'),1);
});
test('chat adapter uses the existing SDK send and fails visibly if upstream changes',()=>{
  const chat=readFileSync(new URL('../../public/hero-chat.js',import.meta.url),'utf8');
  const adapted=headerChat(chat);
  new Script(adapted);
  assert.equal(count(adapted,'engine.send('),1);
  assert.ok(adapted.includes('row.dataset.author = by'));
  assert.throws(()=>headerChat(''),/adapter needs an update/);
});

test('startup batches catch-up rows and their edits, live chat stays immediate',()=>{
  const tasks=new Set();
  const clock={
    setTimeout(fn){tasks.add(fn);return fn},
    clearTimeout(fn){tasks.delete(fn)},
  };
  let draws=0;
  const updates=roomUpdates(()=>draws++,clock);
  updates.join(1000);
  for(let i=1;i<=65;i++){
    updates.received(i);
    if(i===55)updates.revised();
  }
  assert.equal(draws,0);
  assert.equal(tasks.size,1);
  for(const draw of tasks)draw();
  assert.equal(draws,1);
  assert.equal(updates.loading,false);
  updates.received(1001);
  assert.equal(draws,2);
  updates.revised();
  assert.equal(draws,3);
  updates.join(2000);
  updates.received(100);
  updates.received(2001);
  assert.equal(draws,4);
  assert.equal(tasks.size,0);
});

test('history sorts by time, hides held posts and only builds the full log on expand',()=>{
  const rows=Array.from({length:65},(_,at)=>({dataset:{at:String(at)},querySelector:()=>at===60}));
  rows.push(rows.shift());
  const result=snapshot(rows,false);
  assert.equal(result.thread.length,9);
  assert.deepEqual(result.latest.map(r=>Number(r.dataset.at)),[64,63,62,61,59,58,57,56,55]);
  assert.equal(snapshot(rows,true).thread.length,65);
});

test('clean preview stays on Halo, with no comparison links on any page',()=>{
  for(const path of pages){
    const src=readFileSync(new URL('../../public'+path+'index.html',import.meta.url),'utf8');
    const frame=path==='/'?frames.find(f=>f.id==='ribbon'):null;
    const page=render(src,orbit,path,'preview',false,frame);
    assert.doesNotMatch(page,/rd-switch|compose-choices|href="\/ideas\/|design\/bars\.js/);
    assert.equal(count(page,'href="/design/orbit-nav.css"'),1);
    assert.match(page,/href="\/preview\/"/);
    if(frame){
      assert.match(page,/Private chat for <em>your crew\.<\/em>/);
      assert.doesNotMatch(page,/intro-wave/);
      assert.equal(page,render(src,{...orbit,introDesign:intros.find(i=>i.id==='signal')},path,'preview',false,frame));
      assert.match(page,/data-bar="3"/);
      assert.match(page,/data-letter="postcard"/);
      assert.doesNotMatch(page,/news-(star-mail|echo)|1,483 subscribed/);
      assert.equal(count(page,'id="hero-engine"'),1);
      assert.match(page,/href="\/preview\/calls\/"/);
    }
  }
});

for(const letterDesign of letters){
  test(letterDesign.title+' puts the existing signup between the Orbit hero and tour',()=>{
    const chat=frames.find(f=>f.id==='ribbon');
    const page=render(original,{...orbit,letterDesign},'/','preview',false,chat);
    for(const item of ['class="news-form"','id="news"','class="news-count"','src="/news.js"',
      'class="news-said"','class="news-hp"','class="gt-clouds"','id="clouds"','class="mail-lights"']){
      assert.equal(count(page,item),1,item);
    }
    const start=page.indexOf('data-letter="'+letterDesign.id+'"');
    assert.ok(start>page.indexOf('id="sky-chat"') && page.indexOf('id="news"')>start);
    assert.ok(page.indexOf('id="clouds"')>start && page.indexOf('id="clouds"')<page.indexOf('id="news"'));
    assert.match(page,/<span class="news-count" hidden>.*?<b><\/b> subscribed<\/span>/);
    assert.ok(page.indexOf('id="news"')<page.indexOf('id="inside"'));
    const fields=s=>s.match(/<form class="news-form"[\s\S]*?<\/form>/)[0].match(/<input [^>]+>/g);
    assert.deepEqual(fields(page),fields(original));
    assert.match(page,/href="https:\/\/policies.google.com\/privacy"/);
    assert.match(page,/href="https:\/\/policies.google.com\/terms"/);
  });
}

for(const tourDesign of tours){
  test(tourDesign.title+' preserves the Orbit header, marquee and sections after the tour',()=>{
    const chat=frames.find(f=>f.id==='ribbon');
    const page=render(original,{...orbit,tourDesign},'/','preview',false,chat);
    const base=render(original,orbit,'/','preview',false,chat);
    const hero=s=>s.slice(s.indexOf('<section class="hero rd-hero"'),s.indexOf('<section class="rd-tour"'));
    const rest=s=>s.slice(s.indexOf('<section id="sdk"'),s.indexOf('</main>'));
    assert.equal(hero(page),hero(base));
    assert.equal(rest(page),rest(base));
    assert.equal(count(page,'class="pv-tick-track"'),1);
    const marquee=page.indexOf('class="pv-tick"');
    assert.ok(page.indexOf('</header>')<marquee && marquee<page.indexOf('<main'));
    assert.doesNotMatch(hero(page),/intro-wave/);
    assert.equal(count(page,'id="inside"'),1);
    const section=page.slice(page.indexOf('id="inside"'),page.indexOf('<section id="sdk"'));
    assert.doesNotMatch(section,/data-shot=|<iframe|\/design\/app\//);
    assert.equal(count(section,'class="gt-display"'),2);
    assert.equal(count(section,'<a href="/docs/'),7);
    assert.equal(count(section,'data-view-choice='),4);
    assert.equal(count(section,'<dialog '),1);
    assert.equal(count(section,'class="gt-motion"'),1);
    assert.equal(count(hero(page),'class="gt-clouds"'),1);
    assert.equal(count(section,'class="gt-charm"'),1);
    for(const name of ['star-laptop','pocket-shell','orbit-charm'])assert.ok(section.includes('/art/'+name+'.webp'));
    for(const kind of ['desktop','phone']){
      assert.ok(section.includes('/inside/'+kind+'-'+tourDesign.start+'.webp'));
    }
  });
}

test('quiet preview omits the marquee and preserves the hero, aurora, demos and downloads',()=>{
  const frame=frames.find(f=>f.id==='ribbon');
  const home=render(original,orbit,'/','preview',true,frame)
    .replace(/\n<nav class="pv-tick"[\s\S]*?<\/nav>\n/,'');
  const quiet=render(original,{...orbit,quiet:true},'/','preview',true,frame);
  assert.doesNotMatch(quiet,/class="pv-tick"/);
  const normalized=quiet.replaceAll('/preview/quiet/','/preview/');
  const opening=html=>html.slice(html.indexOf('<body'),html.indexOf('<section class="rd-tour"'));
  assert.equal(opening(normalized),opening(home));
  assert.match(quiet,/href="\/design\/quiet.css"/);
  assert.doesNotMatch(home,/quiet\.css/);
  const tour=quiet.slice(quiet.indexOf('id="inside"'),quiet.indexOf('id="features"'));
  assert.match(tour,/class="gt-night"/);
  assert.doesNotMatch(tour,/class="gt-clouds"/);
  assert.equal(count(opening(quiet),'class="gt-clouds"'),1);
  const panel=(html,start,end)=>html.slice(html.indexOf(start),html.indexOf(end,html.indexOf(start)));
  assert.equal(count(quiet,'class="fx-symbol"'),6);
  assert.match(quiet,/data-cave="shelf" data-scene="night"/);
  for(const start of ['<div class="fx-player">','<section id="sdk"']){
    assert.equal(panel(normalized,start,'</section>'),panel(home,start,'</section>'));
  }
  const download=panel(quiet,'<section id="core"','</section>');
  assert.doesNotMatch(quiet.slice(0,quiet.indexOf('id="core"')),/class="(?:fx-cave|fx-roof|fx-floor|deep-art|deep-radio)"|\/design\/(?:core|cave)\//);
  assert.match(download,/class="rd-end furnace"/);
  assert.equal(count(download,'class="deep-art"'),1);
  assert.equal(count(download,'src="/design/core/chasm.webp"'),1);
  assert.equal(count(download,'srcset="/design/core/vault.webp"'),1);
  for(const marker of ['data-view-choice="','data-device="','data-ft="','data-mock="ft-','data-kit="','data-getit','data-skip="']){
    assert.ok(count(home,marker)>0,marker);
    assert.equal(count(quiet,marker),count(home,marker),marker);
  }
  const destinations=html=>[...html.matchAll(/<a\b[^>]*? href="([^"]+)"/g)].map(match=>match[1]);
  assert.deepEqual(destinations(normalized),destinations(home));
});

test('the device illustrations and high-resolution Studio screens are bundled',()=>{
  const check=path=>{
    const image=readFileSync(new URL('./public/'+path+'.webp',import.meta.url));
    assert.equal(image.toString('ascii',8,12),'WEBP',path);
    return image;
  };
  check('cave/tools');
  for(const name of ['star-laptop','pocket-shell','orbit-charm','clouds','mist','crystal-valley','orbitals','dome',
    'aurora-sky','star-mail','hello','flight'])check('art/'+name);
  for(const name of ['messages','spaces','voice','files']){
    for(const kind of ['desktop','phone']){
      const image=check('inside/'+kind+'-'+name);
      assert.equal(image.toString('ascii',12,16),'VP8L');
      const dimensions=image.readUInt32LE(21);
      const width=1+(dimensions&16383),height=1+((dimensions>>>14)&16383);
      assert.deepEqual([width,height],kind==='desktop'?[2304,1440]:[1170,2280]);
    }
  }
});

for(const caveDesign of caverns){
  test(caveDesign.title+' preserves all six Orbit walkthroughs between the tour and SDK',()=>{
    const frame=frames.find(f=>f.id==='ribbon');
    const page=render(original,{...orbit,caveDesign},'/','preview',false,frame);
    const order=['inside','features','sdk','core'].map(id=>page.indexOf('id="'+id+'"'));
    assert.ok(order.every((pos,i)=>pos>0&&(!i||pos>order[i-1])));
    const section=page.slice(order[1],order[2]);
    assert.ok(section.includes('data-cave="'+caveDesign.id+'"'));
    assert.equal(count(section,'class="fx-motion"'),1);
    assert.equal(count(section,'class="gm gm-dark gm-fit ft-stage"'),6);
    assert.equal(count(section,'class="ft-meta"'),6);
    for(const id of ['files','sync','rec','plugins','sorting','captions']){
      assert.equal(count(section,'data-mock="ft-'+id+'"'),1);
    }
    assert.equal(count(section,'data-open="'),caveDesign.id==='album'?6:0);
    assert.equal(count(section,'class="fx-watch"'),caveDesign.id==='panorama'?6:0);
    for(const script of ['/design/cavern.js','/mock/features.js','/design/orbit-preset.css']){
      assert.equal(count(page,script),1);
    }
    assert.ok(!page.includes('href="/mock/features.css"'));
  });
}

test('all generated visitor names meet public room name rules',()=>{
  const window={};
  const source=readFileSync(new URL('../../public/hero-automod.js',import.meta.url),'utf8');
  runInNewContext(source,{window,TextEncoder,TextDecoder});
  const names=new Set();
  for(let a=0;a<32;a++)for(let b=0;b<32;b++){
    const parts=[a/32,b/32];
    const name=visitorName(()=>parts.shift());
    assert.ok(window.heroAutomod.nameFits(name),name);
    names.add(name);
  }
  assert.equal(names.size,1024);
});

for(const introDesign of intros){
  test(introDesign.title+' preserves the Halo room, download destinations and remaining site',()=>{
    const chat=frames.find(f=>f.id==='ribbon');
    const page=render(original,{...orbit,introDesign},'/','preview',false,chat);
    const base=render(original,orbit,'/','preview',false,chat);
    const hero=page.slice(page.indexOf('<section class="hero rd-hero"'),page.indexOf('id="sky-chat"'));
    assert.equal(count(page,'id="hero-engine"'),1);
    assert.ok(page.includes(`<title>${introDesign.title} | Uplink</title>`));
    assert.ok(hero.includes(introDesign.heading));
    assert.doesNotMatch(hero,/intro-wave/);
    assert.equal(count(hero,'href="#sky-chat"'),1);
    assert.equal(count(hero,'id="now"'),1);
    assert.doesNotMatch(page,/rd-switch|compose-choices|href="undefined"/);
    for(const dest of ['uplink.apk','uplink-mac.dmg','uplink-setup.exe','uplink-linux.deb','uplink-linux-x64.tar.gz','app/']){
      assert.ok(hero.includes('href="https://uplinkmessenger.com/'+dest+'"'),dest);
    }
    assert.equal(page.slice(page.indexOf('id="sky-chat"')),base.slice(base.indexOf('id="sky-chat"')));
  });
}

test('Orbit keeps the public room in the header and links directly to the SDK',()=>{
  const page=render(original,orbit,'/','preview',false,frames.find(f=>f.id==='ribbon'));
  assert.doesNotMatch(page,/id="(?:press|monad|live|stage|call|community|community-stage)"|href="#(?:live|call|community)"|class="rd-live"/);
  assert.doesNotMatch(page,/deep-echo|deep-pair|sdk-sample|call-start|src="\/call.js"|Talk to a friend|Live chat for <em>/);
  assert.ok(page.indexOf('id="hero-engine"')<page.indexOf('id="news"'));
  for(const key of ['id="hero-engine"','id="hero-chat"','id="hc-list"','id="sky-chat"',
    'src="/design/core.js"','id="sdk"','id="core-h"']){
    assert.equal(count(page,key),1,key);
  }
  assert.equal(count(page,'href="#sdk"'),2);
  assert.equal(count(page,'href="https://uplinkmessenger.com/#call"'),2);
  assert.equal(count(page,'data-kit="'),7);
  for(const cmd of ['npm install @uplinkmessenger','cargo add uplink-core','go get github.com/UplinkMessenger',
    'dart pub add uplink_sdk','flutter pub add uplink_sdk','cargo install uplink-cli','&lt;uplink-chat space="YOUR_SPACE_LINK"']){
    assert.equal(count(page,cmd),1,cmd);
  }
  for(const pagePath of ['/docs/sdk/web/','/docs/sdk/embeds/','/docs/uplink-admin/','https://github.com/UplinkMessenger/sdk']){
    assert.ok(page.includes('href="'+pagePath+'"'),pagePath);
  }
  assert.equal(count(page,'data-getit'),count(render(original,orbit,'/',false,false),'data-getit'));
});

test('the stone bridge precedes one shared SDK and download scene',()=>{
  const frame=frames.find(f=>f.id==='ribbon');
  for(const caveDesign of caverns){
    const page=render(original,{...orbit,caveDesign},'/','preview',false,frame);
    const tail=page.slice(page.indexOf('id="features"'),page.indexOf('</main>'));
    const join=tail.indexOf('class="fx-floor"');
    const start=tail.indexOf('class="deep-scene furnace"');
    const sdk=tail.indexOf('<section id="sdk"');
    const end=tail.indexOf('</section>',sdk);
    assert.ok(join>0&&join<start&&start<sdk&&sdk<end&&end<tail.indexOf('id="core"'));
    assert.equal(count(tail,'src="/design/core/chasm.webp"'),2);
    assert.equal(count(tail,'srcset="/design/core/vault.webp"'),2);
    assert.equal(count(tail,'class="deep-art"'),1);
    assert.equal(count(tail,'class="sdk-details"'),1);
    assert.equal(count(tail.slice(tail.indexOf('class="sdk-guide"'),end),'<li>'),6);
    assert.doesNotMatch(tail,/src="\/design\/core\/(?:heart|mantle)\.webp"/);
  }
  for(const name of ['chasm','vault']){
    const backup=readFileSync(new URL('./fallback/'+name+'-preview.webp',import.meta.url));
    assert.equal(backup.toString('ascii',8,12),'WEBP');
  }
  for(const name of ['bridge','chasm','vault']){
    assert.ok(existsSync(new URL('./public/core/'+name+'.webp',import.meta.url)));
  }
});

test('Orbit defers lower scenes without sacrificing the static artwork or the feature demos',()=>{
  const frame=frames.find(f=>f.id==='ribbon');
  const home=render(original,orbit,'/','publish',true,frame);
  assert.doesNotMatch(home,/\/mock\/(?:hero|hero3d|inbox|blends)\.(?:js|css)/);
  for(const script of ['mock','features'])assert.ok(home.includes('src="/mock/'+script+'.js"'));
  for(const path of ['art/telescope.webp','InterVariable-latin.woff2','Saira-BlackItalic.woff2']){
    const bytes=readFileSync(new URL('./public/'+path,import.meta.url));
    assert.ok(home.includes('/design/'+path));
    if(path.endsWith('.woff2'))assert.equal(bytes.toString('ascii',0,4),'wOF2');
    else assert.equal(bytes.toString('ascii',12,16),'VP8L');
  }
  const lazy=[...home.matchAll(/<img [^>]*src="\/design\/(?:inside\/|cave\/descent|core\/chasm)[^>]*>/g)];
  assert.ok(lazy.length>=5);
  for(const [tag] of lazy)assert.match(tag,/loading="lazy"/);
  const source=[...home.matchAll(/<script>([\s\S]*?)<\/script>/g)].find(([,s])=>s.includes('defer-art'))[1];
  // Without an observer the script must leave the page fully visible.
  runInNewContext(source,{window:{}});
  const seen=new Set(),classes=new Set();
  let observe,ready;
  const area={classList:{add:name=>classes.add(name)}};
  class IntersectionObserver {
    constructor(callback){observe=callback}
    observe(target){seen.add(target)}
    unobserve(target){seen.delete(target)}
  }
  const document={
    documentElement:{classList:{add:name=>classes.add(name)}},
    addEventListener(event,fn){assert.equal(event,'DOMContentLoaded');ready=fn},
    querySelectorAll(){return [area]},
  };
  runInNewContext(source,{window:{IntersectionObserver},document,IntersectionObserver});
  ready();
  observe([{target:area,isIntersecting:false}]);
  assert.deepEqual([...classes],['defer-art']);
  assert.ok(seen.has(area));
  observe([{target:area,isIntersecting:true}]);
  assert.ok(classes.has('art-ready'));
  assert.equal(seen.size,0);
});

test('the production package has only Orbit pages and assets, preserving native links and call invites',t=>{
  const site=fileURLToPath(new URL('../../public',import.meta.url));
  const {dir,temp}=shipCopy(site,{apk:{version:'1.2.3'}},undefined,{pagesOnly:true});
  t.after(()=>rmSync(temp,{recursive:true,force:true}));
  const read=file=>readFileSync(join(dir,file),'utf8');
  const files=readdirSync(dir,{recursive:true,withFileTypes:true}).filter(entry=>entry.isFile());
  const allowed=new Set(pages.map(path=>join(dir,path,'index.html')));
  allowed.add(join(dir,'sitemap.xml'));
  assert.ok(read('sitemap.xml').includes('<loc>https://uplinkmessenger.com/plugins/</loc>'));
  for(const path of pages)allowed.add(join(dir,cardPath(path)));
  for(const file of files){
    const name=join(file.parentPath,file.name);
    assert.ok(allowed.has(name)||name.startsWith(join(dir,'design')+'/'),name);
  }
  for(const path of pages){
    const html=read(join(path,'index.html'));
    assert.ok(existsSync(join(dir,cardPath(path))),path);
    assert.ok(html.includes(`property="og:image" content="${cardImage(path)}"`),path);
    assert.ok(html.includes(`name="twitter:image" content="${cardImage(path)}"`),path);
    assert.ok(html.includes('href="/plugins/"'),path);
    assert.ok(html.includes('href="/calls/#call"'),path);
    assert.doesNotMatch(html,/class="pv-tick"/,path);
    assert.doesNotMatch(html,/\/preview\/|\/ideas\/|noindex|rd-switch/);
    for(const [,asset] of html.matchAll(/(?:src|href)="(\/design\/[^"#?]+)"/g)){
      assert.ok(existsSync(join(dir,asset)),asset);
    }
  }
  const home=read('index.html');
  assert.match(home,/data-frame="ribbon"/);
  assert.match(home,/href="\/design\/quiet.css"/);
  assert.match(home,/class="gt-night"/);
  assert.equal(count(home,'class="fx-symbol"'),6);
  assert.match(home,/data-cave="shelf" data-scene="night"/);
  assert.match(home,/id="core" class="rd-end furnace"/);
  assert.ok(home.indexOf('class="deep-art"')>home.indexOf('id="core"'));
  assert.match(home,/href="\/app\/"/);
  assert.match(home,/id="sdk"/);
  assert.match(home,/id="now">1\.2\.3/);
  assert.match(home,/location\.replace\('\/calls\/' \+ location.hash\)/);
  assert.ok(home.includes(original.match(/<title>.*?<\/title>/)[0]));
  assert.doesNotMatch(home,/id="call"|\/call\.js|class="sdk-sample"/);
  const calls=read('calls/index.html');
  assert.equal(count(calls,'src="/call.js"'),1);
  for(const key of original.match(/id="call-[a-z-]+"/g))assert.equal(count(calls,key),1,key);
  assert.equal(count(read('design/core.css'),'data:image/webp;base64,'),2);
});
