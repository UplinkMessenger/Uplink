// Shared with the offline Stardust for Two preview. Keep the pass coordinates
// and timings in sync with StardustIcon and StardustPass.
const reduced = matchMedia('(prefers-reduced-motion: reduce)');
const canvas = document.querySelector('#frame');
const ctx = canvas.getContext('2d');
const driftMs = 36000;

// Measure the stationary wrapper so the transform can't feed back into pointer position.
const area = document.querySelector('.stardust-area');
function resetLight() {
  area.classList.remove('lit');
  area.style.removeProperty('--turn');
  area.style.removeProperty('--spot');
}
function follow(event) {
  if (reduced.matches || event.pointerType === 'touch' || area.classList.contains('icon')) return;
  const bounds = area.getBoundingClientRect();
  const x = clamp((event.clientX - bounds.left) / bounds.width) * 2 - 1;
  const y = clamp((event.clientY - bounds.top) / bounds.height) * 2 - 1;
  area.classList.add('lit');
  area.style.setProperty('--turn', 'rotateX(' + y * .055 + 'rad) rotateY(' + -x * .065 + 'rad)');
  area.style.setProperty('--spot', 'translate(' + x * 25 + '%, ' + y * 25 + '%)');
}
area.addEventListener('pointerenter', follow);
area.addEventListener('pointermove', follow);
area.addEventListener('pointerleave', resetLight);
area.addEventListener('pointercancel', resetLight);
window.addEventListener('blur', resetLight);
reduced.addEventListener('change', resetLight);

const tau = Math.PI * 2;
const clamp = (n) => Math.max(0, Math.min(1, n));

// Clip along the gaps in the transparent artwork. The three pieces follow
// different paths without changing the size of the card or the label icon.
function floatJewel(img, x, y, size, time, split = true) {
  const t = (time / driftMs) * tau;
  const parts = [
    [.011 * Math.sin(4 * t), .019 * Math.sin(6 * t)],
    [.022 * Math.sin(6 * t + 1.1), .032 * Math.sin(8 * t + 2.3)],
    [.029 * Math.sin(7 * t + 2.6), .038 * Math.sin(9 * t - 1.1)],
  ];
  if (!split) {
    ctx.drawImage(img, x + parts[0][0] * size, y + parts[0][1] * size, size, size);
    return;
  }
  parts.forEach(([dx, dy], i) => {
    ctx.save();
    ctx.translate(x + dx * size, y + dy * size);
    ctx.scale(size, size);
    ctx.beginPath();
    if (i === 0) ctx.rect(0, 0, 1, 1);
    if (i !== 2) ctx.rect(.59, 0, .41, .4);
    if (i !== 0) ctx.rect(.59, 0, .12, .15);
    ctx.clip('evenodd');
    ctx.drawImage(img, 0, 0, 1, 1);
    ctx.restore();
  });
}

// On the download page the original image doubles as a motion-free fallback.
const image = document.querySelector('.star img');
if (image && ctx) {
  let previous, request, time = 0;
  function tick(now) {
    if (previous != null) time += now - previous;
    previous = now;
    const size = canvas.width / 1.12;
    ctx.clearRect(0, 0, canvas.width, canvas.height);
    floatJewel(image, .06 * size, .06 * size, size, time);
    request = requestAnimationFrame(tick);
  }
  function sync() {
    cancelAnimationFrame(request);
    previous = null;
    const animate = !document.hidden && !reduced.matches && image.naturalWidth > 0;
    canvas.hidden = !animate;
    image.style.visibility = animate ? 'hidden' : '';
    if (animate) request = requestAnimationFrame(tick);
  }
  image.addEventListener('load', sync);
  document.addEventListener('visibilitychange', sync);
  reduced.addEventListener('change', sync);
  sync();
}
