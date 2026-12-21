// Shared by the live page and the GitHub Actions publisher. GitHub renders
// images without scripts or external resources, so the artwork travels inside.
export const feed = 'https://raw.githubusercontent.com/UplinkMessenger/Uplink/readme-status/';
export const colors = {passed:'#68edcc', failed:'#ff94a8', deferred:'#ffcf82', missing:'#d6bdff'};
export const dateLabel = iso => new Date(iso).toLocaleDateString('en-GB', {
  day:'numeric', month:'short', year:'numeric', timeZone:'UTC',
});

export function totals(rows) {
  const result = {passed:0, failed:0, deferred:0, missing:0};
  for (const {cases} of rows) for (const {state} of cases) {
    if (!Object.hasOwn(result, state)) throw Error('Unknown test status');
    result[state]++;
  }
  return result;
}

function escape(s) {
  return String(s).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;');
}

export function draw(report, background, mobile = false) {
  if (!/^data:image\/webp;base64,[a-zA-Z0-9+/]+=*$/.test(background)) throw Error('Expected a WebP background');
  const {rows, ended, relays, ok} = report;
  const cols = mobile ? 2 : 3;
  const lines = Math.ceil(rows.length / cols);
  const width = mobile ? 665 : 1100, height = mobile ? 762 : 753;
  const x0 = mobile ? 13 : 39, y0 = mobile ? 233 : 380;
  const top = mobile ? 104 : 74;
  const counts = totals(rows);
  const count = Object.values(counts).reduce((a,b)=>a+b, 0);
  const stats = Object.entries(counts).filter(([,n])=>n);
  const date = dateLabel(ended) + ' · ' + relays + ' relays';
  const title = ok ? 'E2E tests' : 'E2E tests · check run';
  const alt = [title,date,...stats.map(([key,n])=>n+' '+key)].join(' · ');
  function text(x,y,label,size,fill='#f2f6ff',align='start',weight=700) {
    return `<text x="${x}" y="${y}" font-size="${size}" font-weight="${weight}" fill="${fill}" text-anchor="${align}">${escape(label)}</text>`;
  }
  const body = rows.map(({label,cases}, index) => {
    const x = 22 + 320*Math.floor(index/lines), y = top + 36*(index%lines);
    const step = Math.min(6, 106/cases.length);
    const marks = cases.map(({state},j) =>
      `<rect x="${266-step*(cases.length-j)}" y="9" width="${step*.68}" height="12" rx="2" fill="${colors[state]}"/>`
    ).join('');
    const status = ['failed','missing','deferred','passed'].find(k=>cases.some(c=>c.state===k));
    return `<g transform="translate(${x} ${y})"><rect width="310" height="30" rx="8" fill="#f0f3ff" fill-opacity=".075"/>
      ${text(12,20,label,mobile ? 18 : 16)}${marks}${text(297,20,cases.length,mobile ? 18 : 16,colors[status],'end')}</g>`;
  });
  const size = stats.length > 3 ? 16 : 19;
  let right = 320*cols+11;
  const legend = [...stats].reverse().map(([key,n])=>{
    const label = n+' '+key;
    const part = text(right,mobile?87:43,label,size,colors[key],'end');
    right -= (label.length*.54+1.1)*size;
    return part;
  });
  if (stats.length < 4) legend.push(text(right,mobile?87:43,count+' cases',size,'#eef4ff','end'));
  const sx = (width-2*x0-2)/(320*cols+34), sy = (height-y0-(mobile?17:35))/(top+lines*36+14);
  return `<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="${width*2}" height="${height*2}" viewBox="0 0 ${width} ${height}" font-family="Inter,Arial,sans-serif">
  <title>Uplink · Talk freely with the people you love. ${escape(alt)}</title>
  <image width="${width}" height="${height}" xlink:href="${background}"/>
  <g transform="translate(${x0+1} ${y0+1}) scale(${sx} ${sy})">
    ${text(25,37,title,24)}${text(26,57,date,mobile ? 18 : 16,'#c7d3fa','start',500)}
    ${legend.join('')}${body.join('\n')}
  </g>
</svg>\n`;
}
