// Build the local Studio fixture with node apps/website/src/redesigns/flutter/build.mjs.
// Run this separately from the site build. Requires Playwright Chromium and cwebp.
const {chromium}=require('playwright');
const {spawn,execFileSync}=require('node:child_process');
const {mkdirSync,existsSync,symlinkSync,renameSync}=require('node:fs');
const {resolve}=require('node:path');

const root=resolve(__dirname,'../../../../..'), temp=resolve(root,'build/orbit-stills');
const out=resolve(__dirname,'../public/inside');
const port=process.env.TOUR_CAPTURE_PORT||'48271';
const host='http://127.0.0.1:'+port;
const fixture=resolve(temp,'fixture/design/app');
const app=resolve(root,'build/orbit-tour/web');
if(!existsSync(resolve(app,'main.dart.js')))throw Error('Build the Studio fixture first.');
mkdirSync(out,{recursive:true});
mkdirSync(resolve(temp,'fixture/design'),{recursive:true});
if(!existsSync(fixture))symlinkSync(app,fixture,'dir');
const server=spawn(process.execPath,['tool/serve-site.mjs',resolve(temp,'fixture'),port],{cwd:root,stdio:['ignore','pipe','inherit']});

async function shoot(){
  await new Promise((accept,reject)=>{
    server.on('exit',()=>reject(Error('Fixture server did not start')));
    server.stdout.once('data',accept);
  });
  const browser=await chromium.launch({channel:process.env.TOUR_BROWSER||undefined,args:['--enable-unsafe-swiftshader']});
  try {
    for(const [kind,width,height,scale] of [['desktop',1152,720,2],['phone',390,760,3]]){
      // Capture at the aspect ratio of each illustrated display.
      if(process.argv[2] && process.argv[2]!==kind)continue;
      const page=await browser.newPage({viewport:{width,height},deviceScaleFactor:scale,reducedMotion:'reduce'});
      await page.route('**/*',route=>route.request().url().startsWith(host+'/')?route.continue():route.abort());
      page.on('pageerror',event=>console.error(event.message.slice(0,160)));
      await page.addInitScript(()=>window.addEventListener('message',event=>{
        if(event.origin===location.origin && event.data?.tourReady)document.body.dataset.ready='yes';
      }));
      for(const view of ['messages','spaces','voice','files']){
        await page.goto(host+'/design/app/?view='+view);
        await page.locator('body[data-ready=yes]').waitFor({state:'attached',timeout:60000});
        await page.evaluate(()=>document.fonts.ready);
        // Wait for the Flutter route transition, the local portraits and the cover image.
        await page.waitForTimeout(1600);
        const name=kind+'-'+view;
        const file=resolve(temp,name+'.png');
        await page.screenshot({path:file,scale:'device'});
        execFileSync('cwebp',['-quiet','-lossless','-z','6',file,'-o',resolve(temp,name+'.webp')]);
        renameSync(resolve(temp,name+'.webp'),resolve(out,name+'.webp'));
        console.log(name,width*scale,height*scale);
      }
      await page.close();
    }
  } finally {await browser.close();}
}
shoot().finally(()=>server.kill()).catch(error=>{console.error(error);process.exitCode=1});
