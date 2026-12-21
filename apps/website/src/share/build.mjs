// Render browser artwork without contacting the production site. See README.md.
import {createRequire} from 'node:module';
import {existsSync,mkdirSync,readFileSync,writeFileSync,copyFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {basename,join} from 'node:path';
import {cards} from './catalog.mjs';

const home=fileURLToPath(new URL('../../../../',import.meta.url));
const out=join(home,'build/link-cards');
const assets=join(home,'apps/website/public/art/orbit');
const path=join(out,'images');
mkdirSync(path,{recursive:true});
if(!process.argv.includes('--gallery')){
  const {chromium}=createRequire(import.meta.url)('playwright');
  const mac='/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
  const executablePath=process.env.CHROME_PATH||(existsSync(mac)?mac:undefined);
  const browser=await chromium.launch({headless:true,executablePath});
  try{
    const page=await browser.newPage({viewport:{width:1200,height:630},deviceScaleFactor:1});
    await page.route(/^https?:/,r=>r.abort());
    page.on('pageerror',e=>console.error(e.message));
    await page.goto(new URL('card.html',import.meta.url).href);
    const selection=process.argv.slice(2).filter(a=>!a.startsWith('--'));
    let minSize=Infinity,n=0;
    const problems=[];
    for(const c of cards){
      if(selection.length&&!selection.includes(c.path)&&!selection.includes(c.group))continue;
      try{
        const size=await page.evaluate(data=>paint(data),c);
        minSize=Math.min(minSize,size);
        const jpg=await page.screenshot({type:'jpeg',quality:92});
        writeFileSync(join(path,c.file),jpg);
        if(++n%25===0)console.log('Rendered',n);
      }catch(e){problems.push([c.path,e.message.slice(0,170)])}
    }
    if(problems.length)throw Error(JSON.stringify(problems));
    if(!n)throw Error('No routes matched');
    console.log('Rendered',n,'cards. Smallest headline',minSize,'px');
    if(process.argv.includes('--write')){
      if(n!==cards.length)throw Error('Only write the complete set');
      mkdirSync(assets,{recursive:true});
      for(const c of cards)copyFileSync(join(path,c.file),join(assets,c.file));
    }
  }finally{await browser.close()}
}else{
  for(const c of cards)copyFileSync(join(assets,c.file),join(path,c.file));
}
const template=new URL('gallery.html',import.meta.url);
const ui=join(out,'ui');
mkdirSync(ui,{recursive:true});
for(const asset of ['apps/website/public/art/uplink-logo.webp','apps/website/public/fonts/OFL-Inter.txt',
  ...['InterVariable-latin.woff2','Saira-BlackItalic.woff2','OFL-Saira.txt'].map(f=>'apps/website/src/redesigns/public/'+f)]){
  copyFileSync(join(home,asset),join(ui,basename(asset)));
}
const shown=cards.filter(c=>existsSync(join(path,c.file)));
writeFileSync(join(out,'index.html'),readFileSync(template,'utf8').replace('__CARDS__',()=>JSON.stringify(shown).replaceAll('<','\\u003c')));
