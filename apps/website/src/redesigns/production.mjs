import {cpSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {dirname, join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {concepts} from './concepts.mjs';
import {frames,headerChat} from './orbit.mjs';
import {render,pages} from './render.mjs';
import {cardPath} from '../../../../tool/lib/share_images.mjs';

const here=dirname(fileURLToPath(import.meta.url));
const project=join(here,'../../../..');

export function writeDesignAssets(site,assets){
  const write=writeFileSync;
  cpSync(join(here,'public'),assets,{recursive:true});
  // Give the cave a self-contained first paint, even if a full-size WebP fails.
  const coreCss=readFileSync(join(here,'public/core.css'),'utf8');
  write(join(assets,'core.css'),coreCss.replace(/url\(fallback\/(chasm|vault)-preview\.webp\)/g,(_,name)=>{
    const compact=readFileSync(join(here,'fallback',name+'-preview.webp'));
    return 'url(data:image/webp;base64,'+compact.toString('base64')+')';
  }));
  cpSync(join(project,'tool/design-studio/faces'),join(assets,'faces'),{recursive:true});
  // Saira and Inter are bundled. No font service is required for the redesigns.
  const shared = readFileSync(join(site,'uplink.css'),'utf8');
  write(join(assets,'base.css'), shared.replace(/@import url\(.*?\);/,''));
  // Keep the original mock stage styling without loading the old accordion.
  const stages=readFileSync(join(site,'mock/features.css'),'utf8');
  const firstStage=stages.indexOf('/* === 2. The stages');
  if(firstStage<0)throw Error('Missing walkthrough styles');
  write(join(assets,'cave-stages.css'),stages.slice(firstStage));
  // Use the same preset as the Flutter fixture. Scope its declarations to
  // these six mocks, leaving the rest of the site's theme switch alone.
  const appCss=readFileSync(join(project,'assets/css/app.css'),'utf8');
  const preset=appCss.match(/:root[^\n]*\[data-theme-preset='orbit'\]\s*\{([^}]+)\}/)?.[1];
  if(!preset?.includes('--glacier-gray-1:')||!preset.includes('--app-accent:'))throw Error('Missing Orbit app preset');
  write(join(assets,'orbit-preset.css'),`#features[data-cave] .ft-stage {${preset}}\n`);
  write(join(assets,'header-chat.js'),headerChat(readFileSync(join(site,'hero-chat.js'),'utf8')));
}

// Render the selected Orbit pages directly from the website templates.
// No preview URLs, gallery controls, development scripts or noindex tags.
export function buildOrbit(site,out){
  const orbit={...concepts.find(d=>d.id==='orbit'),quiet:true};
  const frame=frames.find(f=>f.id==='ribbon');
  const home=readFileSync(join(site,'index.html'),'utf8');
  const start=home.indexOf('<div class="pv-tone" style="--ac:74,222,128"><section id="call"');
  const end=home.indexOf('<!-- The newsletter',start);
  if(!frame||start<0||end<=start)throw Error('Missing Orbit frame or call controls');
  const call=home.slice(start,end).replace('autocomplete="nickname"','autocomplete="off" data-1p-ignore data-lpignore="true"');
  writeDesignAssets(site,join(out,'design'));
  cpSync(join(site,'sitemap.xml'),join(out,'sitemap.xml'));
  for(const path of pages){
    // A pages-only release starts with an empty folder. Include each page's
    // own social image without replacing the book, docs or invite artwork.
    const card=cardPath(path);
    cpSync(join(site,card),join(out,card));
    const src=readFileSync(join(site,path,'index.html'),'utf8');
    let html=render(src,orbit,path,'publish',true,path==='/'?frame:null)
      .replace('href="/uplink.css"', 'href="/design/base.css"');
    if(path==='/calls/'){
      html=html.replace('<nav class="pv-pager"',()=>call+'<nav class="pv-pager"')
        .replace('</body>','<script src="/hero-automod.js" defer></script>\n<script type="module" src="/call.js"></script></body>');
      if(!html.includes('id="call-start"'))throw Error('Missing browser call on '+path);
    }
    if(path==='/'){
      // Old invite URLs use a fragment. Keep the code on the same origin
      // and out of server requests when moving them to the voice page.
      html=html.replace('<head>',`<head>
<script>
  function followCallInvite() {
    if (/^#call(?:=|$)/i.test(location.hash)) location.replace('/calls/' + location.hash);
  }
  followCallInvite();
  addEventListener('hashchange', followCallInvite);
</script>`);
    }
    if(/\/ideas\/|\/preview\/|noindex|rd-switch/.test(html))throw Error('Review content in '+path);
    mkdirSync(join(out,path),{recursive:true});
    writeFileSync(join(out,path,'index.html'),html);
  }
}
