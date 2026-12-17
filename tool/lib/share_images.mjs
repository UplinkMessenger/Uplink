import {ORIGIN} from './site_facts.mjs';

// Legacy addresses share their destination's artwork. Never include an
// invite word, account, file key, query or fragment in a preview URL.
export const redirects = {
  '/alpha/':'/docs/alpha/', '/company/':'/provenance/',
  '/sdk/':'/docs/sdk/', '/sdk/admin/':'/app/admin/',
};
export function cardPath(url) {
  const path = new URL(url, ORIGIN).pathname;
  const route = redirects[path] ?? path;
  if (!/^\/(?:[a-z0-9_-]+\/)*$/.test(route)) throw Error('Invalid card route '+path);
  return '/art/orbit/'+(route.slice(1,-1).replaceAll('/','-') || 'home')+'.jpg';
}
export const cardImage = url => ORIGIN+cardPath(url);

// title is already escaped for the surrounding HTML attributes.
export function cardTags(url,title) {
  const image=cardImage(url);
  return `<meta property="og:image" content="${image}">
<meta property="og:image:type" content="image/jpeg">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta property="og:image:alt" content="${title}">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:image" content="${image}">
<meta name="twitter:image:alt" content="${title}">`;
}
