// The controls of the Stardust preview page: layout, animation, star design and the timeline. pack.mjs joins this on
// after website/public/stardust.js and motion.js, which define the canvas and the animations used here.
const $ = (id) => document.getElementById(id);
const glyph = (name) => '<svg aria-hidden="true"><use href="#i-' + name + '"/></svg>';
const state = { layout: 'Invite', design: current, motion: 0, size: 20, compare: false };
const effect = () => motions[state.compare ? 0 : state.motion];
const icon = () => designs[state.compare ? current : state.design];
let elapsed = 0,
  playing = false,
  previous = 0,
  request = 0;
const slider = $('progress');

function options(id, items, label, action) {
  items.forEach((item, i) => {
    const button = document.createElement('button');
    const { html, name } = label(item, i);
    button.innerHTML = html;
    button.title = name;
    button.setAttribute('aria-label', name);
    button.onclick = () => action(item, i);
    button.onkeydown = (e) => {
      if (!['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown'].includes(e.key)) return;
      e.preventDefault();
      const step = id === 'designs' && ['ArrowUp', 'ArrowDown'].includes(e.key) ? 5 : 1;
      const d = ['ArrowLeft', 'ArrowUp'].includes(e.key) ? -step : step;
      const target = $(id).children[(i + d + items.length) % items.length];
      target.focus();
      target.click();
    };
    $(id).append(button);
  });
}
function mark(id, index) {
  [...$(id).children].forEach((b, i) => b.setAttribute('aria-pressed', i === index));
}
const sizes = [16, 20, 24, 32];
const views = Object.keys(layouts);
const label = (i) => String(i + 1).padStart(2, '0') + ' ' + designs[i].name;
function draw() {
  const ms = effect().ms;
  const t = clamp(elapsed / ms);
  paint(t, layouts[state.layout], icon(), effect());
  slider.value = Math.round(ms * t);
  slider.style.setProperty('--fill', 100 * t + '%');
  $('time').textContent = ((ms * t) / 1000).toFixed(2);
  slider.setAttribute('aria-valuetext', $('time').textContent + ' seconds');
}
function frame(t) {
  const dt = Math.max(0, t - previous);
  previous = t;
  elapsed += dt * Number($('speed').value);
  const motion = effect();
  if (elapsed >= motion.ms) {
    if (motion.draw !== floatJewel) {
      elapsed = motion.ms;
      draw();
      run(false);
      return;
    }
    elapsed %= motion.ms;
  }
  draw();
  request = requestAnimationFrame(frame);
}
function run(on) {
  cancelAnimationFrame(request);
  playing = on;
  $('play').innerHTML = glyph(on ? 'pause' : 'play');
  $('play').setAttribute('aria-label', on ? 'Pause' : 'Play');
  if (!on) return;
  if (elapsed >= effect().ms) elapsed = 0;
  previous = performance.now();
  request = requestAnimationFrame(frame);
}
function replay() {
  elapsed = 0;
  draw();
  run(true);
}
function updateSize() {
  const img = $('balance').firstElementChild;
  img.src = icon().src;
  img.width = img.height = state.size;
  mark('sizes', sizes.indexOf(state.size));
}
function update() {
  const scene = layouts[state.layout],
    cut = icon(),
    motion = effect();
  canvas.width = Math.round(scene.width * 3);
  canvas.height = Math.round(scene.height * 3);
  resetLight();
  area.querySelector('.stardust-shine').style.maskImage = scene.src ? 'url("' + scene.src + '")' : '';
  $('canvasButton').style.aspectRatio = scene.width + ' / ' + scene.height;
  $('canvasButton').classList.toggle('icon', !scene.src);
  $('canvasButton').setAttribute(
    'aria-label',
    'Replay ' + motion.name + ' on ' + state.layout + ' with ' + cut.name + ' artwork',
  );
  slider.max = motion.ms;
  $('duration').textContent = (motion.ms / 1000).toFixed(2);
  $('design').textContent = label(state.compare ? current : state.design);
  $('caption').innerHTML =
    '<strong>' + (state.compare ? 'Current design' : 'Gemini · ' + cut.name) + '</strong><i></i>' + motion.name;
  $('compare').setAttribute('aria-pressed', state.compare);
  $('compare').lastElementChild.textContent = state.compare ? 'Back to Gemini' : 'View current';
  $('compare').setAttribute('aria-label', $('compare').lastElementChild.textContent);
  $('save').href = cut.src;
  $('save').download =
    (state.compare ? 'Stardust' : 'Gemini') +
    '-' +
    cut.name +
    (cut.src.startsWith('data:image/svg') ? '.svg' : '.webp');
  $('save').title = 'Save ' + $('save').download;
  mark('layouts', views.indexOf(state.layout));
  mark('motions', motions.indexOf(motion));
  mark('designs', state.compare ? current : state.design);
  updateSize();
  run(false);
  elapsed = 0;
  draw();
  if (!reduced.matches) run(true);
}

async function start() {
  await Promise.all(
    [...Object.values(layouts), ...designs].map(async (item) => {
      if (!item.src) return;
      item.img = new Image();
      item.img.src = item.src;
      await item.img.decode();
    }),
  );
  options(
    'layouts',
    views,
    (name) => ({ html: name, name }),
    (name) => {
      state.layout = name;
      update();
    },
  );
  options(
    'motions',
    motions,
    (m) => ({ html: glyph(m.icon) + m.name + '<span>' + (m.ms / 1000).toFixed(1) + ' s</span>', name: m.name }),
    (_, i) => {
      state.compare = false;
      state.motion = i;
      update();
    },
  );
  options(
    'designs',
    designs,
    (item, i) => ({ html: '<img alt="" src="' + item.src + '">', name: label(i) }),
    (_, i) => {
      state.compare = false;
      state.design = i;
      update();
    },
  );
  options(
    'sizes',
    sizes,
    (n) => ({ html: n, name: n + ' px' }),
    (n) => {
      state.size = n;
      updateSize();
    },
  );
  $('compare').onclick = () => {
    state.compare = !state.compare;
    update();
  };
  $('play').onclick = () => run(!playing);
  $('restart').onclick = $('canvasButton').onclick = replay;
  slider.oninput = () => {
    run(false);
    elapsed = Number(slider.value);
    draw();
  };
  document.addEventListener('keydown', (e) => {
    if (e.altKey || e.metaKey || e.ctrlKey || e.repeat || e.target.matches('input,select,button,a')) return;
    if (e.code === 'Space') {
      e.preventDefault();
      run(!playing);
    }
    if (e.key.toLowerCase() === 'r') replay();
  });
  document.addEventListener('visibilitychange', () => {
    previous = performance.now();
  });
  reduced.addEventListener('change', () => {
    if (reduced.matches) {
      run(false);
      elapsed = 0;
      draw();
    }
  });
  update();
}
start().catch((error) => {
  $('caption').textContent = 'The preview could not load. Reopen the complete HTML file.';
  console.error(error);
});
