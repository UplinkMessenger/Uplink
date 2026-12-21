// Offline artboard. All assets are local and only the exported JPEG is public.
const base='../redesigns/public/';
const scenes={
  sky:'art/sky-still',north:'art/aurora-sky',sunset:'art/coral',orbit:'art/outpost',
  stars:'art/orbitals',garden:'art/garden',night:'art/aurora',vault:'cave/cove',
  deep:'core/resonance',ember:'core/mantle',core:'core/heart',
};
const pieces={
  // Bounds on the original transparent sheets, in pixels.
  atlas:['atlas',0,0,642,591],cube:['atlas',649,0,605,590],
  key:['atlas',0,600,616,654],rocket:['atlas',619,590,635,664],
  headphones:['instruments',10,0,432,409],compass:['instruments',443,0,390,409],wallet:['instruments',838,0,416,408],
  controller:['instruments',0,423,424,363],bell:['instruments',429,417,399,370],terminal:['instruments',831,425,423,356],
  music:['instruments',0,806,409,448],gear:['instruments',419,802,407,451],clock:['instruments',830,790,424,464],
  lock:['treasures',0,0,400,414],map:['treasures',402,0,425,392],crown:['treasures',831,0,423,403],
  heart:['treasures',0,420,417,387],quill:['treasures',426,394,407,433],moon:['treasures',836,410,418,408],
  lens:['treasures',0,812,371,442],keyboard:['treasures',375,837,454,417],bottle:['treasures',834,823,420,431],
};
const art={hello:'art/hello',flight:'art/flight',listen:'art/listen',float:'art/float',mail:'art/star-mail',dish:'art/island',
  telescope:'art/east',question:'stickers/07',smile:'stickers/11',surprise:'stickers/01'};
const widths={atlas:474,cube:469,key:382,rocket:436,mail:480,headphones:425,clock:355,
  globe:430,gear:375,files:421,shield:411,heart:390,music:392,quill:401,lens:332,
  telescope:552,dish:524,hello:520,flight:508,listen:510,float:500,smile:386,question:380,surprise:398};
const names=['files','sync','mic','plug','shield','bubbles','globe'];
const image=(name,cls='')=>`<img alt="" class="${cls}" src="${base+name}.webp">`;
function sprite(url,total,[x,y,w,h],cls=''){
  return `<div class="sprite ${cls}" style="aspect-ratio:${w}/${h}"><img alt="" src="${url}" style="width:${total/w*100}%;top:${-y/h*100}%;left:${-x/w*100}%"></div>`;
}
function object(prop){
  if(prop in art)return image(art[prop]);
  if(prop in pieces){
    const [file,...box]=pieces[prop];
    return sprite(file+'.png',1254,box);
  }
  const i=names.indexOf(prop);
  if(i<0)throw Error('No illustration '+prop);
  return sprite(base+'cave/'+(i===6?'worlds':'tools')+'.webp',900,[i%3*300,i>=3&&i<6?300:0,300,300]);
}
function hardware(card){
  const shot=card.path.includes('desktop')?'messages':'spaces';
  const laptop=`<div class="laptop">${image('art/star-laptop','device-case')}${image('inside/desktop-'+shot,'display')}</div>`;
  const phone=`<div class="mobile"><i class="device-case"></i>${image('inside/phone-messages','display')}${image('art/orbit-charm','charm')}</div>`;
  return `<div class="${card.prop==='devices'?'devices':'hardware'}">${card.prop==='phone'?'':laptop}${card.prop==='laptop'?'':phone}</div>`;
}
function islands(){
  const hills=(pos,x,y)=>sprite(base+'art/peaks.webp',2,[x,y,1,1],pos);
  return `<div class="islands">
    ${hills('left',1,0)}${hills('right',1,1)}${hills('far',0,1)}
    ${image('art/mist','cloud')}
    <svg width="1200" height="630" viewBox="0 0 1200 630" fill="none">
      <defs><linearGradient id="beam"><stop stop-color="#ffaeff"/><stop offset=".45" stop-color="#90faff"/><stop offset="1" stop-color="#ffcaff"/></linearGradient></defs>
      <path d="M189 307 Q570 592 1017 346" stroke="url(#beam)" stroke-width="2.3"/>
    </svg>
    ${image('art/island','west')}${image('art/east','east')}
    ${image('art/cirrus','cloud')}${image('art/clouds','cloud')}</div>`;
}
function sparkles(){
  return [[679,238,.7],[1093,113,.86],[737,469,.55],[1086,454,.66],[787,94,.44],[1149,319,.42],[648,350,.44]]
    .map(([left,top,size])=>`<div class="glow" style="left:${left}px;top:${top}px;transform:scale(${size})"><div class="star"></div></div>`).join('');
}
const $=s=>document.querySelector(s);
async function paint(card){
  const {prop,scene,title,section}=card,home=prop==='islands';
  $('#card').className=(scene==='sky'?'sky-scene':scene)+(home?' home':'');
  $('.sky').src=base+scenes[scene]+'.webp';
  let content='';
  if(scene==='north')content+=image('art/crystal-valley','overlook');
  if(home)content+=islands();
  else if(['devices','laptop','phone'].includes(prop))content+=hardware(card);
  else if(prop!=='scene'){
    const ring=['telescope','dish','rocket','atlas','mail','hello','flight','float','listen'].includes(prop)?'':'<div class="ring"></div>';
    content+=`<div class="halo"></div>${ring}${sparkles()}<div class="object" style="width:${widths[prop]??410}px">${object(prop)}</div>`;
  }
  $('#art').innerHTML=content;
  $('.byline span').textContent=section;
  const lines=title.split('|');
  const heading=$('h1');
  heading.replaceChildren(...lines.map((str,i)=>{
    const line=document.createElement(i===0&&lines.length===2?'span':'em');
    line.textContent=str;
    return line;
  }));
  await Promise.all([document.fonts.load('834 100px Inter'),document.fonts.load('italic 900 100px Saira'),
    ...Array.from(document.images,i=>i.decode())]);
  await document.fonts.ready;
  const limit=home?855:prop==='laptop'?493:prop==='devices'?455:scene==='core'?785:prop==='scene'?673:Math.min(598,805-(widths[prop]??410)/2);
  let size=home?97:prop==='devices'?118:scene==='core'?93:lines.length===1?123:103;
  heading.style.fontSize=size+'px';
  const width=()=>Math.max(...[...heading.children].map(e=>e.getBoundingClientRect().width));
  if(width()>limit)size=Math.floor(size*limit/width());
  heading.style.fontSize=size+'px';
  const bounds=$('.type').getBoundingClientRect();
  if(bounds.x<30||bounds.right>1170||bounds.y<22||bounds.bottom>620||width()>limit+3||size<56)throw Error('Type overflow '+card.path+' '+size+' '+width());
  await new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done)));
  return size;
}
