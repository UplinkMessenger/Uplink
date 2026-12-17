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
  const wide=matchMedia(root.hasAttribute('data-frame')?'(min-width:1300px)':'(min-width:761px)');
  setDock(wide.matches);
  wide.addEventListener('change',()=>setDock(wide.matches));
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

// Keep the beam ends on the painted lights as each island drifts.
function islands(scene){
  const main=scene.querySelector('.rd-relay-main'), sides=scene.querySelector('.rd-relay-sides');
  const horizon=scene.querySelector('.rd-relay-far'), controls=all('.rd-freeze, .gt-motion, .fx-motion');
  // Normalized beacon positions in each painted island.
  const stations=[
    ['distant',[.445,.114]],['far',[.772,.121]],['small',[.56,.04]],['middle',[.633,.138]],
    ['tiny',[.694,.136]],['ridge',[.53,.035]],['arch',[.723,.128]],
    ['west',[.616,.074],1,0],['east',[.304,.063],.81,2.3],
  ].map(([name,[u,v],depth,phase],i)=>({
    name,el:scene.querySelector('.'+name),u,v,depth:depth??.18+i*.071,phase:phase??i*1.3,
  }));
  const clouds=scene.querySelector('.rd-clouds'), mist=scene.querySelector('.rd-vapour');
  const cirrus=scene.querySelector('.rd-cirrus');
  const blades=scene.querySelectorAll('.rd-rotor'), water=scene.querySelectorAll('.rd-water path');
  const sock=scene.querySelector('.rd-sock'), tail=scene.querySelector('.rd-tail');
  const telescope=scene.querySelector('.rd-telescope');
  const meteors=scene.querySelectorAll('.rd-shower i');
  // Constant-speed details can run on the browser's animation timeline.
  // Preserve every blade's angle and each stream's dash length and phase.
  const loops=[
    ...Array.from(blades,(blade,i)=>blade.animate({
      transform:[`rotate(${i*46}deg)`,`rotate(${i*46+360}deg)`]
    },{duration:360000/[18,13,21][i],iterations:Infinity})),
    ...Array.from(water,(line,i)=>{
      const period=i<4?69:138;
      const offset=-period*(i*.23%1);
      return line.animate({strokeDashoffset:[offset+'px',(offset-period)+'px']},
        {duration:1000/(1.06+i*.09),iterations:Infinity});
    }),
  ];
  let shown=false,paused=false,frame=0,last=0,time=0;
  const hero=scene.parentElement;
  // The chat bubbles share the beacon coordinates used to paint the beams.
  for(const station of stations){
    station.bubble=hero.querySelector('[data-station="'+station.name+'"]');
  }
  let px=0,py=0,x=0,y=0;
  let bounds,angle;
  // Movement is internal to the scene. Read its geometry only when the
  // viewport changes, before updating any transforms or SVG paths.
  window.addEventListener('scroll',()=>{bounds=null},{passive:true});
  function draw(now){
    const still=reduced.matches;
    if(!still && !paused)time+=last?Math.min(64,now-last)/1000:0;
    last=now;
    const r=bounds??=scene.getBoundingClientRect();
    if(still){x=y=time=0}
    else if(!paused){
      x+=(px-x)*.052;
      y+=(py+Math.max(-.6,Math.min(.7,-r.top/innerHeight))-y)*.055;
    }
    function shift(el,depth,phase){
      const dx=still?0:depth*(x*12+2*Math.cos(time*.54+phase));
      const dy=still?0:depth*(y*21+8*Math.sin(time*.86+phase));
      el.style.translate=`${dx}px ${dy}px`;
      return [dx,dy];
    }
    const lights={};
    for(const station of stations){
      const [dx,dy]=shift(station.el,station.depth,station.phase);
      lights[station.name]=[station.x+dx,station.y+dy];
      if(station.bubble)station.bubble.style.transform='translate3d('+(station.x+dx)+'px,'+(station.y+dy)+'px,0)';
    }
    shift(mist,.62,4.6);
    shift(cirrus,1.13,5.2);
    cirrus.style.transform=`translateX(${Math.sin(time*.21)*1.8}%)`;
    shift(clouds,1.36,2.6);
    const gust=Math.sin(time*1.7)*5+Math.sin(time*3.9)*2;
    sock.setAttribute('transform',`rotate(${gust})`);
    tail.setAttribute('transform',`rotate(${Math.sin(time*3.9-.9)*8+gust} 61 8)`);
    // Three observing positions. A cosine ease stops the barrel at each one.
    const bearing=[0,14,-8,0], step=Math.floor(time/14)%3;
    const sweep=(1-Math.cos(Math.PI*Math.min(1,Math.max(0,(time%14-4)/5))))/2;
    const nextAngle=bearing[step]+(bearing[step+1]-bearing[step])*sweep;
    if(nextAngle!==angle){
      angle=nextAngle;
      telescope.style.rotate=angle+'deg';
    }
    meteors.forEach((el,i)=>{
      const p=(time+[.66,.48,4.8][i])%[8,8,12][i]/[1.65,1.4,1.85][i];
      if(p>=1){
        if(el.style.opacity!=='0')el.style.opacity='0';
        return;
      }
      const x0=[.96,.93,.63][i],y0=[-.045,.03,-.02][i];
      const distance=p*r.width*[.65,.45,.55][i];
      el.style.transform=`translate3d(${x0*r.width-distance}px,${y0*r.height+distance*.43}px,0) rotate(-23.27deg)`;
      el.style.opacity=String(Math.min(1,p*4,(1-p)*3));
    });
    function arc([a,b],[c,d],bow){
      const sag=Math.min(r.height*.07,Math.abs(c-a)*bow);
      return `M${a},${b} Q${(a+c)/2},${(b+d)/2+sag*2} ${c},${d}`;
    }
    const {arch,distant,tiny,far,small,west,east,middle,ridge}=lights;
    if(root.dataset.frame==='ribbon'){
      sides.setAttribute('d',arc(middle,far,.07)+arc(far,small,.08)+arc(small,ridge,.085)+arc(ridge,distant,.07));
      horizon.setAttribute('d',r.width<=700?arc(arch,far,.05)+arc(tiny,ridge,.05):arc(arch,west,.05)+arc(east,tiny,.05));
    }else{
      sides.setAttribute('d',arc(arch,distant,.07)+arc(distant,tiny,.085)+arc(far,small,.07));
      horizon.setAttribute('d',arc(tiny,far,.06));
    }
    const [a,b]=west,[c,d]=east;
    main.setAttribute('d',`M${a},${b} Q${r.width*.45},${Math.max(b,d)+r.height*.125} ${c},${d}`);
    frame=still||paused||document.hidden||!shown?0:requestAnimationFrame(draw);
  }
  function sync(){
    cancelAnimationFrame(frame);
    bounds=null;
    for(const loop of loops){
      if(shown&&!paused&&!document.hidden&&!reduced.matches)loop.play();
      else loop.pause();
      if(reduced.matches)loop.currentTime=0;
    }
    for(const station of stations){
      const {el,u,v}=station;
      station.x=el.offsetLeft+el.offsetWidth*u;
      station.y=el.offsetTop+el.offsetHeight*v;
    }
    last=0;
    draw(performance.now());
  }
  scene.parentElement.addEventListener('pointermove',e=>{
    if(e.pointerType==='touch')return;
    px=e.clientX/innerWidth-.5;py=e.clientY/innerHeight-.5;
  });
  scene.parentElement.addEventListener('pointerleave',()=>{px=0;py=0});
  function toggleMotion(){
    paused=!paused;
    hero.classList.toggle('scene-paused',paused);
    for(const button of controls){
      button.setAttribute('aria-pressed',String(paused));
      button.title=paused?'Resume scene motion':'Pause scene motion';
      button.setAttribute('aria-label',button.title);
    }
    sync();
  }
  for(const button of controls)button.addEventListener('click',toggleMotion);
  new ResizeObserver(sync).observe(scene);
  new IntersectionObserver(([entry])=>{shown=entry.isIntersecting;sync()}).observe(scene);
  document.addEventListener('visibilitychange',sync);
  reduced.addEventListener('change',sync);
  sync();
}
if($('.rd-scene'))islands($('.rd-scene'));
