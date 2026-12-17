import {animateCave} from './cave-motion.js';

const cave=document.querySelector('[data-cave]');
const deck=cave.querySelector('[data-ft-deck]');
const modal=cave.querySelector('dialog');
const cards=Array.from(deck.querySelectorAll('.ft-card'));
const current=()=>cards.find(card=>card.classList.contains('is-open'));
const motion=matchMedia('(prefers-reduced-motion:reduce)');

function jump(delta,focus=false){
  const target=cards[(cards.indexOf(current())+delta+cards.length)%cards.length];
  const tab=target.querySelector('.ft-tab');
  tab.click();
  if(focus)tab.focus({preventScroll:true});
}
function setReel(active){
  cave.classList.toggle('watching',active);
  for(const button of cave.querySelectorAll('.fx-watch')){
    button.querySelector('span').textContent=active?'Show artwork':motion.matches?'View demo':'Watch demo';
    button.querySelector('use').setAttribute('href','/docs/icons.svg#'+(active?'arrow-left':'play'));
  }
}

function wire(){
  if(!deck.hasAttribute('data-live'))return;
  const pause=cave.querySelector('.ft-play');
  if(modal){
    cave.classList.add('has-player');
    modal.addEventListener('click',event=>{if(event.target===modal)modal.close()});
    modal.querySelector('.fx-close').onclick=()=>modal.close();
    cave.querySelectorAll('[data-open]').forEach(button=>button.onclick=()=>{
      modal.showModal();
      cards.find(card=>card.dataset.ft===button.dataset.open).querySelector('.ft-tab').click();
    });
  }
  const details=cave.querySelectorAll('.fx-watch');
  if(details.length){
    setReel(false);
    for(const button of details)button.onclick=()=>{
      const active=!cave.classList.contains('watching');
      setReel(active);
      if(active)jump(0);
    };
    motion.addEventListener('change',()=>setReel(cave.classList.contains('watching')));
  }
  cave.querySelectorAll('[data-skip]').forEach(el=>el.onclick=()=>jump(Number(el.dataset.skip)));
  pause.addEventListener('click',()=>pause.setAttribute('aria-label',deck.classList.contains('is-paused')?'Resume walkthroughs':'Pause walkthroughs'));
  cave.addEventListener('keydown',event=>{
    if(event.altKey||event.ctrlKey||event.metaKey||!['ArrowLeft','ArrowRight'].includes(event.key))return;
    if(!event.target.closest('.fx-player,dialog'))return;
    event.preventDefault();
    jump(event.key==='ArrowRight'?1:-1,event.target.classList.contains('ft-tab'));
  });
  // Leave keyboard users on a visible control when autoplay changes slides.
  const active=new MutationObserver(()=>{
    if(document.activeElement?.closest('.ft-card:not(.is-open) .fx-watch'))current().querySelector('.fx-watch').focus({preventScroll:true});
  });
  for(const card of cards)active.observe(card,{attributeFilter:['class']});
}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',wire);
else wire();
if(cave.querySelector('.fx-cave'))animateCave(cave,motion);
