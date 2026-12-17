// node site-src/redesigns/build.mjs [design id]
import {cpSync, existsSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {dirname, join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {concepts, screens} from './concepts.mjs';
import {render, pages} from './render.mjs';
import {gallery} from './gallery.mjs';
import {artPage} from './islands.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const project = join(here, '../..');
const pick = process.argv[2];
const selected = concepts.filter(d=>!pick || d.id===pick);
if(!selected.length) throw new Error('Choose '+concepts.map(d=>d.id).join(', '));
const out = join(project, 'build', pick ? 'site-'+pick : 'site-redesigns');
const site = join(project,'site');
const assets = join(out,'design');
const write = (path,s) => { mkdirSync(dirname(path),{recursive:true}); writeFileSync(path,s); };
cpSync(site,out,{recursive:true});
cpSync(join(here,'public'),assets,{recursive:true});
cpSync(join(project,'tool/design-studio/faces'),join(assets,'faces'),{recursive:true});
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
const motion = existsSync(join(assets,'motion/motion.js'));
// Saira and Inter are bundled. No font service is required for the redesigns.
const shared = readFileSync(join(site,'uplink.css'),'utf8');
write(join(assets,'base.css'), shared.replace(/@import url\(.*?\);/,''));
for(const d of selected) for(const path of pages) {
  const src = readFileSync(join(site,path,'index.html'),'utf8');
  const result=render(src,d,path,!pick,motion).replace('href="/uplink.css"', 'href="/design/base.css"');
  write(join(out,pick?'':'ideas/'+d.id,path,'index.html'),result);
}
if(!pick) {
  cpSync(join(here,'gallery.css'), join(out,'ideas/gallery.css'));
  if(existsSync(join(here,'thumbs')))cpSync(join(here,'thumbs'), join(out,'ideas/thumbs'), {recursive:true});
  write(join(out,'ideas/index.html'),gallery());
  write(join(out,'ideas/islands/index.html'),artPage());
}
console.log(`Built ${selected.length} designs × ${pages.length} pages in ${out}`);

