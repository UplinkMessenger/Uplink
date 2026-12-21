// node apps/website/src/redesigns/build.mjs [design id]
import {cpSync, existsSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {dirname, join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {concepts, screens} from './concepts.mjs';
import {render, pages} from './render.mjs';
import {gallery} from './gallery.mjs';
import {artPage} from './islands.mjs';
import {frames,frameGallery} from './orbit.mjs';
import {buildOrbit,writeDesignAssets} from './production.mjs';
import {intros} from './intro.mjs';
import {tours} from './tours.mjs';
import {letters} from './letters.mjs';
import {caverns} from './cavern.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const project = join(here, '../../../..');
const pick = process.argv[2];
const selected = concepts.filter(d=>!pick || d.id===pick);
if(!selected.length) throw new Error('Choose '+concepts.map(d=>d.id).join(', '));
const out = join(project, 'build', pick ? 'site-'+pick : 'site-redesigns');
const site = join(project,'apps/website/public');
const assets = join(out,'design');
const write = (path,s) => {
  mkdirSync(dirname(path),{recursive:true});
  if(!pick && path.endsWith('.html')) s=s.replace('</body>','<script src="/ideas/reload.js"></script></body>');
  writeFileSync(path,s);
};
cpSync(site,out,{recursive:true});
if(pick==='orbit'){
  buildOrbit(site,out);
  console.log('Built Orbit in '+out);
  process.exit(0);
}
writeDesignAssets(site,assets);
for(const [,,img] of Object.values(screens)){
  for(const mode of ['dark','light']){
    const name=img+'-'+mode+'.png';
    cpSync(join(project,'test/shots',name),join(assets,'screens',name));
  }
}
for(const sound of ['applause','drumroll','tada','boing','ding']){
  cpSync(join(project,'assets/soundboard',sound+'.wav'),join(assets,sound+'.wav'));
}
// Base site functions independently of the optional entrance and closing effects.
const kit = process.env.UPLINK_MOTION_ASSETS;
if(kit) for(const f of ['motion/motion.css','motion/motion.js','moments/moments.js','moments/lib.js',
  'moments/letters-assemble/moment.js','moments/letters-assemble/moment.css']) cpSync(join(kit,f),join(assets,f));
const motion = existsSync(join(assets,'motion/motion.js')) && existsSync(join(assets,'moments/moments.js'));
for(const d of selected) for(const path of pages) {
  const src = readFileSync(join(site,path,'index.html'),'utf8');
  const result=render(src,d,path,!pick,motion).replace('href="/uplink.css"', 'href="/design/base.css"');
  write(join(out,pick?'':'ideas/'+d.id,path,'index.html'),result);
}
if(!pick) {
  const orbit=concepts.find(d=>d.id==='orbit');
  const home=readFileSync(join(site,'index.html'),'utf8');
  const islandChat=frames.find(frame=>frame.id==='ribbon');
  for(const path of pages){
    const src=readFileSync(join(site,path,'index.html'),'utf8');
    const page=render(src,orbit,path,'preview',motion,path==='/'?islandChat:null);
    write(join(out,'preview',path,'index.html'),page.replace('href="/uplink.css"','href="/design/base.css"'));
    const quiet=render(src,{...orbit,quiet:true},path,'preview',motion,path==='/'?islandChat:null);
    write(join(out,'preview/quiet',path,'index.html'),quiet.replace('href="/uplink.css"','href="/design/base.css"'));
  }
  for(const introDesign of intros){
    const page=render(home,{...orbit,introDesign},'/','preview',motion,islandChat);
    write(join(out,'preview',introDesign.id,'index.html'),page.replace('href="/uplink.css"','href="/design/base.css"'));
  }
  for(const tourDesign of tours){
    const page=render(home,{...orbit,tourDesign},'/','preview',motion,islandChat);
    write(join(out,'preview','tour-'+tourDesign.id,'index.html'),page.replace('href="/uplink.css"','href="/design/base.css"'));
  }
  for(const letterDesign of letters){
    const page=render(home,{...orbit,letterDesign},'/','preview',motion,islandChat);
    write(join(out,'preview','news-'+letterDesign.id,'index.html'),page.replace('href="/uplink.css"','href="/design/base.css"'));
  }
  for(const caveDesign of caverns){
    const page=render(home,{...orbit,caveDesign},'/','preview',motion,islandChat);
    write(join(out,'preview','features-'+caveDesign.id,'index.html'),page.replace('href="/uplink.css"','href="/design/base.css"'));
  }
  for(const frame of frames){
    const page=render(home,orbit,'/',true,motion,frame).replace('href="/uplink.css"', 'href="/design/base.css"');
    write(join(out,frame.url,'index.html'),page);
  }
  write(join(out,'ideas/orbit/frames/index.html'),frameGallery());
  if(existsSync(join(here,'frames'))) cpSync(join(here,'frames'),join(out,'ideas/orbit/frames'),{recursive:true});
  cpSync(join(here,'reload.js'),join(out,'ideas/reload.js'));
  cpSync(join(here,'gallery.css'), join(out,'ideas/gallery.css'));
  if(existsSync(join(here,'thumbs')))cpSync(join(here,'thumbs'), join(out,'ideas/thumbs'), {recursive:true});
  write(join(out,'ideas/index.html'),gallery());
  write(join(out,'ideas/islands/index.html'),artPage());
  write(join(out,'ideas/revision.txt'),String(Date.now()));
}
console.log(`Built ${selected.length} designs × ${pages.length} pages in ${out}`);
