// The codes of the home page's calls (apps/website/public/call.js): K7QM-4TXR-9BWE. A call is a voice space whose seed is made from
// its code and the time it was made in, so nothing about it is kept anywhere: whoever has the code makes the same
// seed, and the relay, which only ever sees the room's name, can't tell which code it came from.
//
// Eleven letters are by chance (55 bits), and the seed is drawn out of them slowly (PBKDF2), so working back from a
// room's name to its code is not worth anybody's while. The twelfth says which twelve hours the code was made in,
// mixed with a sum of the other eleven: most mistyped letters are caught, and a code stops being one after a day (24
// to 36 hours).
// The time is in the seed too, so a code whose turn comes round again, 16 days on, opens a different, empty call.
const LETTERS = '0123456789ABCDEFGHJKMNPQRSTVWXYZ'; // Crockford's 32: no I, L, O or U
const SPAN = 12 * 3600 * 1000, LIVE = 2, ROUNDS = 300000;
const enc = new TextEncoder();

const sum = (letters) => { let h = 7; for (const c of letters) h = (h * 33 + LETTERS.indexOf(c) + 1) % 1021; return h % 32; };

/** A new call's code, as it is kept: twelve letters. */
export function newCode(now = Date.now()) {
  const body = [...crypto.getRandomValues(new Uint8Array(11))].map((b) => LETTERS[b % 32]).join('');
  return body + LETTERS[(sum(body) + Math.floor(now / SPAN)) % 32];
}

/** [code] as it is shown and read out: K7QM-4TXR-9BWE. */
export const spaced = (code) => code.replace(/(.{4})(?=.)/g, '$1-');

/**
 * What is in [text], a code or a link with one after #call=: { code, span }, or null where it is neither, is mistyped
 * or has run out. Small letters, spaces and dashes don't matter, nor O for 0 or I and L for 1.
 */
export function readCode(text, now = Date.now()) {
  const said = String(text ?? '').trim();
  const at = said.toLowerCase().indexOf('#call=');
  const code = (at < 0 ? said : said.slice(at + 6)).toUpperCase().replace(/[\s-]/g, '').replace(/O/g, '0').replace(/[IL]/g, '1');
  if (code.length !== 12 || [...code].some((c) => !LETTERS.includes(c))) return null;
  const said12 = (LETTERS.indexOf(code[11]) - sum(code.slice(0, 11)) + 32) % 32, this12 = Math.floor(now / SPAN);
  // One ahead too: whoever made it may have a clock a little fast.
  for (let back = -1; back <= LIVE; back++) if ((this12 - back) % 32 === said12) return { code, span: this12 - back };
  return null;
}

/** The voice space's seed for a code read with [readCode], as 64 hex digits. */
export async function seedOf({ code, span }) {
  const key = await crypto.subtle.importKey('raw', enc.encode(code), 'PBKDF2', false, ['deriveBits']);
  const bits = await crypto.subtle.deriveBits({ name: 'PBKDF2', hash: 'SHA-256', salt: enc.encode('uplink web call v1 ' + span), iterations: ROUNDS }, key, 256);
  return [...new Uint8Array(bits)].map((x) => x.toString(16).padStart(2, '0')).join('');
}
