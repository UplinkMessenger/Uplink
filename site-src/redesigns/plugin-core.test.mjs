import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {readFile,submission} from './public/plugin-market.mjs';

for(const id of ['vault','drop','sharelocation']) test('the '+id+' upload preserves the exact reviewed bytes and rejects extensions',async()=>{
  const source=readFileSync(new URL('../../plugins/'+id+'/'+id+'.uplinkplugin',import.meta.url));
  const pack=await readFile(new Blob([source]));
  const upload=await submission(pack,[],pack);
  assert.deepEqual(Buffer.from(upload.package,'base64'),source);
  for(const change of [{id:'unknown'},{name:'Other'},{permissions:['core.other']},{settings:[]},{permissions:[]},{rules:{core:'vault',action:'copy'}},{format:'ghost-plugin/1'}]){
    await assert.rejects(readFile(new Blob([JSON.stringify({...pack,...change})])));
  }
});
