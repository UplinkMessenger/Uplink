// A password sign-in that waits for a device of the account to approve it (the app's docs/DEVICE_APPROVAL.md): the
// worker itself, asked as the popup asks it, against a stand-in hub. The approval, and the wait of days where no
// device is left to approve, are for the identity that asked, so the same one has to ask again. Argon2id is stood in
// for (audit_2026_12_11_pin.test.ts says why).
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { sha256 } from '@noble/hashes/sha2';

vi.mock('@noble/hashes/argon2', () => ({
  argon2id: (password: Uint8Array, salt: Uint8Array) => sha256(new Uint8Array([...password, ...salt])),
}));

import { approvalCode, ARGON_MEMORY_KIB, ARGON_PASSES, b64, hex, identityPublicOf, idOf } from '../src/ghost/crypto.ts';

const SESSION = { v: 1 as const, hub: 'wss://relay.test/hub', address: '0x9858EfFD232B4033E47d90003D41EC34EcaEda94', username: 'matt', identity: '11'.repeat(32), curlKey: '22'.repeat(32), stay: true };
const REQ = 'ab'.repeat(16);

let local: Map<string, unknown>;
let session: Map<string, unknown>;
let ask: (m: Record<string, unknown>) => Promise<Record<string, unknown>>;
let asked: Record<string, unknown>[];
let found: Record<string, unknown>;
let got: Record<string, unknown>;

beforeEach(async () => {
  vi.restoreAllMocks();
  local = new Map();
  session = new Map();
  asked = [];
  found = { phone: false, approve: true, kdf: { m: ARGON_MEMORY_KIB, t: ARGON_PASSES, p: 1, s: b64(new Uint8Array(16).fill(7)) } };
  got = {};
  class StandIn {
    binaryType = 'blob';
    onmessage?: (e: { data: unknown }) => void;
    onerror?: () => void;
    onclose?: () => void;
    constructor() {
      queueMicrotask(() => this.say({ hello: '00'.repeat(32), v2: true }));
    }
    say(m: unknown) {
      this.onmessage?.({ data: JSON.stringify(m) });
    }
    send(data: string) {
      const m = JSON.parse(data) as Record<string, unknown>;
      if (typeof m.dir === 'string') asked.push(m);
      queueMicrotask(() => this.say(typeof m.dir === 'string' ? { dir: m.dir, ...(m.dir === 'acct-find' ? found : got) } : { ok: true }));
    }
    close() {
      queueMicrotask(() => this.onclose?.());
    }
  }
  globalThis.WebSocket = StandIn as unknown as typeof WebSocket;
  await startWorker();
});

/** The worker started (again): its listener, called as the browser calls it for a message from the popup. */
async function startWorker() {
  vi.resetModules();
  type Listener = (m: object, sender: object, reply: (r: Record<string, unknown>) => void) => unknown;
  let heard: Listener | undefined;
  const none = { addListener: () => undefined };
  (globalThis as unknown as { chrome: unknown }).chrome = {
    storage: { local: areaOf(local), session: areaOf(session) },
    runtime: { id: 'abc', getURL: () => 'chrome-extension://abc/', onMessage: { addListener: (l: Listener) => (heard = l) } },
    cookies: { getAll: async () => [], getAllCookieStores: async () => [], onChanged: none },
    windows: { onRemoved: none },
    webRequest: { onBeforeSendHeaders: none, onBeforeRequest: none },
    extension: { isAllowedIncognitoAccess: async () => false },
  };
  await import('../src/background.ts');
  ask = (m) => new Promise((reply) => heard!(m, { id: 'abc', url: 'chrome-extension://abc/popup.html' }, reply));
}
const areaOf = (kept: Map<string, unknown>) => ({
  get: async (key: string | string[]) => Object.fromEntries([key].flat().filter((k) => kept.has(k)).map((k) => [k, structuredClone(kept.get(k))])),
  set: async (items: Record<string, unknown>) => {
    for (const [k, v] of Object.entries(items)) kept.set(k, structuredClone(v));
  },
  remove: async (keys: string | string[]) => {
    for (const k of [keys].flat()) kept.delete(k);
  },
});

const signIn = (more: object = {}) => ask({ type: 'signInPassword', username: 'matt', password: 'correct horse', ...more });
const held = () => session.get('signin-identity') as string;

describe('a password sign-in that waits for a device', () => {
  it('does not read service cookies for a signed-out or PIN-locked popup', async () => {
    const signedOut = vi.spyOn(chrome.cookies, 'getAll');
    expect(await ask({ type: 'status-note' })).toMatchObject({ signedIn: false, locked: null });
    expect(signedOut).not.toHaveBeenCalled();
    const { GhostAccount } = await import('../src/ghost/account.ts');
    vi.spyOn(GhostAccount, 'signInWithPassword').mockResolvedValue(GhostAccount.fromSession(SESSION));
    await signIn({ stay: true, pin: 'a long pin 123' });
    session.clear();
    await startWorker();
    const reads = vi.spyOn(chrome.cookies, 'getAll');
    expect(await ask({ type: 'status-note' })).toMatchObject({ signedIn: false, locked: { username: SESSION.username } });
    await ask({ type: 'unlock', pin: 'an invalid pin' });
    expect(reads).not.toHaveBeenCalled();
    expect(await ask({ type: 'unlock', pin: 'a long pin 123' })).toMatchObject({ signedIn: true });
    expect(reads).toHaveBeenCalled();
    await ask({ type: 'signOut' });
    reads.mockClear();
    await ask({ type: 'status' });
    expect(reads).not.toHaveBeenCalled();
  });

  it('says it can wait and what it is, and shows the code the approving device shows; asked again, it is the same identity', async () => {
    got = { wait: true, req: REQ, online: 1 };
    const first = await signIn();
    const who = held();
    expect(asked.find((m) => m.dir === 'acct-get')).toMatchObject({ wait: true, ask: { n: 'Chrome extension', p: 'extension' } });
    expect(first.approvalCode).toBe(approvalCode(REQ, idOf(identityPublicOf(Uint8Array.from(Buffer.from(who, 'hex'))))));
    expect(await signIn()).toMatchObject({ approvalCode: first.approvalCode });
    expect(held()).toBe(who);
  });

  it('a relay from before approvals is asked as it always was', async () => {
    delete found.approve;
    got = { phone: true };
    expect(await signIn()).toMatchObject({ needsCode: true });
    expect(asked.find((m) => m.dir === 'acct-get')).not.toHaveProperty('wait');
  });

  it('with no device left: it says when, and after the browser was closed the same identity asks again', async () => {
    const until = Date.now() + 3 * 24 * 3600 * 1000;
    got = { wait: true, req: REQ, until };
    expect((await signIn()).error).toContain(new Date(until).toLocaleString());
    const who = held();
    expect(local.get('signin-identity-waiting')).toBe(who);
    session.clear();
    await startWorker();
    const { GhostAccount: Fresh } = await import('../src/ghost/account.ts');
    const signed = vi.spyOn(Fresh, 'signInWithPassword').mockImplementation(async () => Fresh.fromSession(SESSION));
    await signIn();
    expect(hex(signed.mock.calls[0][2]!.identity!)).toBe(who);
    // Signed in: that identity is let go of.
    expect(local.has('signin-identity-waiting')).toBe(false);
    expect(session.has('signin-identity')).toBe(false);
  });

  it('signed in to stay: kept once, sealed under the PIN, and answered as signed in', async () => {
    const { GhostAccount: Fresh } = await import('../src/ghost/account.ts');
    vi.spyOn(Fresh, 'signInWithPassword').mockImplementation(async () => Fresh.fromSession(SESSION));
    const said = await signIn({ stay: true, pin: 'a long pin 123' });
    expect(said.error).toBeUndefined();
    expect(local.has('ghost-session-sealed')).toBe(true);
    expect(JSON.stringify([...local.entries()])).not.toContain(SESSION.identity);
  });
});
