import {concepts, number, icon} from './concepts.mjs';

export function gallery(){
  return `<!doctype html><html lang="en"><head>
  <meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
  <meta name="robots" content="noindex,nofollow"><title>Uplink · Design gallery</title>
  <link rel="icon" href="/icon.png"><link rel="stylesheet" href="gallery.css"></head>
  <body><header><div><img src="/art/uplink-logo.webp" alt="Uplink"><span>Design gallery</span>
    <a href="islands/">Floating islands</a><a href="/">Current site ${icon('square-arrow-out-up-right')}</a></div></header>
  <main>
    <div class="lead"><div><h1>Ten ways into <em>Uplink.</em></h1>
    <p>Open a design to try it, or <a href="orbit/frames/"><u>compare ten Orbit headers with live chat</u></a>.</p></div>
    <div class="modes"><button aria-pressed="true">${icon('laptop')} Desktop</button><button aria-pressed="false">${icon('smartphone')} Mobile</button></div></div>
    <div class="grid">${concepts.map((d,i)=>`<a id="${d.id}" href="${d.id}/">
      <div class="view"><img ${i<2?'':'loading="lazy"'} width="1440" height="900" src="thumbs/${d.id}.webp" alt="${d.title} homepage"></div>
      <div class="info"><small>${number(i)}</small><div><h2>${d.title}</h2><p>${d.intro}</p></div>${icon('arrow-left')}</div></a>`).join('')}
    </div>
    <section><h2>Artwork</h2><p>Open a background at full size. The mascot is a separate layer in the designs.</p>
    <p><a href="islands/">View floating islands ↗</a> · <a href="/design/art/archipelago-transparent.png" download>Download transparent PNG ↓</a></p><div class="art">${['archipelago','garden','coral','aurora','observatory','crater','outpost','orbitals'].map(name=>`<a href="/design/art/${name}.webp" target="_blank" rel="noopener"><img loading="lazy" src="/design/art/${name}.webp" alt="${name}"></a>`).join('')}</div></section>
  </main>
  <script>
    const modes = [...document.querySelectorAll('button')];
    function set(mobile) {
      document.body.classList.toggle('mobile',mobile);
      modes.forEach((el,i)=>el.setAttribute('aria-pressed',String(Boolean(i)===mobile)));
      document.querySelectorAll('.grid a').forEach(a=>a.querySelector('img').src='thumbs/'+a.id+(mobile?'-mobile':'')+'.webp');
    }
    modes.forEach((el,i)=>el.addEventListener('click',()=>set(Boolean(i))));
  </script></body></html>`;
}
