const guide=document.getElementById('sdk');
// Earlier review links pointed to the two demos that used to sit here.
if(location.hash==='#call'||location.hash==='#community')guide.scrollIntoView({behavior:'instant'});
const kits=guide.querySelectorAll('[data-kit]');
const commands=guide.querySelectorAll('.sdk-command');
const confirmation=guide.querySelector('.sdk-confirm');
for(const kit of kits)kit.addEventListener('click',()=>{
  for(const button of kits)button.setAttribute('aria-pressed',String(button===kit));
  for(const panel of commands)panel.hidden=panel.id!==kit.getAttribute('aria-controls');
  confirmation.textContent='';
});
for(const panel of commands)panel.querySelector('button').addEventListener('click',async()=>{
  const command=panel.querySelector('code');
  const embed=command.classList.contains('sdk-embed');
  try{
    await navigator.clipboard.writeText(command.textContent);
    if(!panel.hidden)confirmation.textContent=embed?'HTML copied.':'Install command copied.';
  }catch{
    if(panel.hidden)return;
    const range=document.createRange();
    range.selectNodeContents(command);
    const selection=window.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
    confirmation.textContent=embed?'Copy the selected HTML.':'Copy the selected install command.';
  }
});

// Leave the embedded preview visible if a network request fails. A new
// source is tried normally when the layout crosses the portrait breakpoint.
for(const image of document.querySelectorAll('.deep-art picture img')){
  const show=()=>{image.style.visibility=image.naturalWidth?'visible':'hidden'};
  image.addEventListener('load',show);
  image.addEventListener('error',show);
  if(image.complete)show();
}

// Positions follow the painted facets, not the viewport. Embers rise from the
// molten river, independently of the background and content.
const glints=[[15,52],[3,64],[8,92],[96,72],[89,89],[4,38],[94,46]];
const observer='IntersectionObserver' in window?new IntersectionObserver(entries=>{
  for(const entry of entries)entry.target.classList.toggle('deep-active',entry.isIntersecting);
}):null;
for(const scene of document.querySelectorAll('.furnace')){
  if(observer)observer.observe(scene);
  else scene.classList.add('deep-active');
}
for(const art of document.querySelectorAll('.furnace .core-wall')){
  const add=(type,x,y,i)=>{
    const speck=document.createElement('i');
    speck.className=type;
    speck.style.left=x+'%';
    speck.style.top=y+'%';
    speck.style.animationDelay=-(i*1.73)+'s';
    speck.style.animationDuration=(type==='deep-glint'?4:6)+i%5*.88+'s';
    art.append(speck);
  };
  glints.forEach(([x,y],i)=>add('deep-glint',x,y,i));
  for(let i=0;i<32;i++){
    const edge=3+i*11%16;
    add('deep-ember',i%2?edge:100-edge,25+i*17%75,i);
  }
}
