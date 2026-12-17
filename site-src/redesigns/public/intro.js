const linux=document.querySelector('.linux-choice');
if(linux){
  document.addEventListener('click',event=>{
    if(!linux.contains(event.target)||event.target.closest('a'))linux.open=false;
  });
  document.addEventListener('keydown',event=>{
    if(event.key==='Escape'&&linux.open){
      linux.open=false;
      linux.querySelector('summary').focus();
    }
  });
  linux.addEventListener('focusout',event=>{
    if(event.relatedTarget&&!linux.contains(event.relatedTarget))linux.open=false;
  });
}
