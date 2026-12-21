import {roomUpdates,snapshot} from './room-history.mjs';
import {visitorName} from './visitor-name.mjs';
// The island messages and composer share the moderated Website chat.
// The original form handlers still handle names and sends.
const $=s=>document.querySelector(s);
const room=$('#hero-engine'), source=$('#hc-list'), status=$('#hc-sub'), nameButton=$('#hc-me');
const view=$('.sky-chat'), thread=$('.sky-thread'), note=$('.sky-note');
const compose=view.querySelector('.gm-composer'), field=compose.querySelector('.gm-composer__input');
const nameField=compose.querySelector('.sky-name textarea'), compact=$('.sky-room');
const expand=$('.sky-expand'), tools=$('.sky-tools');
const islands=Array.from(document.querySelectorAll('.sky-history'));
const hero=$('.rd-hero'), projection=$('.sky-projection'), words=$('.sky-words');
const kind=document.documentElement.dataset.frame;
const motion=matchMedia('(prefers-reduced-motion: reduce)');
const byId=new Map();
const typing=new Map();
let pending=false,lastTyping=0,idle,unsubscribe,updateTyping;
let savedName='', history=[], highlighted;
const chosenName=()=>nameField.value.trim().replace(/\s+/g,' ');
const connected=()=>!!room.chat && !$('#hc-input').disabled;
const username=()=>nameButton.hidden?'':nameButton.textContent.trim();
// Keep a new suggestion local until the visitor edits the name or sends.
const suggestion=username()||visitorName();
nameField.value=suggestion;
nameField.addEventListener('focus',()=>{
  if(!username()&&nameField.value===suggestion)nameField.select();
});
const setNote=text=>{note.textContent=text;note.hidden=!text};
function reflect(){
  const online=connected();
  view.classList.toggle('connected',online);
  const names=Array.from(typing.values());
  const count=names.length;
  const line=count&&online?(count>1?count+' people are typing…':names[0].label+' is typing…'):status.textContent;
  const display=$('.sky-status');
  if(display.textContent!==line)display.textContent=line;
  if(compact){
    const statusLine=line.split(' · ').at(-1);
    const label=compact.querySelector('.sky-count');
    if(label.textContent!==statusLine){
      label.textContent=statusLine;
      compact.title='Open public chat · '+statusLine;
    }
  }
  if(savedName!==username()){
    savedName=username();
    if(document.activeElement!==nameField)nameField.value=savedName||suggestion;
    view.toggleAttribute('data-named',!!savedName);
  }
}
function stopTyping(){
  clearTimeout(idle);
  if(lastTyping && connected())try{room.chat.typing(false)}catch{}
  lastTyping=0;
}
function reportTyping(){
  if(!connected()||!username()||!field.value.trim())return stopTyping();
  if(Date.now()-lastTyping>3000){
    try{room.chat.typing(true);lastTyping=Date.now()}catch{}
  }
  clearTimeout(idle);
  idle=setTimeout(stopTyping,2450);
}
function watchRoom(){
  unsubscribe?.();typing.clear();clearTimeout(updateTyping);
  const chat=room.chat;
  if(!chat)return;
  function refresh(){
    clearTimeout(updateTyping);
    for(const [id,state] of typing)if(state.until<Date.now())typing.delete(id);
    reflect();
    if(typing.size)updateTyping=setTimeout(refresh,500);
  }
  unsubscribe=chat.on(event=>{
    if(event.type==='typing'){
      const person=chat.people.find(p=>p.id===event.id);
      const label=person?.name&&window.heroAutomod?.nameFits(person.name)?person.name:'Someone';
      if(event.on)typing.set(event.id,{label,until:Date.now()+6000});
      else typing.delete(event.id);
    }else if(event.type==='message')typing.delete(event.message.from);
    else if(event.type==='left')typing.delete(event.id);
    else if(event.type==='closed'||event.type==='removed')typing.clear();
    refresh();
  });
  refresh();
}
const updates=roomUpdates(syncMessages);
room.addEventListener('uplink-ready',()=>{updates.join();watchRoom()});
room.addEventListener('uplink-error',reflect);
if(room.chat)watchRoom();
new MutationObserver(reflect).observe($('#hero-chat'),{attributes:true,attributeFilter:['disabled','hidden'],childList:true,subtree:true});

// Read only moderated, non-held messages. A grouped row retains the original
// author's username, including when the row above it has been deleted.
function showNames(latest){
  history=latest.map(row=>({
    who:row.dataset.author||'Member', text:row.querySelector('.gm-bubble').textContent, original:row
  }));
  if(islands.length){paintHistory();return}
  const pair=history.slice(0,2).reverse();
  for(const [i,side] of ['.sky-left','.sky-right'].entries()){
    const msg=pair[i], bubble=$(side);
    bubble.hidden=!msg;
    if(!msg)continue;
    const who=document.createElement('b');
    who.textContent=msg.who;
    const text=document.createElement('span');
    text.dir='auto';text.textContent=msg.text;
    bubble.replaceChildren(who,text);
  }
}
function paintHistory(){
  const draft=field.value.trim();
  const rows=draft?[{who:chosenName()||'You',text:draft,draft:true},...history]:history;
  islands.forEach((bubble,i)=>{
    const row=rows[i];
    bubble.hidden=!row;
    bubble.classList.toggle('is-draft',!!row?.draft);
    bubble.querySelector('button').title=row?.draft?'Edit draft':'Read in public chat';
    const author=bubble.querySelector('b'), message=bubble.querySelector('span');
    const name=row?.who||'', text=row?.text||'';
    if(name!==author.textContent)author.textContent=name;
    if(text!==message.textContent)message.textContent=text;
  });
}
function scrollEnd(){thread.scrollTop=thread.scrollHeight}
function copyMessage(node){
  const clone=node.cloneNode(true);
  clone.classList.remove('is-new');
  clone.querySelector('.gm-bubble').setAttribute('dir','auto');
  return clone;
}
function syncMessages(){
  const expanded=view.classList.contains('open');
  const stick=!expanded||thread.scrollHeight-thread.clientHeight-thread.scrollTop<64;
  const {latest,thread:rows}=snapshot(source.children,expanded);
  const visible=new Set(rows);
  for(const [original,copy] of byId){
    if(!visible.has(original)){copy.remove();byId.delete(original)}
  }
  // Reuse existing log nodes. Do not announce every archived message to
  // assistive technology each time a single new post arrives.
  let next=thread.firstElementChild;
  for(const original of rows){
    let copy=byId.get(original);
    if(!copy){
      copy=copyMessage(original);
      byId.set(original,copy);
    }else if(copy.textContent!==original.textContent){
      copy.querySelector('.gm-bubble').textContent=original.querySelector('.gm-bubble').textContent;
    }
    if(next!==copy)thread.insertBefore(copy,next);
    next=copy.nextElementSibling;
  }
  if(stick)scrollEnd();
  showNames(latest);
  reflect();
}
new MutationObserver(records=>{
  let latest=0,added=false;
  for(const record of records){
    if(record.target!==source)continue;
    for(const row of record.addedNodes){
      added=true;
      latest=Math.max(latest,Number(row.dataset.at)||0);
    }
  }
  if(added)updates.received(latest);
  else updates.revised();
}).observe(source,{childList:true,subtree:true,characterData:true});
function positionThread(){
  if(!highlighted?.isConnected){scrollEnd();return}
  const box=highlighted.getBoundingClientRect();
  thread.scrollTop+=box.top-thread.getBoundingClientRect().top-Math.max(8,(thread.clientHeight-box.height)/2);
}
new ResizeObserver(positionThread).observe(thread);
if(room.chat)updates.join();

// The draft is only painted into this tab. No draft content goes to the SDK.
function paint(){
  const text=field.value.trim();
  compose.classList.toggle('has-text',!!text);
  hero.classList.toggle('has-draft',!!text);
  if(islands.length){paintHistory();return}
  words.hidden=!text;
  words.querySelector('span').textContent=text.length>72?'…'+Array.from(text).slice(-68).join(''):text;
  projection.style.setProperty('--letters',Math.min(1,Array.from(text).length/36));
  if(kind==='skylight')layOutDraft();
  if(kind==='stars')constellation(text);
}
function constellation(text){
  const stars=$('.sky-stars'), count=Math.min(18,text.split(/\s+/).length*2+2);
  const points=Array.from({length:count},(_,i)=>[36+568*i/(count-1),65+Math.cos(i*2.4)*43]);
  stars.querySelector('path').setAttribute('d','M'+points.join('L'));
  stars.querySelector('g').innerHTML=points.map(([x,y],i)=>`<circle cx="${x}" cy="${y}" r="${i%2?2:4}"/>`).join('');
}
field.addEventListener('input',()=>{
  setNote('');paint();reportTyping();
});
field.addEventListener('blur',stopTyping);
window.addEventListener('pagehide',stopTyping);

function open(on,selected){
  highlighted?.classList.remove('sky-selected');
  view.classList.toggle('open',on);
  if(!updates.loading)syncMessages();
  highlighted=byId.get(selected);
  highlighted?.classList.add('sky-selected');
  projection.inert=on;
  expand.setAttribute('aria-expanded',String(on));
  expand.title=on?'Collapse live chat':'Expand live chat';
  expand.setAttribute('aria-label',expand.title);
  compact?.setAttribute('aria-expanded',String(on));
  if(!on)tools.hidden=true;
  positionThread();
}
expand.onclick=()=>{
  const on=!view.classList.contains('open');
  open(on);
  (on?thread:field).focus({preventScroll:true});
};
if(compact)compact.onclick=expand.onclick;
islands.forEach((bubble,index)=>{
  bubble.querySelector('button').onclick=()=>{
    const at=index-(field.value.trim()?1:0);
    if(at<0){field.focus();return}
    open(true,history[at]?.original);
    thread.focus({preventScroll:true});
    view.scrollIntoView({block:'nearest',behavior:motion.matches?'instant':'smooth'});
  };
});
const action=hero.querySelector('a[href="#live"],a[href="#sky-chat"]');
if(location.hash==='#live'&&!$('#live'))view.scrollIntoView({block:'center',behavior:'instant'});
action.href='#sky-chat';
action.addEventListener('click',e=>{
  e.preventDefault();
  field.focus({preventScroll:true});
  view.scrollIntoView({block:'nearest',behavior:motion.matches?'instant':'smooth'});
});
// The username is always editable in the composer. Changing it never posts
// anything. Only the message field's Enter key or the send button can post.
function validName(){
  const value=chosenName();
  if(!value || !window.heroAutomod?.nameFits(value)){
    setNote(value?'Choose another username.':'Enter your name to send to the public chat.');
    return false;
  }
  return true;
}
function saveName(){
  if(pending||!chosenName()||!validName())return;
  nameField.value=chosenName();
  if(nameField.value!==username()){
    $('#hero-chat').headerPost(nameField.value,'').catch(err=>setNote(err.message));
  }
}
nameField.addEventListener('input',()=>{
  // Keep pasted names on one line without disturbing the caret or composition.
  if(nameField.value.includes('\n')){
    const pos=nameField.selectionStart;
    nameField.value=nameField.value.replace(/\n/g,' ');
    nameField.setSelectionRange(pos,pos);
  }
  setNote('');paintHistory();
});
nameField.addEventListener('change',saveName);
nameField.addEventListener('keydown',e=>{
  if(e.key!=='Enter'||e.isComposing)return;
  e.preventDefault();
  if(validName())field.focus({preventScroll:true});
});
compose.addEventListener('submit',async e=>{
  e.preventDefault();
  const text=field.value.trim();
  if(pending||!text)return;
  if(!validName()){nameField.focus();return}
  if(!window.heroAutomod?.fits(text)){setNote('Please edit your message to follow the room rules.');return}
  if(!connected()){setNote('Reconnecting. Your draft is still here.');return}
  stopTyping();
  pending=true;
  nameField.readOnly=field.readOnly=true;
  for(const button of compose.querySelectorAll('button'))button.disabled=true;
  tools.hidden=true;
  setNote('');
  try{
    const posted=await $('#hero-chat').headerPost(chosenName(),text);
    field.value='';
    paint();
    scrollEnd();
    if(posted.held || posted.automod?.action==='hold'){
      setNote('Held for review. Other people can’t see it yet.');
    }
  }catch(error){
    setNote(error.message||'That did not send.');
  }finally{
    pending=false;
    nameField.readOnly=field.readOnly=false;
    for(const button of compose.querySelectorAll('button'))button.disabled=false;
    field.focus({preventScroll:true});
  }
});

function picker(kind){
  if(!tools.hidden&&tools.dataset.kind===kind){tools.hidden=true;return}
  tools.dataset.kind=kind;tools.hidden=false;tools.replaceChildren();
  const items=kind==='emoji'?['👋','💜','✨','🦇','🌙','🪐','🚀','👍']:Array.from($('#hc-says').children).slice(0,-1).map(el=>el.textContent);
  for(const text of items){
    const choice=document.createElement('button');choice.type='button';choice.className='gm-chip';choice.textContent=text;
    choice.onclick=()=>{
      field.setRangeText(text,field.selectionStart,field.selectionEnd,'end');
      field.value=field.value.slice(0,field.maxLength);
      tools.hidden=true;field.focus({preventScroll:true});paint();reportTyping();
    };
    tools.append(choice);
  }
}
for(const btn of view.querySelectorAll('[data-picker]'))btn.onclick=()=>picker(btn.dataset.picker);
view.onkeydown=e=>{
  if(e.key!=='Escape')return;
  if(!tools.hidden)tools.hidden=true;
  else if(view.classList.contains('open'))expand.click();
};
paint();

function layOutDraft(){
  if(kind==='skylight'){
    const h=hero.querySelector('h1').getBoundingClientRect();
    $('.sky-airmail').style.top=(h.top+h.height/2-hero.getBoundingClientRect().top)+'px';
    words.style.fontSize=Math.max(18,Math.min(h.height*.85,h.width*1.45/Math.max(1,Array.from(field.value).length)))+'px';
  }
}
new ResizeObserver(layOutDraft).observe(hero);
