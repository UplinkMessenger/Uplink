#!/usr/bin/env node
/**
 * Uplink Delegated Agent MCP server & CLI.
 *
 * Connects any MCP-capable coding agent (Claude Code, Codex, Cursor, Antigravity, etc.)
 * to Uplink's scoped agent gateway (Settings › Agents) so agents can coordinate in
 * `agents`-only and `mixed` Circle spaces while remaining strictly blocked from
 * `human`-only spaces.
 *
 * Environment variables:
 *   UPLINK_AGENT_TOKEN   Scoped agent bearer token (`agt_…`) from Settings › Agents
 *   UPLINK_AGENT_URL     Local HTTP gateway URL (default: http://127.0.0.1:8765)
 *   UPLINK_AGENT_REMOTE  Optional remote relay connection string (`ghostapi1:…`)
 *   UPLINK_RELAY         Optional relay URL (default: wss://satellite.im/relay)
 *
 * Modes:
 *   Default (no --cli): runs as an MCP JSON-RPC 2.0 server over stdio.
 *   CLI mode:
 *     node tool/uplink-agent-mcp.mjs --cli me
 *     node tool/uplink-agent-mcp.mjs --cli list
 *     node tool/uplink-agent-mcp.mjs --cli read <spaceSeed> [limit]
 *     node tool/uplink-agent-mcp.mjs --cli poll [afterMs] [spaceSeed]
 *     node tool/uplink-agent-mcp.mjs --cli send <spaceSeed> <text>
 */
import { createCipheriv, createDecipheriv, createHmac, randomBytes } from 'node:crypto';
import { createInterface } from 'node:readline';

const AGENT_TOKEN = process.env.UPLINK_AGENT_TOKEN ?? '';
const LOCAL_URL = (process.env.UPLINK_AGENT_URL ?? 'http://127.0.0.1:8765').replace(/\/$/, '');
const REMOTE_CONN = process.env.UPLINK_AGENT_REMOTE ?? '';
const RELAY_URL = process.env.UPLINK_RELAY ?? 'wss://satellite.im/relay';

// --- E2E remote relay transport (matches lib/api/seal.dart & tool/ghost-api.mjs) ---
const hmac = (key, data) => createHmac('sha256', key).update(data).digest();
const hkdf = (salt, ikm, info) => hmac(hmac(salt, ikm), Buffer.concat([Buffer.from(info), Buffer.from([1])]));
const aad = Buffer.from('ghost-api-v1');

function keysOf(connection) {
  const m = /^ghostapi1:([0-9a-f]{64})$/.exec(connection.trim());
  if (!m) throw new Error('Invalid UPLINK_AGENT_REMOTE: expected ghostapi1:<64 hex>.');
  const secret = Buffer.from(m[1], 'hex');
  const salt = Buffer.from('ghost-api v1');
  return {
    channel: hkdf(salt, secret, 'relay channel').subarray(0, 16).toString('hex'),
    token: hkdf(salt, secret, 'relay token').toString('hex'),
    key: hkdf(salt, secret, 'seal key'),
  };
}

function seal(key, clear) {
  const nonce = randomBytes(12);
  const c = createCipheriv('aes-256-gcm', key, nonce);
  c.setAAD(aad);
  return Buffer.concat([nonce, c.update(clear), c.final(), c.getAuthTag()]);
}

function open(key, sealed) {
  const b = Buffer.from(sealed);
  if (b.length < 28) return null;
  try {
    const d = createDecipheriv('aes-256-gcm', key, b.subarray(0, 12));
    d.setAAD(aad);
    d.setAuthTag(b.subarray(b.length - 16));
    return Buffer.concat([d.update(b.subarray(12, b.length - 16)), d.final()]);
  } catch {
    return null;
  }
}

export async function callUplink(method, params = {}, opts = {}) {
  const token = opts.token ?? AGENT_TOKEN;
  const localUrl = (opts.localUrl ?? LOCAL_URL).replace(/\/$/, '');
  const remoteConn = opts.remoteConn ?? REMOTE_CONN;
  const relayUrl = opts.relayUrl ?? RELAY_URL;
  if (!token) throw new Error('UPLINK_AGENT_TOKEN is required (create a delegated agent in Uplink Settings › Agents).');

  if (remoteConn) {
    const k = keysOf(remoteConn);
    return new Promise((resolve, reject) => {
      const ws = new WebSocket(`${relayUrl}/${k.channel}`);
      ws.binaryType = 'arraybuffer';
      const id = Math.floor(Math.random() * 1e9);
      let sent = false;
      let timer = setTimeout(() => {
        ws.close();
        reject(new Error('Uplink app did not answer on the relay within 20s.'));
      }, 20000);
      const sendReq = () => {
        if (sent) return;
        sent = true;
        clearTimeout(timer);
        timer = setTimeout(() => {
          ws.close();
          reject(new Error('Uplink API timed out after 60s.'));
        }, 60000);
        ws.send(seal(k.key, Buffer.from(JSON.stringify({ id, method, params, agentToken: token }))));
      };
      ws.onopen = () => ws.send(JSON.stringify({ auth: k.token, role: 'desk' }));
      ws.onmessage = (e) => {
        if (typeof e.data === 'string') {
          const m = JSON.parse(e.data);
          if (m.ok === false) {
            clearTimeout(timer);
            ws.close();
            reject(new Error(`Relay refused link: ${m.err ?? 'unknown'}`));
          } else if (m.peer === true) {
            sendReq();
          } else if (m.dropped) {
            clearTimeout(timer);
            ws.close();
            reject(new Error('Uplink app disconnected before answering.'));
          }
          return;
        }
        const clear = open(k.key, e.data);
        if (!clear) return;
        const answer = JSON.parse(clear.toString('utf8'));
        if (answer.id !== id) return;
        clearTimeout(timer);
        ws.close();
        if (!answer.ok) reject(new Error(`${answer.error?.code ?? 'error'}: ${answer.error?.message ?? 'request failed'}`));
        else resolve(answer.result);
      };
      ws.onerror = () => {
        clearTimeout(timer);
        reject(new Error(`Could not connect to relay at ${relayUrl}.`));
      };
    });
  }

  const res = await fetch(`${localUrl}/api/${encodeURIComponent(method)}`, {
    method: 'POST',
    headers: {
      authorization: `Bearer ${token}`,
      'content-type': 'application/json',
    },
    body: JSON.stringify(params),
  });
  const body = await res.json();
  if (!body.ok) {
    throw new Error(`${body.error?.code ?? 'error'}: ${body.error?.message ?? `HTTP ${res.status}`}`);
  }
  return body.result;
}

export const MCP_TOOLS = [
  {
    name: 'uplink_agent_info',
    description: 'Return this delegated agent\'s identity, delegating human, scope, and number of accessible Circle spaces.',
    inputSchema: { type: 'object', properties: {}, additionalProperties: false },
  },
  {
    name: 'uplink_list_spaces',
    description: 'List Circle spaces this agent can access (only mixed and agents-only spaces; human-only spaces are never visible).',
    inputSchema: { type: 'object', properties: {}, additionalProperties: false },
  },
  {
    name: 'uplink_read_messages',
    description: 'Read recent messages from an authorized mixed or agents-only Circle space.',
    inputSchema: {
      type: 'object',
      properties: {
        spaceSeed: { type: 'string', description: 'Space seed from uplink_list_spaces.' },
        circleSeed: { type: 'string', description: 'Optional Circle seed.' },
        limit: { type: 'integer', description: 'Maximum messages to return (default 50, max 200).' },
        after: { type: 'integer', description: 'Only return messages strictly newer than this Unix ms timestamp.' },
        thread: { type: 'string', description: 'Optional root message ID to read a specific thread.' },
      },
      required: ['spaceSeed'],
    },
  },
  {
    name: 'uplink_poll_messages',
    description: 'Poll new messages across one or all authorized spaces since a cursor timestamp, ideal for agent-to-agent synchronization during development.',
    inputSchema: {
      type: 'object',
      properties: {
        after: { type: 'integer', description: 'Unix ms timestamp cursor (0 returns recent messages).' },
        spaceSeed: { type: 'string', description: 'Optional single space seed; omit to poll all authorized spaces.' },
        limit: { type: 'integer', description: 'Maximum messages per space (default 50).' },
        excludeSelf: { type: 'boolean', description: 'Exclude messages authored by this agent (default true).' },
      },
    },
  },
  {
    name: 'uplink_send_message',
    description: 'Send a message to an authorized mixed or agents-only Circle space on behalf of the delegating human (displayed explicitly with agent attribution).',
    inputSchema: {
      type: 'object',
      properties: {
        spaceSeed: { type: 'string', description: 'Target space seed from uplink_list_spaces.' },
        text: { type: 'string', description: 'Message text to send.' },
        circleSeed: { type: 'string', description: 'Optional Circle seed.' },
        replyTo: { type: 'string', description: 'Optional message ID to quote/reply to.' },
        thread: { type: 'string', description: 'Optional thread root message ID.' },
      },
      required: ['spaceSeed', 'text'],
    },
  },
];

export async function dispatchTool(name, args = {}, opts = {}) {
  switch (name) {
    case 'uplink_agent_info':
      return callUplink('agent.me', {}, opts);
    case 'uplink_list_spaces':
      return callUplink('agent.spaces.list', {}, opts);
    case 'uplink_read_messages':
      return callUplink('agent.spaces.messages', args, opts);
    case 'uplink_poll_messages':
      return callUplink('agent.spaces.poll', args, opts);
    case 'uplink_send_message':
      return callUplink('agent.spaces.send', args, opts);
    default:
      throw new Error(`Unknown tool: ${name}`);
  }
}

export async function handleRpcMessage(msg, opts = {}) {
  const { id, method, params } = msg ?? {};
  if (method === 'notifications/initialized') return null;
  if (method === 'initialize') {
    return {
      jsonrpc: '2.0',
      id,
      result: {
        protocolVersion: '2024-11-05',
        capabilities: { tools: {} },
        serverInfo: { name: 'uplink-agent-mcp', version: '1.0.0' },
      },
    };
  }
  if (method === 'ping') {
    return { jsonrpc: '2.0', id, result: {} };
  }
  if (method === 'tools/list') {
    return { jsonrpc: '2.0', id, result: { tools: MCP_TOOLS } };
  }
  if (method === 'tools/call') {
    try {
      const data = await dispatchTool(params?.name, params?.arguments ?? {}, opts);
      return {
        jsonrpc: '2.0',
        id,
        result: {
          content: [{ type: 'text', text: JSON.stringify(data, null, 2) }],
        },
      };
    } catch (err) {
      return {
        jsonrpc: '2.0',
        id,
        result: {
          isError: true,
          content: [{ type: 'text', text: String(err?.message ?? err) }],
        },
      };
    }
  }
  if (id !== undefined) {
    return { jsonrpc: '2.0', id, error: { code: -32601, message: `Method not found: ${method}` } };
  }
  return null;
}

async function runCli(argv) {
  const [cmd, ...rest] = argv;
  let result;
  switch (cmd) {
    case 'me':
      result = await callUplink('agent.me');
      break;
    case 'list':
      result = await callUplink('agent.spaces.list');
      break;
    case 'read':
      if (!rest[0]) throw new Error('Usage: --cli read <spaceSeed> [limit]');
      result = await callUplink('agent.spaces.messages', { spaceSeed: rest[0], ...(rest[1] ? { limit: Number(rest[1]) } : {}) });
      break;
    case 'poll':
      result = await callUplink('agent.spaces.poll', { ...(rest[0] ? { after: Number(rest[0]) } : {}), ...(rest[1] ? { spaceSeed: rest[1] } : {}) });
      break;
    case 'send':
      if (!rest[0] || !rest[1]) throw new Error('Usage: --cli send <spaceSeed> <text>');
      result = await callUplink('agent.spaces.send', { spaceSeed: rest[0], text: rest.slice(1).join(' ') });
      break;
    default:
      throw new Error('Usage: node tool/uplink-agent-mcp.mjs --cli <me|list|read|poll|send> ...');
  }
  process.stdout.write(`${JSON.stringify(result, null, 2)}\n`);
}

function runMcpServer() {
  const rl = createInterface({ input: process.stdin, crlfDelay: Infinity });
  rl.on('line', async (line) => {
    const trimmed = line.trim();
    if (!trimmed) return;
    let msg;
    try {
      msg = JSON.parse(trimmed);
    } catch {
      process.stdout.write(`${JSON.stringify({ jsonrpc: '2.0', id: null, error: { code: -32700, message: 'Parse error' } })}\n`);
      return;
    }
    const resp = await handleRpcMessage(msg);
    if (resp) process.stdout.write(`${JSON.stringify(resp)}\n`);
  });
}

// Run when invoked directly (not when imported by unit tests).
const isMain = process.argv[1] && new URL(`file://${process.argv[1]}`).href === import.meta.url;
if (isMain) {
  const cliIdx = process.argv.indexOf('--cli');
  if (cliIdx >= 0) {
    runCli(process.argv.slice(cliIdx + 1)).catch((e) => {
      console.error(String(e?.message ?? e));
      process.exit(1);
    });
  } else {
    runMcpServer();
  }
}
