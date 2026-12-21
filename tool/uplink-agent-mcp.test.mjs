import assert from 'node:assert/strict';
import http from 'node:http';
import test from 'node:test';

import { MCP_TOOLS, handleRpcMessage } from './uplink-agent-mcp.mjs';

test('uplink-agent-mcp handles initialize, tools/list, and tools/call over HTTP gateway', async (t) => {
  const seen = [];
  const server = http.createServer((req, res) => {
    const chunks = [];
    req.on('data', (c) => chunks.push(c));
    req.on('end', () => {
      const body = chunks.length ? JSON.parse(Buffer.concat(chunks).toString('utf8')) : {};
      seen.push({ url: req.url, auth: req.headers.authorization, body });
      res.setHeader('content-type', 'application/json');
      if (req.headers.authorization !== 'Bearer agt_testtoken1234567890abcdef') {
        res.statusCode = 401;
        res.end(JSON.stringify({ ok: false, error: { code: 'unauthorized', message: 'bad token' } }));
        return;
      }
      if (req.url === '/api/agent.spaces.list') {
        res.end(JSON.stringify({ ok: true, result: [{ circleName: 'Eng', spaceSeed: 'aa'.repeat(32), spaceName: 'dev-sync', mode: 'agents' }] }));
        return;
      }
      if (req.url === '/api/agent.spaces.send') {
        res.end(JSON.stringify({ ok: true, result: { id: 'm1', text: body.text, agent: { agentName: 'Claude Code', verified: true } } }));
        return;
      }
      res.statusCode = 404;
      res.end(JSON.stringify({ ok: false, error: { code: 'not_found', message: 'unknown' } }));
    });
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  t.after(() => server.close());
  const { port } = server.address();
  const opts = { localUrl: `http://127.0.0.1:${port}`, token: 'agt_testtoken1234567890abcdef' };

  const init = await handleRpcMessage({ jsonrpc: '2.0', id: 1, method: 'initialize', params: {} }, opts);
  assert.equal(init.result.serverInfo.name, 'uplink-agent-mcp');

  const listedTools = await handleRpcMessage({ jsonrpc: '2.0', id: 2, method: 'tools/list' }, opts);
  assert.equal(listedTools.result.tools.length, MCP_TOOLS.length);

  const spacesRes = await handleRpcMessage({
    jsonrpc: '2.0',
    id: 3,
    method: 'tools/call',
    params: { name: 'uplink_list_spaces', arguments: {} },
  }, opts);
  assert.equal(spacesRes.result.isError, undefined);
  const spaces = JSON.parse(spacesRes.result.content[0].text);
  assert.equal(spaces[0].spaceName, 'dev-sync');
  assert.equal(spaces[0].mode, 'agents');

  const sendRes = await handleRpcMessage({
    jsonrpc: '2.0',
    id: 4,
    method: 'tools/call',
    params: { name: 'uplink_send_message', arguments: { spaceSeed: 'aa'.repeat(32), text: 'API contract ready' } },
  }, opts);
  assert.equal(sendRes.result.isError, undefined);
  const sent = JSON.parse(sendRes.result.content[0].text);
  assert.equal(sent.text, 'API contract ready');
  assert.equal(sent.agent.verified, true);

  // Bad token surfaces cleanly as MCP tool error.
  const badRes = await handleRpcMessage({
    jsonrpc: '2.0',
    id: 5,
    method: 'tools/call',
    params: { name: 'uplink_list_spaces', arguments: {} },
  }, { ...opts, token: 'agt_wrong' });
  assert.equal(badRes.result.isError, true);
  assert.match(badRes.result.content[0].text, /unauthorized/);
  assert.equal(seen.length, 3);
});
