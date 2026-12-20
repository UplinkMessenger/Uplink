// Each effect is a function of elapsed time, including every particle, for frame-accurate scrubbing.
const motions = [
  { name: 'Float', icon: 'feather', ms: driftMs, draw: floatJewel },
  { name: 'Foil sweep', icon: 'wandSparkles', ms: 2100, draw: foil },
  { name: 'Twin flare', icon: 'sparkles', ms: 1800, draw: twins },
  { name: 'Star trail', icon: 'atom', ms: 2600, draw: trail },
];
const pulse = (t, peak, half) => Math.cos((Math.min(1, Math.abs(t - peak) / half) * Math.PI) / 2) ** 2;
const hues = ['#ffe988', '#ffbc71', '#fffade', '#ffb7e9', '#b699ff', '#95fbff'];

function shine(x, y, r, color, opacity) {
  if (opacity <= 0 || r < 0.2) return;
  const glow = ctx.createRadialGradient(x, y, 0, x, y, r);
  glow.addColorStop(0, '#fffef3');
  glow.addColorStop(0.23, color + 'b8');
  glow.addColorStop(0.62, color + '46');
  glow.addColorStop(1, color + '00');
  ctx.globalAlpha = opacity;
  ctx.fillStyle = glow;
  ctx.fillRect(x - r, y - r, 2 * r, 2 * r);
  ctx.globalAlpha = 1;
}

function star(x, y, r, angle = 0, color = '#fffee7', alpha = 1) {
  if (r < 0.1 || alpha <= 0) return;
  ctx.beginPath();
  for (let i = 0; i < 8; i++) {
    const a = angle + (tau * i) / 8,
      len = i % 2 ? r * 0.11 : r;
    ctx.lineTo(x + len * Math.cos(a), y + len * Math.sin(a));
  }
  ctx.closePath();
  ctx.fillStyle = color;
  ctx.globalAlpha = alpha;
  ctx.fill();
  ctx.globalAlpha = 1;
}

function flash(p, power, t, color = '#ffd36e') {
  shine(p.x, p.y, p.r * 1.25, color, power * 0.64);
  star(p.x, p.y, p.r * 0.68 * power, 0.32 * t);
  star(p.x, p.y, p.r * 0.28 * power, 0.32 * t + Math.PI / 4, '#fff8c2');
}

// The original sweep remains available as an alternate study.
function sweep(layout, t, amount = 1) {
  ctx.save();
  ctx.globalCompositeOperation = 'source-atop';
  const x = (layout.width + 260) * t - 130,
    y = layout.height / 2;
  const band = ctx.createLinearGradient(x - 62.5, y - 10.625, x + 62.5, y + 10.625);
  ['#cc8aff00', '#9580ff30', '#6afaff30', '#fff9de45', '#ff9fda30', '#ffc76300'].forEach((c, i) =>
    band.addColorStop(i / 5, c),
  );
  ctx.globalAlpha = amount;
  ctx.fillStyle = band;
  ctx.fillRect(0, 0, layout.width, layout.height);
  ctx.restore();
}
function foil(t, layout, a, b) {
  const diameter = (a.r * 2) / 0.95;
  for (const [ox, oy, peak] of [
    [0, -0.42, 0.14],
    [-0.415, 0, 0.31],
    [0, 0, 0.46],
    [0.42, 0, 0.61],
    [0, 0.43, 0.74],
  ]) {
    const x = a.x + diameter * ox,
      y = a.y + diameter * oy;
    const u = clamp(1 - Math.abs(t - peak) * 6);
    const r = diameter * 0.15 * (1 - (1 - u) ** 1.65);
    shine(x, y, r, '#ffc460', 0.8);
    star(x, y, r, t * 0.33);
  }
  if (b) {
    const u = clamp(1 - Math.abs(t - 0.68) * 6);
    const r = diameter * 0.15 * (1 - (1 - u) ** 1.65);
    shine(b.x, b.y, r, '#ffc460', 0.8);
    star(b.x, b.y, r, t * 0.33);
  }
  sweep(layout, t);
}

function twins(t, layout, a, b) {
  flash(a, pulse(t, 0.2, 0.2), t, '#bc8fff');
  const p = clamp((t - 0.2) / 0.38);
  for (let i = 0; i < 28; i++) {
    const u = clamp(p - i / 130),
      arc = Math.sin(Math.PI * u);
    const x = a.x + (b.x - a.x) * u + arc * a.r * 0.46;
    const y = a.y + (b.y - a.y) * u + arc * a.r * 0.28;
    const f = (1 - i / 28) * Math.sin(Math.PI * p);
    shine(x, y, a.r * 0.14 * f, hues[i % 6], 0.4);
    star(x, y, a.r * (i ? 0.033 : 0.2) * f, t, i ? hues[i % 6] : '#fff');
  }
  const end = pulse(t, 0.62, 0.23);
  flash(b, end, t, '#ffbd79');
  flash(a, pulse(t, 0.7, 0.26) * 0.72, t);
  for (let i = 0; i < 15; i++) {
    const u = clamp((t - 0.53 - (i % 3) * 0.03) / 0.36);
    const d = b.r * (0.18 + 1.22 * u),
      angle = (tau * i) / 15 + 0.32 * u;
    star(b.x + d * Math.sin(angle), b.y + d * Math.cos(angle), b.r * 0.12 * Math.sin(u * Math.PI), angle, hues[i % 6]);
  }
  sweep(layout, t, 0.48);
}

function trail(t, layout, a, b) {
  for (let i = 124; i >= 0; i--) {
    const u = clamp(t * 1.32 - 0.00235 * i),
      theta = tau * u;
    const scatter = Math.sin(i * 125.73) * i * 0.004 * a.r;
    const across = layout.src ? -12 + (b.x + 12) * u : a.x + a.r * 1.05 * Math.cos(theta + 2.8);
    const y = layout.src
      ? b.y + (layout.height * 0.54 - b.y) * (1 - u) + Math.sin(theta * 1.55) * a.r * 0.26
      : a.y + a.r * 0.76 * Math.sin(theta + 2.8);
    const x = layout.src ? across : across + (b.x - across) * u ** 6;
    const h = (layout.src ? y : y + (b.y - y) * u ** 6) + scatter;
    const v = Math.sin(u * Math.PI) ** 0.55 * (1 - i / 130);
    const r = v * (i === 0 ? a.r * 0.19 : (0.012 + 0.028 * Math.sin(i * 7.2) ** 2) * a.r);
    if (i % 5 === 0) shine(x, h, r * 2.4, hues[i % 6], v * 0.59);
    star(x, h, r, 0.71 * t + i, hues[i % 6], v);
  }
  flash(a, pulse(t, 0.6, 0.18), t, '#a6e8ff');
  flash(b, pulse(t, 0.77, 0.2), t);
}

function paint(t, layout, design, motion) {
  const { width, height, x, y, art } = layout;
  const at = ([cx, cy, s]) => ({ x: x + (art * cx) / 100, y: y + (art * cy) / 100, r: (art * s) / 2 });
  const a = at(design.main),
    b = design.small && at(design.small);
  ctx.setTransform(canvas.width / width, 0, 0, canvas.height / height, 0, 0);
  ctx.clearRect(0, 0, width, height);
  if (layout.img) {
    ctx.drawImage(layout.img, 0, 0, width, height);
    ctx.drawImage(design.img, ...layout.badge);
  }
  if (motion.draw === floatJewel && !reduced.matches) {
    floatJewel(design.img, x, y, art, t * driftMs, design === designs[current]);
    return;
  }
  ctx.drawImage(design.img, x, y, art, art);
  if (motion.draw === floatJewel) return;
  if (t <= 0 || t >= 1) return;
  ctx.save();
  if (layout.img) ctx.globalCompositeOperation = 'source-atop';
  motion.draw(t, layout, a, b);
  ctx.restore();
}
