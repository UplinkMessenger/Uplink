import { colors, dateLabel, draw, feed, totals } from './banner.mjs';
import { drawProject, projects, projectAsset, projectName, projectFeed, status } from './projects.mjs';

const el = id => document.getElementById(id);
const selected = projectName(new URLSearchParams(location.search).get('repo'));
const project = Object.hasOwn(projects, selected) ? projects[selected] : null;
const repo = 'https://github.com/UplinkMessenger/' + (project ? selected : 'Uplink');
const source = project ? projectFeed : feed;
const json = (project ? selected : 'latest') + '.json';
const layouts = ['desktop','mobile'];
let report, images, loading = false;
let format = !project && matchMedia('(max-width:470px)').matches ? 1 : 0;

function node(tag, text, color) {
  const item = document.createElement(tag);
  if (text) item.textContent = text;
  if (color) item.style.color = color;
  return item;
}

function label(state) {
  if (project && state === 'deferred') return 'skipped';
  if (project && state === 'missing') return 'incomplete';
  return state;
}

for (const [key, item] of Object.entries(projects)) {
  el('project').add(new Option(item.title, key));
}
el('project').value = project ? selected : '';
el('project').onchange = event => {
  const key = event.target.value;
  location.assign(location.pathname + (key ? '?repo=' + encodeURIComponent(key) : ''));
};

if (project) {
  document.title = project.title + ' CI · Uplink';
  document.querySelector('h1').textContent = project.title + ' CI';
  document.querySelector('figure').classList.add('project');
  document.querySelector('.formats').remove();
  el('docs').href = project.docs;
  el('source').href = repo;
  el('preview').alt = project.title + ' CI results';
  el('run').href = repo + '/actions/workflows/' + project.workflow;
  el('suite-heading').textContent = 'Workflow steps';
  el('search').placeholder = 'Search steps';
  el('search').setAttribute('aria-label', 'Search steps');
  const options = el('filter').options;
  options[3].value = 'deferred';
  options[3].text = 'Skipped';
  options[4].value = 'missing';
  options[4].text = 'Incomplete';
  el('legend').textContent = 'Each mark is a workflow step. Setup, cleanup and successful unnamed actions are omitted. The badge shows the overall workflow result.';
  el('inventory').textContent = 'Workflow ↗';
  el('inventory').href = repo + '/blob/main/.github/workflows/' + project.workflow;
}

function stats(rows) {
  return Object.entries(totals(rows)).filter(([,n])=>n).map(([key,n])=>[key,n+' '+label(key)]);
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
    if (!cases.length && (!project || row.cases.length || q || state)) continue;
    const details = node('details'), title = node('summary'), bars = node('div'), items = node('ul');
    bars.className = 'marks';
    for (const t of cases) {
      const mark = node('i');
      mark.style.backgroundColor = colors[t.state];
      bars.append(mark);
      const line = node('li',t.name);
      line.append(node('span',label(t.state),colors[t.state]));
      items.append(line);
    }
    const counts = stats([{cases}]).map(s=>s[1]).join(' · ');
    const heading = node('strong', row.label);
    if (project && row.state !== 'passed') heading.append(node('span', ' · ' + label(row.state), colors[row.state]));
    title.append(heading,bars,node('small',counts || 'No steps reported'));
    details.append(title,items);
    details.open = q || state || (project && report.rows.length === 1) ? true : open.has(row.label);
    suites.append(details);
  }
  if (!suites.childElementCount) suites.append(node('p','No results match these filters.'));
}

function display(index) {
  format = index;
  if (!project) layouts.forEach((id,i)=>el(id).setAttribute('aria-pressed',String(index===i)));
  const name = project ? selected + '.svg' : index ? 'uplink-mobile.svg' : 'uplink.svg';
  el('preview').parentElement.classList.toggle('phone',!!index);
  el('preview').src = el('save').href = images?.[index] ?? source+name;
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
    const response = await fetch(source+json+'?minute='+Math.floor(Date.now()/60000),
      {cache:'no-store',signal:AbortSignal.timeout(15000)});
    if (!response.ok) throw Error('Report unavailable');
    const data = await response.json();
    if (!/^\d+$/.test(data.run) || !/^[a-f0-9]{40}$/.test(data.sha)) throw Error('Invalid report');
    if (project && data.repo !== selected) throw Error('Unexpected project');
    const newer = report && project && data.run !== report.run
      ? Number(data.run) > Number(report.run)
      : !report || data.ended > report.ended;
    if (newer) {
      const art = project
        ? [drawProject(data, await background('projects/' + projectAsset(selected) + '.webp'))]
        : (await Promise.all(['sky.webp','sky-mobile.webp'].map(background))).map((bg,i)=>draw(data,bg,!!i));
      const old = images;
      images = art.map(svg=>URL.createObjectURL(new Blob([svg],{type:'image/svg+xml'})));
      display(format);
      old?.forEach(url=>URL.revokeObjectURL(url));
      report = data;
      const summary = stats(report.rows);
      const cases = data.rows.reduce((n, row) => n + row.cases.length, 0);
      const when = dateLabel(data.ended)+' at '+data.ended.slice(11,16)+' UTC';
      el('counts').replaceChildren(...summary.map(([key,text])=>node('span',text,colors[key])));
      el('run').href = repo+'/actions/runs/'+data.run;
      el('run').textContent = 'View run '+data.run+' ↗';
      if (project) {
        const [result, color] = status(data);
        const jobs = data.rows.length;
        el('suite-heading').textContent = jobs + (jobs === 1 ? ' job' : ' jobs') + ' · ' + cases + (cases === 1 ? ' step' : ' steps');
        el('preview').alt = project.title + ' CI · ' + result + ' · ' + summary.map(s=>s[1]).join(', ');
        const passed = totals(data.rows).passed;
        const detail = cases ? passed + ' of ' + cases + (cases === 1 ? ' step' : ' steps') + ' passed' : 'No steps reported';
        el('counts').replaceChildren(node('span',detail,color));
        if (result !== 'Passed') el('counts').prepend(node('span',result,color));
        el('meta').textContent = when + ' · ' + data.sha.slice(0,7);
        el('note').textContent = 'Latest completed CI run for a push to main.';
        el('inventory').href = repo + '/blob/' + data.sha + '/.github/workflows/' + project.workflow;
      } else {
        el('suite-heading').textContent = data.rows.length+' suites · '+cases+' tests';
        el('preview').alt = 'Uplink end-to-end tests · '+summary.map(s=>s[1]).join(', ');
        el('meta').textContent = when+' · '+data.relays+' relays';
        el('note').textContent = !data.ok ? 'This run needs attention. Check the report for details.' :
          totals(data.rows).deferred ? 'Deferred suites include '+data.rows.filter(row=>totals([row]).deferred).map(row=>row.label).join(' and ')+'.' : 'All tests in the inventory passed.';
        el('inventory').href = repo+'/blob/'+data.sha+'/tool/ci/live_cases.json';
      }
      list();
    }
    el('refresh').textContent = project ? 'Results refresh every 30 minutes. This page checks for updates every minute.' : 'Checks for a new report every minute.';
  } catch {
    if (!report) el('meta').textContent = 'The latest report is unavailable. Check GitHub for results.';
    el('refresh').textContent = (report ? 'Showing the last available report. ' : '')+'Retrying in a minute.';
  } finally { loading = false; }
}

if (!project) layouts.forEach((id,i)=>el(id).onclick=()=>display(i));
el('search').oninput = el('filter').onchange = list;
display(format);
refresh();
setInterval(refresh,60000);
document.addEventListener('visibilitychange',refresh);
