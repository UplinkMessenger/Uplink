// Serve only the preview and its artwork on this machine.
import {createServer} from 'node:http';
import {readFile} from 'node:fs/promises';
import {crc32} from 'node:zlib';
import {extname} from 'node:path';
const dir=new URL('../../tool/art/cosmetics/crystal-valley/',import.meta.url);
const files=new Set(['index.html','font.css','OFL.txt','preview.js','preview.css','design.png','avatar.apng','frame.apng','nameplate.apng']);
for (const folder of ['frames','decorations','nameplates'])
  for (const ext of ['png','webp']) files.add('flutter/'+folder+'/crystal-valley.'+ext);
const shared=new Set(['apps/website/public/art/uplink-logo.webp','assets/art/profile-panorama.webp']);
const mime={'.html':'text/html;charset=utf-8','.css':'text/css','.js':'text/javascript','.apng':'image/apng','.png':'image/png','.webp':'image/webp','.txt':'text/plain'};

// Let the browser render the APNG natively even at half speed. Only change
// the frame delays and checksums in this response. Masters never change.
function slow(bytes) {
  for(let p=8;p+12<=bytes.length;) {
    const end=p+8+bytes.readUInt32BE(p);
    if(bytes.toString('ascii',p+4,p+8)==='fcTL') {
      bytes.writeUInt16BE(2*bytes.readUInt16BE(p+28),p+28);
      bytes.writeUInt32BE(crc32(bytes.subarray(p+4,end)),end);
    }
    p=end+4;
  }
}
createServer(async (req,res)=>{
  const {pathname,searchParams}=new URL(req.url,'http://localhost');
  const name=pathname.slice(1)||'index.html';
  if(!['GET','HEAD'].includes(req.method)||(!files.has(name)&&!shared.has(name))) return res.writeHead(404).end();
  try {
    const data=await readFile(new URL(shared.has(name)?'../../../../'+(name.startsWith('assets/')?'apps/uplink/':'')+name:name,dir));
    if(name.endsWith('.apng')&&searchParams.has('slow')) slow(data);
    res.writeHead(200,{'Content-Type':mime[extname(name)],'Content-Length':data.length,'Cache-Control':'no-cache'});
    res.end(data);
  } catch { res.writeHead(404).end(); }
}).listen(Number(process.argv[2]||47831),'127.0.0.1',function(){
  console.log('Crystal Valley preview at http://127.0.0.1:'+this.address().port+'/');
});
