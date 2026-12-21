import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFile, submission} from './public/plugin-market.mjs';

// The installable packages live in team-plugins. Keep these wire fixtures
// independent of both the production registry and an adjacent checkout.
const declarations = [
  ['vault', 'Vault', '0.14.5'],
  ['drop', 'Drop', '0.14.6'],
  ['sharelocation', 'Share Location', '0.14.6'],
];
for (const [id, name, minApp] of declarations) {
  test(`the ${id} upload preserves the exact reviewed bytes and rejects extensions`, async () => {
    const source = Buffer.from(JSON.stringify({
      description: 'Example core plugin', developer: 'maya', format: 'ghost-plugin/4',
      icon: 'iVBORw0KGgoAAA==', id, minApp, name, permissions: ['core.' + id],
      rules: {core: id}, support: 'maya@example.org', tagline: name, version: '1.0.0',
    }));
    const pack = await readFile(new Blob([source]));
    const upload = await submission(pack, [], pack);
    assert.deepEqual(Buffer.from(upload.package, 'base64'), source);
    for (const change of [
      {id: 'unknown'}, {name: 'Other'}, {minApp: '0.0.1'}, {permissions: ['core.other']},
      {settings: []}, {links: []}, {permissions: []}, {rules: {core: id, action: 'copy'}}, {format: 'ghost-plugin/1'},
    ]) {
      await assert.rejects(readFile(new Blob([JSON.stringify({...pack, ...change})])));
    }
  });
}
