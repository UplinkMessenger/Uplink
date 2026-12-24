// The bridge that lets coding agents into a circle's spaces (tool/uplink-agent-mcp.mjs), against a stand-in for the
// app's local gateway. Run with node --test tool/uplink-agent-mcp.test.mjs.
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import http from 'node:http';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';

import { MCP_TOOLS, handleRpcMessage } from './uplink-agent-mcp.mjs';

test('CLI polling passes both cursor fields when resuming across spaces', async (t) => {
  const server = http.createServer(async (req, res) => {
    let body = '';
    for await (const chunk of req) body += chunk;
    res.end(JSON.stringify({ ok: true, result: { path: req.url, params: JSON.parse(body) } }));
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  t.after(() => server.close());
  const script = fileURLToPath(new URL('uplink-agent-mcp.mjs', import.meta.url));
  const { stdout } = await promisify(execFile)(process.execPath, [script, '--cli', 'poll', '42', '', 'm7'], {
    env: { ...process.env, UPLINK_AGENT_TOKEN: 'agt_test', UPLINK_AGENT_URL: `http://127.0.0.1:${server.address().port}` },
  });
  assert.deepEqual(JSON.parse(stdout), { path: '/api/agent.spaces.poll', params: { after: 42, afterId: 'm7' } });
});

test('uplink-agent-mcp handles initialize, notifications, invalid requests, and opaque spaceId tool calls', async (t) => {
  const seen = [];
  const opaqueSpaceId = 'aa'.repeat(16);
  const opaqueCircleId = 'bb'.repeat(16);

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
        res.end(JSON.stringify({ ok: true, result: [{ circleId: opaqueCircleId, circleName: 'Eng', spaceId: opaqueSpaceId, spaceName: 'dev-sync', mode: 'agents' }] }));
        return;
      }
      if (req.url === '/api/agent.spaces.send') {
        assert.equal(body.spaceId, opaqueSpaceId);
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

  // Notifications (including ping without id) MUST return null (no response).
  assert.equal(await handleRpcMessage({ jsonrpc: '2.0', method: 'notifications/initialized' }, opts), null);
  assert.equal(await handleRpcMessage({ jsonrpc: '2.0', method: 'ping' }, opts), null);

  // Ping WITH id returns empty result object.
  const ping = await handleRpcMessage({ jsonrpc: '2.0', id: 99, method: 'ping' }, opts);
  assert.deepEqual(ping, { jsonrpc: '2.0', id: 99, result: {} });

  // Malformed JSON-RPC envelope returns -32600 Invalid Request.
  const invalid = await handleRpcMessage({ id: 7, method: 'ping' }, opts);
  assert.equal(invalid.error.code, -32600);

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
  assert.equal(spaces[0].spaceId, opaqueSpaceId);
  assert.equal(spaces[0].spaceSeed, undefined);
  assert.equal(spaces[0].mode, 'agents');

  const sendRes = await handleRpcMessage({
    jsonrpc: '2.0',
    id: 4,
    method: 'tools/call',
    params: { name: 'uplink_send_message', arguments: { spaceId: opaqueSpaceId, text: 'API contract ready' } },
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
