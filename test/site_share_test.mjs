import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readdirSync,readFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {join} from 'node:path';
import {createHash} from 'node:crypto';
import {cardImage,cardPath,redirects} from '../tool/lib/share_images.mjs';
import {cards} from '../apps/website/src/share/catalog.mjs';

const site=fileURLToPath(new URL('../apps/website/public/',import.meta.url));
const pages=new Map(readdirSync(site,{recursive:true})
  .filter(file=>file==='index.html'||file.endsWith('/index.html'))
  .map(file=>['/'+file.slice(0,-'index.html'.length),join(site,file)]));
pages.set('/app/',new URL('../web/index.html',import.meta.url));
pages.set('/app/admin/',new URL('../apps/admin/web/index.html',import.meta.url));

test('every site and app entry point has one Open Graph and large Twitter preview',t=>{
  assert.deepEqual(new Set(cards.flatMap(c=>[c.path,...c.aliases])),new Set(pages.keys()));
  for(const [path,file] of pages){
    const head=readFileSync(file,'utf8').split('</head>')[0];
    const fields=[...head.matchAll(/<meta (?:property|name)="([^"]+)" content="([^"]*)"/g)];
    const value=name=>{
      const matches=fields.filter(m=>m[1]===name);
      assert.equal(matches.length,1,path+' '+name);
      assert.ok(matches[0][2],path+' '+name);
      return matches[0][2];
    };
    const image=cardImage(path);
    assert.equal(value('og:image'),image,path);
    assert.equal(value('twitter:image'),image,path);
    assert.equal(value('og:image:type'),'image/jpeg',path);
    assert.equal(value('og:image:width'),'1200',path);
    assert.equal(value('og:image:height'),'630',path);
    assert.equal(value('twitter:card'),'summary_large_image',path);
    assert.equal(value('twitter:image:alt'),value('og:image:alt'),path);
    assert.ok(!head.includes('/art/space/og.jpg'),path);
    if(redirects[path])assert.ok(head.includes('url='+redirects[path]),path);
    for(const [,data] of head.matchAll(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/g)){
      for(const item of JSON.parse(data)['@graph']??[]){
        if(item['@type']==='TechArticle')assert.equal(item.image,image,path);
      }
    }
  }
  t.diagnostic(pages.size+' addresses including '+Object.keys(redirects).length+' aliases');
});

test('the gallery and website use the same distinct 1200 × 630 JPEGs',t=>{
  const hashes=new Set();
  let largest=0;
  for(const card of cards){
    assert.equal('/art/orbit/'+card.file,cardPath(card.path));
    const data=readFileSync(join(site,cardPath(card.path)));
    largest=Math.max(largest,data.length);
    assert.ok(data.length<500000,card.file);
    assert.equal(data.readUInt16BE(0),0xffd8,card.file);
    // Skip JPEG metadata and quantization tables to find the frame header.
    let i=2;
    while(i<data.length&&![0xffc0,0xffc2].includes(data.readUInt16BE(i))){
      i+=2+data.readUInt16BE(i+2);
    }
    assert.ok(i<data.length,card.file);
    assert.equal(data.readUInt16BE(i+5),630,card.file);
    assert.equal(data.readUInt16BE(i+7),1200,card.file);
    const hash=createHash('sha256').update(data).digest('hex');
    assert.ok(!hashes.has(hash),card.file);
    hashes.add(hash);
  }
  t.diagnostic(cards.length+' images, largest '+largest+' bytes');
});

test('personal sharing pages use generic cards and keep their original link',()=>{
  for(const path of ['/pair/','/add/','/d/','/join/','/c/']){
    assert.equal(cardImage(path+'?id=example#example'),cardImage(path));
    const head=readFileSync(pages.get(path),'utf8').split('</head>')[0];
    assert.doesNotMatch(head,/property="og:url"/);
    assert.match(head,/content="noindex"/);
  }
});
