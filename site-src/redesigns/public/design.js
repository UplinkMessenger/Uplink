const $ = selector => document.querySelector(selector);
const all = selector => document.querySelectorAll(selector);
const reduced = matchMedia('(prefers-reduced-motion: reduce)');
const root = document.documentElement;
function note(feature) {
  // Only predefined feature names, never message contents or user input.
  window.uplinkStats?.('site_feature_preview', {design: root.dataset.design, feature});
}

const collapse = $('.rd-switch button');
function setDock(open){
  collapse.setAttribute('aria-expanded',String(open));
  collapse.setAttribute('aria-label',open ? 'Collapse design controls' : 'Compare designs');
}
if(collapse){
  setDock(innerWidth>760);
  collapse.onclick = () => setDock(collapse.getAttribute('aria-expanded')!=='true');
}
const burger = $('.pv-burger');
if(burger){
  $('#pv-drawer').addEventListener('click',e=>{
    if(e.target.closest('a')&&burger.getAttribute('aria-expanded')==='true') burger.click();
  });
  document.addEventListener('keydown',e=>{
    if(e.key==='Escape' && burger.getAttribute('aria-expanded')==='true') {
      burger.click();
      burger.focus();
    }
  });
}
function updateShots() {
  for(const img of all('[data-shot]')) img.src=`/design/screens/${img.dataset.shot}-${root.dataset.theme==='light'?'light':'dark'}.png`;
}
updateShots();
new MutationObserver(updateShots).observe(root,{attributes:true,attributeFilter:['data-theme']});

for(const group of all('[data-switch]')){
  for(const b of group.querySelectorAll('[data-choice]')) b.onclick=()=>{
    for(const other of group.querySelectorAll('[data-choice]')) other.setAttribute('aria-pressed',String(b===other));
    for(const pane of group.querySelectorAll('[data-pane]')) pane.hidden = pane.dataset.pane!==b.dataset.choice;
    if(group.dataset.switch==='plugins') stopPad();
    note(b.dataset.choice);
  };
}

for(const b of all('[data-network]')) b.onclick=()=>{
  for(const chip of all('[data-network]')) chip.setAttribute('aria-pressed',String(b===chip));
  for(const row of all('[data-service]')) row.hidden=b.dataset.network!=='All' && b.dataset.network!==row.dataset.service;
  note('filter');
};
for(const b of all('.rd-pack button')) b.onclick=()=>{
  for(const item of all('.rd-pack button')) item.setAttribute('aria-pressed',String(b===item));
  const image=b.querySelector('img').cloneNode();
  $('.rd-sent').replaceChildren(image);
  if(!reduced.matches) image.animate([{scale:'.65',opacity:0},{scale:'1.08',offset:.7},{scale:1,opacity:1}],{duration:300});
  note('sticker');
};

let pad;
function stopPad(){
  pad?.pause();
  pad=null;
  for(const b of all('[data-pad]')) b.setAttribute('aria-pressed','false');
}
for(const b of all('[data-pad]')) b.onclick=()=>{
  const active=b.getAttribute('aria-pressed')==='true';
  stopPad();
  if(active) return;
  const sound=new Audio('/design/'+b.dataset.pad+'.wav');
  const status=$('.rd-tool-preview [role=status]');
  pad=sound;
  sound.volume=.45;
  b.setAttribute('aria-pressed','true');
  status.textContent='';
  sound.onended=()=>{if(pad===sound) stopPad()};
  sound.play().catch(()=>{if(pad===sound){stopPad();status.textContent='Audio unavailable.'}});
  note('soundboard');
};

function mixer(box){
  const play=box.querySelector('[data-play]');
  let ctx, playing=false, frame=0, time=0;
  const tracks=Array.from(all('.rd-track'),row=>{
    const mute=row.querySelector('button'), volume=row.querySelector('input');
    const t={row,offset:Number(row.dataset.start)};
    t.update=()=>{
      const level=mute.getAttribute('aria-pressed')==='true'?0:Number(volume.value)/100;
      if(t.gain) t.gain.gain.setTargetAtTime(level*.65,ctx.currentTime,.01);
    };
    mute.onclick=()=>{mute.setAttribute('aria-pressed', String(mute.getAttribute('aria-pressed')!=='true')); t.update()};
    volume.oninput=t.update;
    return t;
  });
  function stop(){
    cancelAnimationFrame(frame);
    for(const t of tracks) { t.source?.stop(); t.source?.disconnect(); t.gain?.disconnect(); }
    play.querySelector('span').textContent='Play mix';
    playing=false;
  }
  function tick(){
    const elapsed=Math.min(5.5,Math.max(0,ctx.currentTime-time));
    box.style.setProperty('--at',elapsed/5.5*100+'%');
    box.querySelector('output').textContent=elapsed.toFixed(1)+' / 5.5 s';
    if(elapsed>=5.5)stop();
    else frame=requestAnimationFrame(tick);
  }
  play.onclick=async()=>{
    if(playing) return stop();
    play.disabled=true;
    const status=box.querySelector('[role=status]');
    status.textContent='';
    try{
      ctx??=new AudioContext();
      await ctx.resume();
      await Promise.all(tracks.map(async t=>{
        if(!t.clip) {
          const response=await fetch('/design/'+t.row.dataset.sound+'.wav');
          t.clip=await ctx.decodeAudioData(await response.arrayBuffer());
        }
      }));
      if(document.hidden) return;
      time=ctx.currentTime+.05;
      for(const t of tracks){
        t.source=ctx.createBufferSource();
        t.source.buffer=t.clip;
        t.gain=ctx.createGain();
        t.gain.gain.value=0;
        t.update();
        t.source.connect(t.gain).connect(ctx.destination);
        t.source.start(time+t.offset);
      }
      playing=true;
      play.querySelector('span').textContent='Stop mix';
      tick();
      note('mix');
    }catch{
      stop();
      status.textContent='Couldn’t play the mix. Check that audio is allowed and try again.';
    }finally{play.disabled=false}
  };
  document.addEventListener('visibilitychange',()=>{if(document.hidden && playing)stop()});
}
if($('.rd-mix'))mixer($('.rd-mix'));

function cinema(box){
  const play=box.querySelector('[data-play]'), seek=box.querySelector('input'), image=box.querySelector('img');
  const slides=[
    ['garden','Relay garden above a waterfall'],['archipelago','Radio towers on floating islands'],
    ['orbitals','A satellite in low orbit'],['outpost','Observatory on the blue dunes'],['crater','Crystal lake on a moon'],
  ];
  let t=0,frame=0,start=0,index=0;
  function pause(){
    cancelAnimationFrame(frame);frame=0;
    play.classList.remove('playing');
    play.setAttribute('aria-label','Play slideshow');
  }
  function render(){
    const next=Math.min(4,Math.floor(t/3));
    if(next!==index){
      index=next;
      image.src='/design/art/'+slides[index][0]+'.webp';
      image.alt=slides[index][1];
    }
    seek.value=t;
    box.querySelector('output').textContent='0:'+String(Math.floor(t)).padStart(2,'0')+' / 0:15';
  }
  function tick(now){
    t=Math.min(15,(now-start)/1000);
    render();
    if(t>=15)pause();
    else frame=requestAnimationFrame(tick);
  }
  play.onclick=()=>{
    if(frame) return pause();
    if(t>=15)t=0;
    start=performance.now()-t*1000;
    play.classList.add('playing');
    play.setAttribute('aria-label','Pause slideshow');
    frame=requestAnimationFrame(tick);
    note('watch');
  };
  seek.oninput=()=>{t=Number(seek.value);start=performance.now()-t*1000;render()};
  document.addEventListener('visibilitychange',()=>{if(document.hidden)pause()});
}
if($('.rd-film'))cinema($('.rd-film'));

function room(map){
  let x=50,y=50;
  function move(a,b){
    x=Math.max(12,Math.min(88,a));y=Math.max(17,Math.min(83,b));
    map.style.setProperty('--x',x+'%');
    map.style.setProperty('--y',y+'%');
    const people=[];
    for(const f of all('.rd-friend')){
      const distance=Math.hypot(parseFloat(f.style.left)-x,(parseFloat(f.style.top)-y)*map.offsetHeight/map.offsetWidth);
      f.classList.toggle('far',distance>38);
      if(distance<=38)people.push(f.dataset.person);
    }
    $('.rd-listening output').textContent=people.length?'In range · '+people.join(', '):'No one in range';
  }
  map.onclick=e=>{
    const r=map.getBoundingClientRect();
    move(100*(e.clientX-r.left)/r.width,100*(e.clientY-r.top)/r.height);
    note('open_space');
  };
  map.onkeydown=e=>{
    const delta={ArrowUp:[0,-6],ArrowDown:[0,6],ArrowLeft:[-6,0],ArrowRight:[6,0]}[e.key];
    if(delta){e.preventDefault();move(x+delta[0],y+delta[1])}
  };
  move(46,50);
  new ResizeObserver(()=>move(x,y)).observe(map);
}
if($('.rd-map'))room($('.rd-map'));

// Near and far islands have independent drift and depth. The beam is pinned
// to each beacon in scene coordinates, including during resize and scroll.
function islands(scene){
  const west=scene.querySelector('.west'),east=scene.querySelector('.east');
  const path=scene.querySelector('path'), button=$('.rd-freeze');
  const rocks=[...scene.querySelectorAll('.rd-rock')];
  let shown=false,paused=false,frame=0,last=0,time=0;
  let px=0,py=0,x=0,y=0;
  function draw(now){
    const still=reduced.matches;
    if(!still && !paused)time+=last?Math.min(64,now-last)/1000:0;
    last=now;
    const r=scene.getBoundingClientRect();
    x=still?0:x+(px-x)*.052;
    y=still?0:y+(py+Math.max(-.6,Math.min(.7,-r.top/innerHeight))-y)*.055;
    function shift(el,depth,phase){
      const dx=still?0:depth*(x*12+2*Math.cos(time*.54+phase));
      const dy=still?0:depth*(y*21+8*Math.sin(time*.86+phase));
      el.style.transform=`translate3d(${dx}px,${dy}px,0)`;
      return [el.offsetLeft+dx,el.offsetTop+dy];
    }
    const [x1,y1]=shift(west,1,0),[x2,y2]=shift(east,.81,2.3);
    rocks.forEach((el,i)=>shift(el,.18+i*.103,i*1.3));
    const a=x1+west.offsetWidth*.623,b=y1+west.offsetHeight*.074;
    const c=x2+east.offsetWidth*.377,d=y2+east.offsetHeight*.074;
    path.setAttribute('d',`M ${a},${b} Q ${r.width*.45},${Math.max(b,d)+r.height*.19} ${c},${d}`);
    frame=still||paused||document.hidden||!shown?0:requestAnimationFrame(draw);
  }
  function sync(){
    cancelAnimationFrame(frame);
    last=0;
    draw(performance.now());
  }
  scene.parentElement.addEventListener('pointermove',e=>{
    if(e.pointerType==='touch')return;
    px=e.clientX/innerWidth-.5;py=e.clientY/innerHeight-.5;
  });
  scene.parentElement.addEventListener('pointerleave',()=>{px=0;py=0});
  button.onclick=()=>{
    paused=!paused;
    button.setAttribute('aria-pressed',String(paused));
    button.title=paused?'Resume island motion':'Pause island motion';
    button.setAttribute('aria-label',button.title);
    sync();
  };
  new ResizeObserver(sync).observe(scene);
  new IntersectionObserver(([entry])=>{shown=entry.isIntersecting;sync()}).observe(scene);
  document.addEventListener('visibilitychange',sync);
  reduced.addEventListener('change',sync);
  sync();
}
if($('.rd-scene'))islands($('.rd-scene'));

