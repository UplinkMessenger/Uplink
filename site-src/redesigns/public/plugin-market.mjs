// Keep this wire format in sync with relay/lib/market.dart and market_pack.dart.
const utf8 = text => new TextEncoder().encode(text);
const maxPackage = 262144;

export function canonical(value, depth = 0) {
  if (typeof value === 'number' && !Number.isSafeInteger(value)) throw Error('Use whole numbers within the safe integer range.');
  if (value === null || typeof value !== 'object') return JSON.stringify(value);
  if (depth >= 8) throw Error('Plugin data can only nest eight levels deep.');
  const encode = item => canonical(item, depth + 1);
  if (Array.isArray(value)) return '[' + value.map(encode).join(',') + ']';
  return '{' + Object.keys(value).sort().map(k => JSON.stringify(k) + ':' + encode(value[k])).join(',') + '}';
}

function base64(buffer) {
  const bytes = new Uint8Array(buffer);
  let text = '';
  for (let i = 0; i < bytes.length; i += 16384) text += String.fromCharCode(...bytes.subarray(i, i + 16384));
  return btoa(text);
}

export async function sha256(bytes) {
  const digest = await crypto.subtle.digest('SHA-256', bytes);
  return Array.from(new Uint8Array(digest), n => n.toString(16).padStart(2, '0')).join('');
}

function parse(bytes) {
  let plugin;
  try {
    plugin = JSON.parse(new TextDecoder('utf-8', {fatal:true}).decode(bytes));
  } catch {
    throw Error('Choose a valid UTF-8 JSON plugin file.');
  }
  if (!['ghost-plugin/1','ghost-plugin/2','ghost-plugin/3','ghost-plugin/4','uplink-plugin/1'].includes(plugin?.format) ||
      !['id','name','version','tagline','description','icon'].every(k => typeof plugin[k] === 'string' && plugin[k]) ||
      !Array.isArray(plugin.permissions)) throw Error('Check the plugin format and include its name, ID, version, tagline, description, permissions and PNG icon.');
  const core = new Map([['vault',['Vault','0.14.5']],['drop',['Drop','0.14.6']],['sharelocation',['Share Location','0.14.6']]]).get(plugin.id);
  if (plugin.format === 'ghost-plugin/4') {
    if (!core || plugin.name !== core[0] || plugin.minApp !== core[1] ||
        canonical(plugin.rules) !== canonical({core:plugin.id}) || canonical(plugin.permissions) !== canonical(['core.'+plugin.id]) ||
        'links' in plugin || 'settings' in plugin) throw Error('Check the core feature declaration. No extra rules, settings or links are allowed.');
  } else if (core) throw Error('This ID requires a core feature declaration.');
  return plugin;
}

export async function readFile(file) {
  if (!file || file.size > maxPackage) throw Error('Choose a plugin file up to 256 KB.');
  return parse(await file.arrayBuffer());
}

export async function submission(plugin, files, {developer, support, notes, list, webCode}) {
  if (files.length > 4) throw Error('Choose up to four screenshots.');
  const pack = {...plugin, developer, support};
  const shots = [];
  if (files.length) {
    pack.shots = [];
    for (const file of files) {
      if (file.type !== 'image/png' || file.size > 1048576) throw Error('Use PNG screenshots of up to 1 MB each.');
      const bytes = await file.arrayBuffer();
      pack.shots.push(await sha256(bytes));
      shots.push({mime:'image/png', data:base64(bytes)});
    }
  } else if (pack.shots?.length) {
    throw Error('Attach the screenshots listed in the file, or remove their hashes from the file.');
  }
  const bytes = utf8(canonical(pack));
  if (bytes.length > maxPackage) throw Error('The finished package is larger than 256 KB.');
  return {package:base64(bytes), shots, notes, list:list ? 'now' : 'later', agree:true, webCode};
}

// The browser signs one exact request with a disposable key. The relay binds
// the one-use grant to the author who requested it in Uplink.
export async function signedRequest(path, data) {
  const keys = await crypto.subtle.generateKey({name:'ECDSA', namedCurve:'P-256'}, false, ['sign','verify']);
  const raw = new Uint8Array(await crypto.subtle.exportKey('raw', keys.publicKey));
  const key = [2 | (raw[64] & 1), ...raw.slice(1,33)];
  const body = utf8(JSON.stringify(data));
  const time = String(Date.now());
  const sha = await sha256(body);
  const words = ['ghost-market v1','POST',path,time,sha].join('\n');
  const sig = await crypto.subtle.sign({name:'ECDSA', hash:'SHA-256'}, keys.privateKey, utf8(words));
  return {method:'POST', body, credentials:'omit', redirect:'error', headers:{
    'Content-Type':'application/json',
    'x-ghost-key':base64(key), 'x-ghost-time':time, 'x-ghost-sig':base64(sig),
    'x-ghost-body-sha256':sha, 'x-ghost-body-length':String(body.length)
  }};
}

// Visual plugins request scoped permissions. Show what the approved scope
// allows in place of a raw object or a generic renderer permission.
export function permissionLabel(item) {
  if (typeof item === 'string') {
    switch (item) {
      case 'ui.tool': return 'Open a local tool';
      case 'ui.spaces': return 'Organize workspace channels on this device';
      case 'ui.card': return 'Show cards below matching texts';
      case 'sms.read': return 'Read eligible texts from unknown numbers';
      case 'call.sounds': return 'Play sounds in a call';
      case 'call.music': return 'View and control a shared music queue';
      case 'call.dj': return 'Offer to share desktop Spotify audio';
      default: return item;
    }
  }
  switch (item?.permission) {
    case 'perm.composer.typing': return 'React to typing';
    case 'perm.theme.read': return 'Read the accent color';
    case 'perm.renderer.write': {
      const operations = item.scope?.operations;
      if (!Array.isArray(operations)) throw Error('Missing effect scope.');
      return operations.map(op => {
        if (op === 'particles') return 'Show particles';
        if (op === 'shake') return 'Shake window content';
        throw Error('Unknown effect.');
      }).join(' · ');
    }
    default: throw Error('Unknown permission.');
  }
}

// Trust only the same-origin relay's published catalog. Check the bytes against
// the listed approval. Never run plugin rules, load developer URLs or render HTML.
const hash = /^[a-f0-9]{64}$/;
export async function listing({id, version, sha256:sha, size, approval}) {
  if (!hash.test(sha) || !Number.isInteger(size) || size < 1 || size > maxPackage ||
      ![1,2].includes(approval?.v) || !approval.sig || !approval.key || approval.plugin !== id ||
      approval.version !== version || approval.sha256 !== sha) throw Error('Invalid approval.');
  const res = await fetch('/market/packages/' + sha, {redirect:'error', signal:AbortSignal.timeout(12000)});
  if (!res.ok || Number(res.headers.get('Content-Length')) > maxPackage) throw Error('Package unavailable.');
  const bytes = await res.arrayBuffer();
  if (bytes.byteLength !== size || await sha256(bytes) !== sha) throw Error('Package hash mismatch.');
  const p = parse(bytes);
  if (p.id !== id || p.version !== version || !/^[a-z0-9._]{3,20}$/.test(p.developer) ||
      !/^iVBORw0KGgo[A-Za-z0-9+/=]+$/.test(p.icon) || p.icon.length > 48000 ||
      (p.shots && (!Array.isArray(p.shots) || p.shots.length > 4 || !p.shots.every(h => hash.test(h))))) throw Error('Invalid listing.');
  return {id, version, name:p.name, tagline:p.tagline, description:p.description, developer:p.developer, icon:p.icon,
    shots:p.shots ?? [], permissions:p.permissions.map(permissionLabel), labels:p.labels ?? [], support:p.support, approval};
}
