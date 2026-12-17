// Enhance the static, versioned example. Do not connect to a room until the visitor asks.
(() => {
  const root = document.getElementById('widget-builder');
  const get = id => document.getElementById('widget-' + id);
  const code = get('code'), link = get('link'), theme = get('theme'), copy = get('copy');
  const preview = get('preview'), room = get('room'), feedback = get('feedback');
  const scriptLine = code.textContent.split('\n')[0];
  const hints = {
    chat: 'A shared room with messages and replies.',
    live: 'Compact messages for a livestream or event.',
    feed: 'Posts with comments. Choose who may post in Uplink Admin.',
  };
  const mode = () => root.querySelector('input[name="widget-mode"]:checked').value;
  const space = () => link.value.trim();
  // Accept complete public links only. Never interpolate a raw owner key or arbitrary markup.
  const valid = /^https:\/\/(?:satellite\.im|uplinkmessenger\.com)\/join\/#([0-9a-f]{64})\.[A-Za-z0-9_-]+(?:\.0[23][0-9a-f]{64})?(?:\.(?:text|voice|files|open))?(?:@[a-zA-Z0-9.-]+(?::\d{1,5})?)?$/;
  let demo, chat, loader;
  const previewLabel = () => {
    preview.textContent = chat ? 'Close preview' : space() ? 'Preview room' : 'Try a demo room';
    preview.setAttribute('aria-expanded', String(!!chat));
  };
  function close() {
    room.replaceChildren();
    room.hidden = true;
    chat = null;
    feedback.textContent = '';
    previewLabel();
  }
  function update() {
    const value = space();
    const invalid = !!value && !valid.test(value);
    link.setAttribute('aria-invalid', String(invalid));
    get('validation').textContent = invalid ? 'Paste a complete public space link from Uplink Admin. Never enter an owner key.' : '';
    copy.disabled = preview.disabled = invalid;
    copy.textContent = value ? 'Copy HTML' : 'Copy template';
    previewLabel();
    get('mode-hint').textContent = hints[mode()];
    const target = value && !invalid ? value : 'YOUR_SPACE_LINK';
    code.textContent = scriptLine + '\n<uplink-chat space="' + target + '" mode="' + mode() + '" theme="' + theme.value + '"></uplink-chat>';
    if (chat) {
      chat.setAttribute('mode', mode());
      chat.setAttribute('theme', theme.value);
    } else feedback.textContent = '';
  }
  function loadWidget() {
    if (loader) return loader;
    // Read only the generated script line, never visitor input. SRI also applies to the preview.
    const tag = document.createElement('script');
    const [, src, hash] = scriptLine.match(/src="([^"]+)" integrity="([^"]+)"/);
    tag.src = src;
    tag.integrity = hash;
    tag.crossOrigin = 'anonymous';
    loader = new Promise((resolve, reject) => {
      tag.onload = resolve;
      tag.onerror = reject;
      document.head.append(tag);
    });
    return loader;
  }
  function demoLink() {
    const bytes = crypto.getRandomValues(new Uint8Array(32));
    const seed = Array.from(bytes, b => b.toString(16).padStart(2, '0')).join('');
    return 'https://satellite.im/join/#' + seed + '.RGVtbyByb29t.text';
  }
  preview.addEventListener('click', async () => {
    if (chat) return close();
    if (space() && !valid.test(space())) return update();
    const element = document.createElement('uplink-chat');
    chat = element;
    previewLabel();
    feedback.textContent = 'Connecting…';
    element.setAttribute('mode', mode());
    element.setAttribute('theme', theme.value);
    element.setAttribute('space', space() || (demo ??= demoLink()));
    let counted = false;
    element.addEventListener('uplink-ready', () => {
      if (chat !== element) return;
      feedback.textContent = space() ? 'Connected to your room.' : 'Demo connected. Use sample messages only.';
      if (!counted) window.uplinkStats?.('site_demo_ready', { where: 'widget', mode: mode() });
      counted = true;
    });
    element.addEventListener('uplink-error', () => {
      if (chat === element) feedback.textContent = 'Connection failed. Check the room link and relay.';
    });
    room.hidden = false;
    room.append(element);
    try {
      await loadWidget();
    } catch {
      loader = null;
      if (chat !== element) return;
      close();
      feedback.textContent = 'Could not load the widget. Check your connection and try again.';
    }
  });
  copy.addEventListener('click', async () => {
    const text = code.textContent;
    const layout = mode(), template = !space();
    try {
      await navigator.clipboard.writeText(text);
      if (code.textContent === text) feedback.textContent = template ? 'Copied. Replace YOUR_SPACE_LINK.' : 'HTML copied.';
      window.uplinkStats?.('site_embed_copy', { mode: layout, template });
    } catch {
      const range = document.createRange();
      range.selectNodeContents(code);
      const selection = window.getSelection();
      selection.removeAllRanges();
      selection.addRange(range);
      feedback.textContent = 'Code selected. Use your browser’s Copy command.';
    }
  });
  link.addEventListener('input', () => { close(); update(); });
  root.addEventListener('change', update);
  preview.setAttribute('aria-controls', room.id);
  root.querySelectorAll('.widget-options, .widget-actions, .widget-toolbar').forEach(el => { el.hidden = false; });
  update();
})();
