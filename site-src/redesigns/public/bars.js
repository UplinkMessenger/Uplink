// Apply styles in place. The comparison contains inert, form-free samples.
const designs=[
  ['Original','user-round','arrow-up'],
  ['Slim','at-sign','send'],
  ['Panel','user-round','arrow-up'],
  ['Halo','circle-user','send'],
  ['Split','at-sign','arrow-up'],
  ['Pearl','user-round','send']
];
const chat=document.querySelector('#sky-chat');
const controls=document.querySelector('.bar-switch');
const [compare,back,forward]=controls.querySelectorAll('a');
const dialog=document.querySelector('#compose-choices');
const list=dialog.querySelector('.choices-list');
const composer=chat.querySelector('.gm-composer');
const room=chat.querySelector('.sky-room');
let current=0;
function styleBar(bar,n){
  const [,name,send]=designs[n];
  bar.dataset.bar=String(n);
  for(const [part,glyph] of [['.sky-name',name],['.gm-composer__send',send]]){
    const sheet=['at-sign','circle-user'].includes(glyph)?'docs':'mock';
    bar.querySelector(part+' use').setAttribute('href','/'+sheet+'/icons.svg#'+glyph);
  }
}
function apply(n){
  current=n;
  styleBar(chat,n);
  controls.querySelector('b').textContent=n?String(n).padStart(2,'0')+' · '+designs[n][0]:'Compose bars';
  const previous=n<=1?5:n-1, next=n===5?1:n+1;
  back.href='?bar='+previous;back.title=designs[previous][0];
  forward.href='?bar='+next;forward.title=designs[next][0];
}
function choose(n){
  const url=new URL(location.href);
  url.hash='';
  url.searchParams.set('bar',n);
  window.history.replaceState(null,'',url);
  apply(n);
  dialog.close();
}
function show(){
  list.replaceChildren();
  for(let i=1;i<designs.length;i++){
    const row=document.createElement('div');
    row.className='choices-row';
    const label=document.createElement('button');
    label.type='button';
    label.textContent='0'+i+'  '+designs[i][0];
    label.setAttribute('aria-pressed',String(current===i));
    label.onclick=()=>choose(i);
    const sample=document.createElement('div');
    sample.className='sky-chat gm';
    sample.inert=true;
    sample.setAttribute('aria-hidden','true');
    const line=document.createElement('div');
    line.className='gm-composer';
    for(const part of composer.children)line.append(part.cloneNode(true));
    sample.append(line);
    styleBar(sample,i);
    row.append(label,sample);
    list.append(row);
  }
  mirror();
  dialog.showModal();
}
function mirror(){
  for(const sample of list.querySelectorAll('.sky-chat')){
    sample.classList.toggle('connected',chat.classList.contains('connected'));
    sample.querySelector('.sky-count').textContent=room.querySelector('.sky-count').textContent;
    sample.querySelector('.sky-name textarea').value=composer.querySelector('.sky-name textarea').value;
    sample.querySelector('.gm-composer__input').value=composer.querySelector('.gm-composer__input').value;
  }
}
const observer=new MutationObserver(mirror);
observer.observe(room,{subtree:true,childList:true});
observer.observe(chat,{attributes:true,attributeFilter:['class','data-named']});
controls.addEventListener('click',e=>{
  const a=e.target.closest('a');
  if(!a||e.metaKey||e.ctrlKey||e.shiftKey||e.altKey)return;
  e.preventDefault();
  if(a===compare)show();
  else choose(Number(new URL(a.href).searchParams.get('bar')));
});
dialog.querySelector('.choices-top button').onclick=()=>dialog.close();
dialog.querySelector('.choices-footer a').onclick=e=>{e.preventDefault();choose(0)};
dialog.addEventListener('close',()=>{
  list.replaceChildren();
  if(new URL(location.href).searchParams.get('bar')==='all')choose(current);
});
dialog.addEventListener('click',e=>{
  if(e.target!==dialog)return;
  const b=dialog.getBoundingClientRect();
  if(e.clientX<b.left||e.clientX>b.right||e.clientY<b.top||e.clientY>b.bottom)dialog.close();
});
const initial=new URL(location.href).searchParams.get('bar');
apply(/^[0-5]$/.test(initial)?Number(initial):3);
if(initial==='all')show();
