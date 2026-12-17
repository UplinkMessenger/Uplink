/* The site's visits, to PostHog (Matt, 2026-12-03: "Set up PostHog analytics on Uplink's marketing website"): the same
   project as the app (lib/analytics/analytics.dart), told apart by `site: 'marketing'` on every event.

   Written here rather than loading posthog-js, so nothing is captured that isn't named below: no autocapture, no
   session recording, no cookies, nothing typed into a field. What it sends:
   - $pageview for each page: the address without its #fragment (a deal room's or an invite's key lives there) and
     without its query beyond utm_* and ref, with a username or a circle's word in the path put as * (/add/*, /c/*);
     the referring origin and, only for our sites, its masked path. A $pageleave counts visible time.
   - site_download {platform, where}, site_relay_download {kind, file, where}, site_web_app_open {where}, site_docs_click {where}, site_outbound {domain}: a
     click on such a link, found by its address alone.
   - Whatever a page's own script names with window.uplinkStats(event, props): the newsletter card's outcome (never the
     address), a deal room's opening (never its id, title, sender or files' names).
   A browser that asks not to be tracked (Do Not Track, Global Privacy Control) sends nothing. A visitor is a random id
   kept in this browser (localStorage), a visit a random id kept for the tab (sessionStorage); PostHog keeps no person
   for either ($process_person_profile false), and reads a country from the address the request came from.
   On a computer's own copy of the site (localhost) nothing is sent unless localStorage['uplink-stats'] is 'on'. */
(() => {
  'use strict';
  const KEY = 'phc_kGQPk7UDejaTyycL4yAefxh6qioECypVHuC8pNnMkMRj';
  const URL_ = 'https://us.i.posthog.com/batch/';
  const noop = () => {};
  const nav = navigator;
  const dnt = nav.doNotTrack === '1' || window.doNotTrack === '1' || nav.msDoNotTrack === '1' || nav.globalPrivacyControl === true;
  const local = /^(localhost|127\.0\.0\.1|\[::1\])$/.test(location.hostname);
  let on = !dnt;
  try { if (local) on = on && localStorage.getItem('uplink-stats') === 'on'; } catch (_) { on = false; }
  if (!on) { window.uplinkStats = noop; return; }

  // A UUID of version 7 (the time first), which PostHog asks of a session's id.
  const uuid7 = () => {
    const b = crypto.getRandomValues(new Uint8Array(16));
    let t = Date.now();
    for (let i = 5; i >= 0; i--) { b[i] = t % 256; t = Math.floor(t / 256); }
    b[6] = (b[6] & 0x0f) | 0x70;
    b[8] = (b[8] & 0x3f) | 0x80;
    const h = [...b].map((x) => x.toString(16).padStart(2, '0')).join('');
    return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20)}`;
  };
  const read = (store, key) => {
    try { return window[store].getItem(key); } catch (_) { return null; }
  };
  const save = (store, key, data) => {
    try { window[store].setItem(key, data); } catch (_) {}
  };
  const visitor = read('localStorage', 'uplink-visitor') || uuid7();
  save('localStorage', 'uplink-visitor', visitor);

  const owned = (host) => /(^|\.)(gogho\.st|ghost-sms\.com|satellite\.im|uplinkmessenger\.com|deepspaceshipping\.co)$/.test(host);
  const path = (p) => p.replace(/^\/(add|c)\/.+/i, '/$1/*');
  const campaignOf = (search) => {
    const query = new URLSearchParams(search);
    const tags = {};
    for (const k of ['utm_source', 'utm_medium', 'utm_campaign', 'utm_content', 'utm_term', 'ref']) {
      const v = query.get(k);
      // Keep known assistant sources without admitting arbitrary addresses, links or dotted keys.
      if (v && (/^[a-z0-9_-]{1,60}$/i.test(v) ||
          (k === 'utm_source' && /^(chatgpt\.com|perplexity\.ai|claude\.ai|gemini\.google\.com|copilot\.microsoft\.com)$/i.test(v)))) tags[k] = v;
    }
    return tags;
  };
  const shownQuery = new URLSearchParams(campaignOf(location.search)).toString();
  const pathname = path(location.pathname);
  const here = location.origin + pathname + (shownQuery ? '?' + shownQuery : '');
  const ref = (() => {
    try {
      const r = new URL(document.referrer);
      if (!/^https?:$/.test(r.protocol)) return null;
      return { url: r.origin + (owned(r.hostname) ? path(r.pathname) : ''), host: r.host };
    } catch (_) { return null; }
  })();

  // Keep the first campaign for this tab's visit. Storage can be blocked, even at property access.
  const idle = 30 * 60 * 1000;
  let session = read('sessionStorage', 'uplink-visit');
  let last = Number(read('sessionStorage', 'uplink-visit-at'));
  let started = Number(read('sessionStorage', 'uplink-visit-start'));
  let campaign = campaignOf(read('sessionStorage', 'uplink-campaign') || '');
  const expired = (now) => !session || !started || now < last || now - last >= idle || now - started >= 86400000;
  const touch = (now) => {
    if (expired(now)) {
      session = uuid7();
      started = now;
      campaign = viewed ? {} : campaignOf(shownQuery);
      save('sessionStorage', 'uplink-visit', session);
      save('sessionStorage', 'uplink-visit-start', String(started));
      save('sessionStorage', 'uplink-campaign', viewed ? '' : shownQuery);
    }
    last = now;
    save('sessionStorage', 'uplink-visit-at', String(last));
  };

  const ua = nav.userAgent;
  const os = /android/i.test(ua) ? 'Android' : /iphone|ipad|ipod/i.test(ua) ? 'iOS' : /mac os x/i.test(ua) ? 'Mac OS X' : /windows/i.test(ua) ? 'Windows' : /cros/i.test(ua) ? 'Chrome OS' : /linux/i.test(ua) ? 'Linux' : 'Other';
  const browser = /edg\//i.test(ua) ? 'Microsoft Edge' : /opr\//i.test(ua) ? 'Opera' : /firefox\//i.test(ua) ? 'Firefox' : /chrome\//i.test(ua) ? 'Chrome' : /safari\//i.test(ua) ? 'Safari' : 'Other';
  const device = /ipad|tablet/i.test(ua) ? 'Tablet' : /mobi|android|iphone/i.test(ua) ? 'Mobile' : 'Desktop';

  const base = () => ({
    distinct_id: visitor,
    $session_id: session,
    $pageview_id: pageview,
    $process_person_profile: false,
    $lib: 'uplink-site',
    site: 'marketing',
    schema_version: 2,
    $current_url: here,
    $host: location.host,
    $pathname: pathname,
    $referrer: ref ? ref.url : '$direct',
    $referring_domain: ref ? ref.host : '$direct',
    $os: os,
    $browser: browser,
    $device_type: device,
    $screen_width: screen.width,
    $screen_height: screen.height,
    $viewport_width: innerWidth,
    $viewport_height: innerHeight,
    ...campaign,
  });

  const transmit = (event, props) => {
    const body = JSON.stringify({ api_key: KEY, batch: [{ event, uuid: uuid7(), timestamp: new Date().toISOString(), properties: { ...props, ...base() } }] });
    // Retry a transient failure once with the same event UUID, including during navigation.
    const request = async (retry) => {
      try {
        const r = await fetch(URL_, { method: 'POST', body, keepalive: true, headers: { 'Content-Type': 'text/plain' }, credentials: 'omit', referrerPolicy: 'no-referrer' });
        if (r.status !== 408 && r.status !== 429 && r.status < 500) return;
        if (retry) setTimeout(() => request(false), 2000);
      } catch (_) {
        if (retry) request(false);
      }
    };
    request(true);
  };

  // Each visible interval is closed once, even when both visibilitychange and pagehide fire.
  // The website report sums these intervals. A tab becoming visible again isn't a second pageview.
  let visibleSince = null, viewed = false, away = false, pageview;
  // Collect only numeric timings for the original, foreground document. Browser performance
  // entries may include DOM nodes and resource URLs, so never forward the entries themselves.
  const vitals = {}, observers = [];
  const observe = (type, handle) => {
    try {
      if (!window.PerformanceObserver?.supportedEntryTypes?.includes(type)) return false;
      const observer = new PerformanceObserver(list => handle(list.getEntries()));
      observer.observe({ type, buffered: true });
      observers.push({ observer, handle });
      return true;
    } catch (_) { return false; }
  };
  if (!document.hidden) {
    observe('paint', entries => {
      for (const entry of entries) {
        if (entry.name === 'first-contentful-paint') vitals.$web_vitals_FCP_value = Math.round(entry.startTime);
      }
    });
    observe('largest-contentful-paint', entries => {
      for (const entry of entries) vitals.$web_vitals_LCP_value = Math.round(entry.startTime);
    });
    // CLS is the largest burst of unexpected shifts (under a second apart, up to five seconds).
    let first = 0, lastShift = 0, score = 0;
    if (observe('layout-shift', entries => {
      for (const { hadRecentInput, startTime, value: delta } of entries) {
        if (hadRecentInput) continue;
        if (startTime - lastShift >= 1000 || startTime - first >= 5000 || !score) {
          first = startTime;
          score = 0;
        }
        lastShift = startTime;
        score += delta;
        vitals.$web_vitals_CLS_value = Math.max(vitals.$web_vitals_CLS_value, score);
      }
    })) vitals.$web_vitals_CLS_value = 0;
  }
  const leave = () => {
    if (visibleSince === null) return;
    const visible_ms = Math.max(0, Date.now() - visibleSince);
    visibleSince = null;
    transmit('$pageleave', { visible_ms });
    if (observers.length) {
      for (const { observer, handle } of observers.splice(0)) {
        handle(observer.takeRecords());
        observer.disconnect();
      }
      if (Object.keys(vitals).length) transmit('$web_vitals', vitals);
    }
  };
  const show = () => {
    if (away || document.hidden) return;
    const now = Date.now();
    if (!viewed || expired(now)) {
      leave();
      touch(now);
      pageview = uuid7();
      transmit('$pageview', {});
      viewed = true;
    }
    visibleSince ??= now;
  };
  const send = (event, props) => {
    show();
    if (!viewed) return;
    if (!away && !document.hidden) touch(Date.now());
    transmit(event, props);
  };
  document.addEventListener('visibilitychange', () => document.hidden ? leave() : show());
  window.addEventListener('pagehide', () => { away = true; leave(); });
  window.addEventListener('pageshow', () => { away = false; show(); });
  // For a page's own script. Only short plain values pass, and nothing under a name that could hold an address.
  window.uplinkStats = (event, props = {}) => {
    if (!/^site_[a-z_]+$/.test(event)) return;
    const clean = {};
    for (const [k, v] of Object.entries(props)) {
      if (!/^[a-z_]+$/.test(k) || /mail|name|title|id$|url|key/.test(k)) continue;
      if (typeof v === 'number' || typeof v === 'boolean') clean[k] = v;
      else if (typeof v === 'string' && !v.includes('@')) clean[k] = v.slice(0, 60);
    }
    send(event, clean);
  };

  show();

  // Clicks on links, by address alone.
  const FILES = [
    [/\/(ghost-messaging|uplink)\.apk$/, 'android'],
    [/\/(ghost-messaging|uplink)-mac\.(dmg|zip)$/, 'mac'],
    [/\/(ghost-messaging|uplink)-setup\.exe$/, 'windows'],
    [/\/(ghost-messaging|uplink)-linux\.deb$/, 'linux'],
    [/\/(ghost-messaging|uplink)-linux-x64\.tar\.gz$/, 'linux-tar'],
  ];
  // Uplink Relay (docs/host-relay): an event of its own, so the "get Uplink" funnel counts the app alone.
  const RELAY_FILES = [
    [/\/uplink-relay-mac\.dmg$/, 'mac'],
    [/\/uplink-relay-server-(macos-arm64|linux-x64|linux-arm64)\.(zip|tar\.gz)$/, 'server'],
  ];
  // Where on the page: the hero's button, the footer's, a docs page, or elsewhere.
  const where = (a) => (a.closest('.hero') ? 'hero' : a.closest('#press') ? 'press' : a.closest('footer') ? 'footer' : a.closest('[data-getit]') ? 'getit' : location.pathname.startsWith('/docs') ? 'docs' : 'page');
  document.addEventListener('click', (e) => {
    const a = e.target instanceof Element && e.target.closest('a[href]');
    if (!a) return;
    let u;
    try { u = new URL(a.href, location.href); } catch (_) { return; }
    const w = where(a);
    const main = a.classList.contains('getit-main');
    if (u.protocol === 'ghostmsg:') return send('site_deep_link', { where: w });
    if (!/^https?:$/.test(u.protocol)) return;
    if (u.origin === location.origin || owned(u.hostname)) {
      if (/^\/app\/admin(\/|$)/.test(u.pathname)) return send('site_admin_open', { where: w });
      if (/^\/download\/?$/.test(u.pathname)) return send('site_download_page', { where: w });
      if (/\/(ghost-messaging|uplink)-keys\.zip$/.test(u.pathname)) return send('site_extension_download', { where: w });
      if (/\/uplink-under-the-hood\.apk$/.test(u.pathname)) return send('site_demo_download', { where: w });
      const admin = FILES.find(([re]) => re.test(u.pathname.replace('/uplink-admin-', '/uplink-')));
      if (admin && u.pathname.includes('/uplink-admin-')) return send('site_admin_download', { platform: admin[1], where: w });
      const file = FILES.find(([re]) => re.test(u.pathname));
      if (file) return send('site_download', { platform: file[1], where: w, main });
      const relay = RELAY_FILES.find(([re]) => re.test(u.pathname));
      if (relay) return send('site_relay_download', { kind: relay[1], file: u.pathname.split('/').pop(), where: w });
      if (/^\/app(\/|$)/.test(u.pathname) || u.hostname === 'app.satellite.im') return send('site_web_app_open', { where: w, main });
      if (/^\/docs(\/|$)/.test(u.pathname) && !location.pathname.startsWith('/docs')) return send('site_docs_click', { where: w, to: u.pathname.slice(0, 60) });
      return;
    }
    send('site_outbound', { domain: u.hostname, where: w });
  }, { capture: true });
})();
