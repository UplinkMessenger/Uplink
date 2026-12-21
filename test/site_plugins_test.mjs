import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createPublicKey, ECDH, verify} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {canonical, listing, permissionLabel, readFile, sha256, signedRequest, submission} from '../apps/website/src/redesigns/public/plugin-market.mjs';

const plugin = {
  format:'ghost-plugin/1', id:'tickets', name:'Tickets', version:'1.0.0',
  tagline:'Ticket reminders', description:'Find tickets in messages.', developer:'maya',
  permissions:['sort'], icon:'iVBORw0KGgoAAA==', support:'tickets@example.org'
};
const options = {...plugin,notes:'Test note',list:false,webCode:'0'.repeat(32)};

test('the viewer represents the app’s optional built-in plugins', () => {
  const source = readFileSync(new URL('../docs/plugin-catalog.md',import.meta.url),'utf8');
  const viewer = readFileSync(new URL('../apps/website/src/redesigns/public/plugins.js',import.meta.url),'utf8');
  const optional = Array.from(source.matchAll(/^\| (\w+) \| [^|]+ \| Plugins \|/gm),m => m[1]);
  assert.ok(optional.length);
  assert.deepEqual(Array.from(viewer.matchAll(/^  \['(\w+)',/gm),m => m[1]).sort(),optional.sort());
});

test('canonical UTF-16 key order, array order, integer and depth limits', () => {
  assert.equal(canonical(JSON.parse('{"10":{"x":[3,2,1],"y":true},"2":2,"__proto__":0}')),
    '{"10":{"x":[3,2,1],"y":true},"2":2,"__proto__":0}');
  assert.throws(() => canonical({x:1.2}));
  assert.throws(() => canonical([[[[[[[[[]]]]]]]]]));
});

test('the author and PNG hashes are bound to the package, private data stays outside it',async () => {
  const file = new File([JSON.stringify(plugin)],'tickets.uplinkplugin');
  const shot = new File(['png bytes'],'shot.png',{type:'image/png'});
  const data = await submission(await readFile(file),[shot],{...options,developer:'luna'});
  assert.equal(data.list,'later');
  const bytes = Buffer.from(data.package,'base64');
  assert.equal(bytes.toString(),canonical({...plugin,developer:'luna',shots:[await sha256(await shot.arrayBuffer())]}));
  assert.equal(data.webCode,options.webCode);
  assert.equal(data.notes,options.notes);
  await assert.rejects(submission(plugin,Array(5).fill(shot),options));
  await assert.rejects(readFile(new File(['oops'],'bad.uplinkplugin')));
});

test('a browser signs the exact request words and UTF-8 bytes for the relay',async () => {
  const path = '/market/submissions';
  const {body,headers} = await signedRequest(path,{...options,notes:'café'});
  const sig = Buffer.from(headers['x-ghost-sig'],'base64');
  const compressed = Buffer.from(headers['x-ghost-key'],'base64');
  assert.equal(compressed.length,33);
  const point = ECDH.convertKey(compressed,'prime256v1');
  const key = createPublicKey({format:'jwk',key:{kty:'EC',crv:'P-256',
    x:point.subarray(1,33).toString('base64url'),y:point.subarray(33).toString('base64url')}});
  const sha = await sha256(body);
  assert.equal(headers['x-ghost-body-sha256'],sha);
  assert.equal(headers['x-ghost-body-length'],String(body.byteLength));
  const words = ['ghost-market v1','POST',path,headers['x-ghost-time'],sha].join('\n');
  assert.ok(verify('sha256',Buffer.from(words),{key,dsaEncoding:'ieee-p1363'},sig));
});

test('a published listing requires a matching approval and complete package hash', async t => {
  const bytes = Buffer.from(canonical(plugin));
  const sha = await sha256(bytes);
  const entry = {id:plugin.id,version:plugin.version,sha256:sha,size:bytes.length,
    approval:{v:2,plugin:plugin.id,version:plugin.version,sha256:sha,sig:'sig',key:'key'}};
  t.mock.method(globalThis,'fetch',async path => {
    assert.equal(path,'/market/packages/'+sha);
    return new Response(bytes);
  });
  assert.equal((await listing(entry)).developer,plugin.developer);
  await assert.rejects(listing({...entry,approval:null}));
  await assert.rejects(listing({...entry,version:'2.0.0'}));
  bytes[4] ^= 1;
  await assert.rejects(listing(entry),/hash mismatch/);
});

test('a visual plugin keeps its scoped permissions on upload and displays the operations',async () => {
  const source = {...plugin,format:'ghost-plugin/3',permissions:[
    {permission:'perm.composer.typing'},
    {permission:'perm.renderer.write',scope:{surfaces:['window.content'],operations:['particles','shake']}},
    {permission:'perm.theme.read',scope:{tokens:['accent']}},
  ]};
  const pack = await readFile(new File([JSON.stringify(source)],'visual.uplinkplugin'));
  const data = await submission(pack,[],options);
  const uploaded = JSON.parse(Buffer.from(data.package,'base64').toString());
  assert.deepEqual(uploaded.permissions,pack.permissions);
  assert.deepEqual(pack.permissions.map(permissionLabel), ['React to typing','Show particles · Shake window content','Read the accent color']);
});

test('a portable SDK plugin passes the browser envelope check', async () => {
  const pack = {...plugin,format:'uplink-plugin/1',permissions:['ui.tool'],rules:{tool:{slots:['workspace.menu'],lines:{Example:['Welcome']}}}};
  assert.deepEqual(await readFile(new File([JSON.stringify(pack)],'example.uplinkplugin')),pack);
  assert.deepEqual(['ui.tool','ui.card','sms.read'].map(permissionLabel),
    ['Open a local tool','Show cards below matching texts','Read eligible texts from unknown numbers']);
});
