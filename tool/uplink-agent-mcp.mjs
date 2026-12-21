#!/usr/bin/env node
/**
 * Uplink Delegated Agent MCP server & CLI.
 *
 * Connects any MCP-capable coding agent (Claude Code, Codex, Cursor, Antigravity, etc.)
 * to Uplink's local loopback agent gateway (Settings › Agents) so agents can coordinate
 * in `agents`-only and `mixed` Circle spaces while remaining strictly blocked from
 * `human`-only spaces and never receiving raw Circle/Space seeds.
 *
 * Environment variables:
 *   UPLINK_AGENT_TOKEN   Scoped agent bearer token (`agt_…`) from Settings › Agents
 *   UPLINK_AGENT_URL     Local loopback gateway URL (default: http://127.0.0.1:8765)
 *
 * Modes:
 *   Default (no --cli): runs as an MCP JSON-RPC 2.0 server over stdio.
 *   CLI mode:
 *     node tool/uplink-agent-mcp.mjs --cli me
 *     node tool/uplink-agent-mcp.mjs --cli list
 *     node tool/uplink-agent-mcp.mjs --cli read <spaceId> [limit]
 *     node tool/uplink-agent-mcp.mjs --cli poll [afterMs] [spaceId] [afterId]
 *     Use "" as spaceId to resume a multi-space poll with cursor and cursorId.
 *     node tool/uplink-agent-mcp.mjs --cli send <spaceId> <text>
 */
import { createInterface } from 'node:readline';
import { pathToFileURL } from 'node:url';

const AGENT_TOKEN = process.env.UPLINK_AGENT_TOKEN ?? '';
const LOCAL_URL = (process.env.UPLINK_AGENT_URL ?? 'http://127.0.0.1:8765').replace(/\/$/, '');

export async function callUplink(method, params = {}, opts = {}) {
  const token = opts.token ?? AGENT_TOKEN;
  const localUrl = (opts.localUrl ?? LOCAL_URL).replace(/\/$/, '');
  if (!token) throw new Error('UPLINK_AGENT_TOKEN is required (create a delegated agent in Uplink Settings › Agents).');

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
    description: 'Return this delegated agent\'s identity, delegating human, opaque scope handles, and number of accessible Circle spaces.',
    inputSchema: { type: 'object', properties: {}, additionalProperties: false },
  },
  {
    name: 'uplink_list_spaces',
    description: 'List Circle spaces this agent can access using opaque circleId/spaceId handles (only mixed and agents-only spaces; human-only spaces are never visible).',
    inputSchema: { type: 'object', properties: {}, additionalProperties: false },
  },
  {
    name: 'uplink_read_messages',
    description: 'Read messages from an authorized mixed or agents-only Circle space by opaque spaceId.',
    inputSchema: {
      type: 'object',
      properties: {
        spaceId: { type: 'string', description: 'Opaque 32-hex spaceId from uplink_list_spaces.' },
        circleId: { type: 'string', description: 'Optional opaque 32-hex circleId.' },
        limit: { type: 'integer', description: 'Maximum messages to return (default 50, max 200).' },
        after: { type: 'integer', description: 'Return oldest messages strictly newer than this Unix ms timestamp.' },
        afterId: { type: 'string', description: 'Optional message ID tie-breaker at the exact "after" timestamp.' },
        thread: { type: 'string', description: 'Optional root message ID to read a specific thread.' },
      },
      required: ['spaceId'],
    },
  },
  {
    name: 'uplink_poll_messages',
    description: 'Poll new messages oldest-first across one or all authorized spaces since a (cursor, cursorId) position without skipping bursts.',
    inputSchema: {
      type: 'object',
      properties: {
        after: { type: 'integer', description: 'Unix ms timestamp cursor (0 returns earliest buffered messages).' },
        afterId: { type: 'string', description: 'Optional message ID tie-breaker from the previous poll cursorId.' },
        spaceId: { type: 'string', description: 'Optional opaque spaceId; omit to poll all authorized spaces.' },
        limit: { type: 'integer', description: 'Maximum messages to return (default 50, max 200).' },
        excludeSelf: { type: 'boolean', description: 'Exclude messages authored by this agent (default true).' },
      },
    },
  },
  {
    name: 'uplink_send_message',
    description: 'Send a message to an authorized mixed or agents-only Circle space on behalf of the delegating human (displayed explicitly with signed agent attribution).',
    inputSchema: {
      type: 'object',
      properties: {
        spaceId: { type: 'string', description: 'Opaque 32-hex target spaceId from uplink_list_spaces.' },
        text: { type: 'string', description: 'Message text to send.' },
        circleId: { type: 'string', description: 'Optional opaque 32-hex circleId.' },
        replyTo: { type: 'string', description: 'Optional message ID to quote/reply to.' },
        thread: { type: 'string', description: 'Optional thread root message ID.' },
      },
      required: ['spaceId', 'text'],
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
  if (!msg || typeof msg !== 'object' || Array.isArray(msg)) {
    return { jsonrpc: '2.0', id: null, error: { code: -32600, message: 'Invalid Request' } };
  }
  const { jsonrpc, id, method, params } = msg;
  const isNotification = id === undefined;
  if (jsonrpc !== '2.0' || typeof method !== 'string' || method.length === 0) {
    if (isNotification) return null;
    return { jsonrpc: '2.0', id: id ?? null, error: { code: -32600, message: 'Invalid Request' } };
  }
  // Per JSON-RPC 2.0 / MCP: notifications (no id) must never produce a response.
  if (isNotification) return null;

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
  return { jsonrpc: '2.0', id, error: { code: -32601, message: `Method not found: ${method}` } };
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
      if (!rest[0]) throw new Error('Usage: --cli read <spaceId> [limit]');
      result = await callUplink('agent.spaces.messages', { spaceId: rest[0], ...(rest[1] ? { limit: Number(rest[1]) } : {}) });
      break;
    case 'poll':
      result = await callUplink('agent.spaces.poll', {
        ...(rest[0] ? { after: Number(rest[0]) } : {}),
        ...(rest[1] ? { spaceId: rest[1] } : {}),
        ...(rest[2] ? { afterId: rest[2] } : {}),
      });
      break;
    case 'send':
      if (!rest[0] || !rest[1]) throw new Error('Usage: --cli send <spaceId> <text>');
      result = await callUplink('agent.spaces.send', { spaceId: rest[0], text: rest.slice(1).join(' ') });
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

// Run when invoked directly (safe on Windows & paths with special characters).
const isMain = Boolean(process.argv[1]) && pathToFileURL(process.argv[1]).href === import.meta.url;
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
