// Switches the Crystal Valley preview between its views, backgrounds and speeds. Half speed is made by the server
// (tool/cosmetic_motion/serve.mjs), so that button is hidden when the page is opened as a file.
const root = document.documentElement;
const $ = selector => document.querySelector(selector);
const all = selector => document.querySelectorAll(selector);
const assets = {
  frame: ['frames','736 × 928'],
  avatar: ['decorations','768 × 768'],
  nameplate: ['nameplates','736 × 184']
};
const reduced = matchMedia('(prefers-reduced-motion: reduce)');
let speed = reduced.matches ? '0' : '1';
const localFile = location.protocol === 'file:';
if (localFile) $('[data-speed=".5"]').hidden = true;
function select(group, key, value) {
  for (const item of all(group)) item.setAttribute('aria-pressed',item.dataset[key]===value);
}

function show() {
  const v = root.dataset.view;
  const original = root.classList.contains('view-original');
  select('nav button','view',v);
  select('.speeds button','speed',speed);
  $('#original').setAttribute('aria-pressed',original);
  for (const control of all('.options button,.options input,.speeds button')) control.disabled=original;
  $('#name').disabled = original || v==='frame' || v==='avatar';
  for (const [id,[folder]] of Object.entries(assets)) {
    const img = $('.'+id+' img');
    const file = 'flutter/'+folder+'/crystal-valley';
    const src = speed==='0' ? file+'.png' :
      v==='profile' && speed==='1' ? file+'.webp' : id+'.apng'+(speed==='.5'?'?slow':'');
    if (img.getAttribute('src')!==src) img.src=src;
  }
  const save = $('#save');
  save.hidden = original || !assets[v];
  if (assets[v]) {
    save.href = v+'.apng';
    save.download = 'crystal-valley-'+v+'.apng';
  }
  const kind = v==='profile' ? 'Sample profile' : v==='set' ? 'Full set' : assets[v][1];
  const fileType = v==='profile' && speed==='1' ? 'WebP' : 'APNG';
  $('#info').textContent = original ? 'Original design · 1536 × 1024' : kind + ' · ' +
    (speed==='0' ? 'Still PNG' : fileType+' · '+(speed==='1'?'5 s loop · 24 fps':'Half speed'));
  fitText();
}

function fitText() {
  const name = $('#name').value.trim();
  const label = $('.nameplate span');
  label.textContent = name;
  label.style.removeProperty('font-size');
  if (label.clientWidth>0 && label.scrollWidth>label.clientWidth) {
    label.style.fontSize = Math.max(4.8, 8.85 * label.clientWidth / label.scrollWidth)+'cqw';
  }
  $('.initial').textContent = [...name][0]?.toUpperCase() || '';
  $('.handle').textContent = name ? '@'+name.toLowerCase().replaceAll(' ','') : '';
}

for (const button of all('nav button')) button.onclick=()=>{
  root.classList.remove('view-original');
  root.dataset.view=button.dataset.view;
  show();
};
for (const button of all('.swatches button')) button.onclick=()=>{
  root.dataset.bg=button.dataset.bg;
  select('.swatches button','bg',root.dataset.bg);
};
for (const button of all('.speeds button')) button.onclick=()=>{
  speed=button.dataset.speed;
  show();
};
$('#original').onclick=()=>{root.classList.toggle('view-original');show()};
$('#name').oninput=fitText;
new ResizeObserver(fitText).observe($('.nameplate'));
document.fonts.ready.then(fitText);
reduced.addEventListener('change',e=>{speed=e.matches?'0':'1';show()});
show();
