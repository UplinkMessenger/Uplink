// What the home page's chat lets a visitor write and be called (Matt, 2026-12-12: "so we can't cuss on this channel or
// say anything hateful"): the SDK's automod with every kind blocked, swearing too, and the words below, whole. The
// space's own automod is the circle's to set; this is the page's, stricter, for what it sends and what it shows.
import { automodCheck, automodCheckName, AUTOMOD_DEFAULT, AUTOMOD_KINDS } from 'uplink-sdk-automod';

const RULES = { ...AUTOMOD_DEFAULT, level: 'strict', names: true, kinds: Object.fromEntries(AUTOMOD_KINDS.map((k) => [k, 'block'])) };
// Words the lexicon leaves alone by themselves, as whole words only: "assets" and "Dickens" are fine.
const WORDS = new Set(('fuck fucking fucker fucked shit shitty cunt bitch bitches bitchy biatch ass asses arse dumbass jackass badass bullshit bastard bastards dick dicks cock cocks pussy '
  + 'pussies prick pricks twat twats tits titties boobs penis vagina cum cumming porn porno anal blowjob handjob dildo stfu gtfo wtf bollocks '
  + 'wank slutty hoe hoes thot nazi nazis hitler rape raped rapist puta puto mierda cabron pendejo joder merde putain connard salope scheisse '
  + 'scheiße arschloch fotze kurwa blyat suka cyka caralho foda cazzo stronzo vaffanculo').split(' '));
const PHRASES = /\bpiss(ed)? off\b/;
const LEET = { 0: 'o', 1: 'i', 3: 'e', 4: 'a', 5: 's', 7: 't', '@': 'a', $: 's', '!': 'i' };

const plain = (s) => s.normalize('NFKD').replace(/\p{M}/gu, '').toLowerCase();
function worded(text) {
  for (const s of [plain(text), plain(text).replace(/[013457@$!]/g, (c) => LEET[c])]) {
    const words = s.match(/[\p{L}\p{N}]+/gu) || [];
    if (words.some((w) => WORDS.has(w) || WORDS.has(w.replace(/(.)\1+/g, '$1')) || WORDS.has(w.replace(/\d+$/, ''))) || PHRASES.test(s)) return true;
    // Spelled out, letter by letter: "b i t c h".
    if ((s.match(/(?<![\p{L}\p{N}])[\p{L}](?:[\s._-]+[\p{L}](?![\p{L}\p{N}])){2,}/gu) || []).some((w) => WORDS.has(w.replace(/[^\p{L}]/gu, '')))) return true;
  }
  return false;
}

window.heroAutomod = {
  fits: (text) => automodCheck(text, RULES).action === 'allow' && !worded(text),
  nameFits: (name) => automodCheckName(name, RULES).ok && automodCheck(name, RULES).action === 'allow' && !worded(name.replace(/_/g, ' ')),
};
