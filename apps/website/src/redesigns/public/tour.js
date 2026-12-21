import {animateValley} from './valley.js';

const tour=document.querySelector('[data-tour]');
const hero=document.querySelector('.rd-hero');
const mail=document.querySelector('.rd-mail');
const all=selector=>[...tour.querySelectorAll(selector)];
const choices=all('[data-view-choice]'),captions=all('[data-caption]');
const devices=all('[data-device]'),guides=tour.querySelector('.gt-guides');
const viewer=tour.querySelector('dialog');
const small=matchMedia('(max-width:760px)');
const reduce=matchMedia('(prefers-reduced-motion:reduce)');
let current=choices.findIndex(b=>b.getAttribute('aria-pressed')==='true');
let format,zoomFormat;

// Pause the landscape when the tour is offscreen. Only the first entrance
// animates the hardware, so switching features leaves the screens in place.
const stage=tour.querySelector('.gt-stage');
const motionAllowed=()=>!reduce.matches&&!hero.classList.contains('scene-paused');
let entered=false;
const visibility=new IntersectionObserver(entries=>{
  for(const entry of entries){
    if(entry.target!==stage){
      entry.target.classList.toggle('gt-in-view',entry.isIntersecting);
    }else if(!entered&&entry.isIntersecting&&entry.intersectionRatio>=.13){
      entered=true;
      visibility.unobserve(stage);
      if(motionAllowed()&&tour.dataset.tour==='window'){
        // The swinging charm already sits at the viewport edge on phones.
        const phoneStart=small.matches?'translateY(38px)':'translate(16px,38px)';
        devices.forEach((device,i)=>device.animate([
          {transform:i?phoneStart:'translateY(20px)',opacity:.4},
          {transform:'none',opacity:1},
        ],{duration:680,delay:i*120,easing:'cubic-bezier(.2,.84,.32,1)',fill:'backwards'}));
      }
    }
  }
},{threshold:[0,.13]});
visibility.observe(tour);
if(mail)visibility.observe(mail);
visibility.observe(stage);
const crystals=tour.querySelector('.gt-crystals');
if(crystals)animateValley(crystals,reduce,hero,viewer);

function draw(){
  const choice=choices[current],name=choice.getAttribute('aria-label');
  const src=kind=>`/design/inside/${kind}-${choice.dataset.viewChoice}.webp`;
  choices.forEach((item,i)=>{
    item.setAttribute('aria-pressed',String(i===current));
    if(captions[i])captions[i].hidden=i!==current;
  });
  for(const device of devices){
    const kind=device.dataset.device;
    device.href=src(kind);
    device.setAttribute('aria-label',`Enlarge ${name} on ${kind}`);
    const img=device.querySelector('.gt-display');
    img.alt=`Uplink ${name} on ${kind}`;
    if(img.getAttribute('src')!==src(kind)){
      img.src=src(kind);
      if(motionAllowed())img.animate([{opacity:.35},{opacity:1}],{duration:230});
    }
  }
  tour.dataset.format=format;
  for(const button of all('[data-format]')){
    const selected=viewer.contains(button)?zoomFormat:format;
    button.setAttribute('aria-pressed',String(selected===button.dataset.format));
  }
  if(viewer.open){
    const img=viewer.querySelector('img');
    img.src=src(zoomFormat);
    img.alt=`Uplink ${name} on ${zoomFormat}`;
    viewer.querySelector('a').href=img.src;
    viewer.querySelector('strong').textContent=name;
    viewer.querySelector('.gt-travel span').textContent=`${current+1} / ${choices.length}`;
  }
}
function layout(){
  format=small.matches||tour.dataset.tour==='pocket'?'phone':'desktop';
  draw();
}
layout();
small.addEventListener('change',layout);
function show(index){
  current=(index+choices.length)%choices.length;
  draw();
  window.uplinkStats?.('site_feature_preview',{design:'orbit',feature:choices[current].dataset.viewChoice});
}
choices.forEach((button,i)=>button.addEventListener('click',()=>show(i)));
tour.addEventListener('keydown',e=>{
  if(e.key==='Escape') {
    if(guides.open){guides.open=false;guides.querySelector('summary').focus()}
    return;
  }
  if(!['ArrowRight','ArrowLeft'].includes(e.key)||e.metaKey||e.altKey||e.ctrlKey)return;
  if(!viewer.open&&!e.target.closest('.gt-choices'))return;
  e.preventDefault();
  show(current+(e.key==='ArrowRight'?1:-1));
  if(!viewer.open)choices[current].focus({preventScroll:true});
});
for(const button of all('[data-format]'))button.addEventListener('click',()=>{
  if(viewer.contains(button))zoomFormat=button.dataset.format;
  else format=button.dataset.format;
  draw();
});
for(const button of all('[data-step]'))button.addEventListener('click',()=>show(current+Number(button.dataset.step)));
for(const button of all('[data-enlarge],[data-device]'))button.addEventListener('click',e=>{
  if(e.metaKey||e.ctrlKey||e.shiftKey||e.altKey)return;
  e.preventDefault();
  zoomFormat=button.dataset.device||format;
  viewer.showModal();
  draw();
});
viewer.querySelector('[data-close]').addEventListener('click',()=>viewer.close());
viewer.addEventListener('click',e=>{if(e.target===viewer||e.target.matches('.gt-enlarged'))viewer.close()});
for(const node of all('.gt-stage,.gt-enlarged')){
  let start;
  node.addEventListener('touchstart',e=>{start=e.touches.length===1?e.touches[0]:null},{passive:true});
  node.addEventListener('touchend',e=>{
    if(!start)return;
    const end=e.changedTouches[0],dx=end.clientX-start.clientX;
    if(Math.abs(dx)>52 && Math.abs(dx)>2*Math.abs(end.clientY-start.clientY))show(current+(dx<0?1:-1));
    start=null;
  },{passive:true});
}
document.addEventListener('click',e=>{
  if(!guides.contains(e.target)||e.target.closest('a'))guides.open=false;
});
guides.addEventListener('focusout',e=>{
  if(e.relatedTarget&&!guides.contains(e.relatedTarget))guides.open=false;
});
