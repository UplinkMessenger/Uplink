import { colors, dateLabel, draw, feed, totals } from './banner.mjs';

const el = id => document.getElementById(id);
const repo = 'https://github.com/UplinkMessenger/Uplink';
const layouts = ['desktop','mobile'];
let report, images, loading = false;
let format = matchMedia('(max-width:470px)').matches ? 1 : 0;

function node(tag, text, color) {
  const item = document.createElement(tag);
  if (text) item.textContent = text;
  if (color) item.style.color = color;
  return item;
}

function stats(rows) {
  return Object.entries(totals(rows)).filter(([,n])=>n).map(([key,n])=>[key,n+' '+key]);
}

function list() {
  if (!report) return;
  const q = el('search').value.trim().toLowerCase();
  const state = el('filter').value.toLowerCase();
  const suites = el('suites');
  const open = new Set([...suites.querySelectorAll('details[open] strong')].map(n=>n.textContent));
  suites.replaceChildren();
  for (const row of report.rows) {
    const cases = row.cases.filter(t=>(!state || state===t.state) && (row.label+' '+t.name).toLowerCase().includes(q));
    if (!cases.length) continue;
    const details = node('details'), title = node('summary'), bars = node('div'), items = node('ul');
    bars.className = 'marks';
    for (const t of cases) {
      const mark = node('i');
      mark.style.backgroundColor = colors[t.state];
      bars.append(mark);
      const line = node('li',t.name);
      line.append(node('span',t.state,colors[t.state]));
      items.append(line);
    }
    title.append(node('strong',row.label),bars,node('small',stats([{cases}]).map(s=>s[1]).join(' · ')));
    details.append(title,items);
    details.open = q || state ? true : open.has(row.label);
    suites.append(details);
  }
  if (!suites.childElementCount) suites.append(node('p','No tests match these filters.'));
}

function display(index) {
  format = index;
  layouts.forEach((id,i)=>el(id).setAttribute('aria-pressed',String(index===i)));
  const name = index ? 'uplink-mobile.svg' : 'uplink.svg';
  el('preview').parentElement.classList.toggle('phone',!!index);
  el('preview').src = el('save').href = images?.[index] ?? feed+name;
  el('save').download = name;
}

async function background(name) {
  const resp = await fetch(name);
  if (!resp.ok) throw Error('Artwork unavailable');
  const file = new FileReader();
  const done = new Promise((resolve,reject)=>{ file.onload=()=>resolve(file.result); file.onerror=reject; });
  file.readAsDataURL(await resp.blob());
  return done;
}

async function refresh() {
  if (document.hidden || loading) return;
  loading = true;
  try {
    const response = await fetch(feed+'latest.json?minute='+Math.floor(Date.now()/60000),
      {cache:'no-store',signal:AbortSignal.timeout(15000)});
    if (!response.ok) throw Error('Report unavailable');
    const data = await response.json();
    if (!/^\d+$/.test(data.run) || !/^[a-f0-9]{40}$/.test(data.sha)) throw Error('Invalid report');
    if (!report || data.ended > report.ended) {
      const layers = await Promise.all(['sky.webp','sky-mobile.webp'].map(background));
      const art = layers.map((bg,i)=>draw(data,bg,!!i));
      const old = images;
      images = art.map(svg=>URL.createObjectURL(new Blob([svg],{type:'image/svg+xml'})));
      display(format);
      old?.forEach(url=>URL.revokeObjectURL(url));
      report = data;
      const summary = stats(report.rows);
      const cases = data.rows.reduce((n, row) => n + row.cases.length, 0);
      el('suite-heading').textContent = data.rows.length+' suites · '+cases+' tests';
      el('preview').alt = 'Uplink end-to-end tests · '+summary.map(s=>s[1]).join(', ');
      el('counts').replaceChildren(...summary.map(([key,label])=>node('span',label,colors[key])));
      el('meta').textContent = dateLabel(data.ended)+' at '+data.ended.slice(11,16)+' UTC · '+data.relays+' relays';
      el('note').textContent = !data.ok ? 'This run needs attention. Check the report for details.' :
        totals(data.rows).deferred ? 'Deferred suites include '+data.rows.filter(row=>totals([row]).deferred).map(row=>row.label).join(' and ')+'.' : 'All tests in the inventory passed.';
      el('run').href = repo+'/actions/runs/'+data.run;
      el('run').textContent = 'View run '+data.run+' ↗';
      el('inventory').href = repo+'/blob/'+data.sha+'/tool/ci/live_cases.json';
      list();
    }
    el('refresh').textContent = 'Checks for a new report every minute.';
  } catch {
    if (!report) el('meta').textContent = 'The latest report is unavailable. Check GitHub for results.';
    el('refresh').textContent = (report ? 'Showing the last available report. ' : '')+'Retrying in a minute.';
  } finally { loading = false; }
}

layouts.forEach((id,i)=>el(id).onclick=()=>display(i));
el('search').oninput = el('filter').onchange = list;
display(format);
refresh();
setInterval(refresh,60000);
document.addEventListener('visibilitychange',refresh);
