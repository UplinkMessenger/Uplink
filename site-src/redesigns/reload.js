// Only included in the local review build. Avoid interrupting a conversation,
// active call, form entry or media playback when the preview is rebuilt.
(async () => {
  if(location.hostname!=='127.0.0.1' && location.hostname!=='localhost')return;
  let edited=false, rev;
  document.addEventListener('input',()=>{edited=true},{once:true});
  async function poll(){
    try{
      const next=await (await fetch('/ideas/revision.txt',{cache:'no-store'})).text();
      if(!rev)rev=next;
      if(rev!==next && !edited && !document.hidden &&
         !document.querySelector('#call:not([data-state=start]), .playing, input:focus, textarea:focus, #hc-form:not([hidden])')){
        location.reload();
        return;
      }
    }catch{}
    setTimeout(poll,2500);
  }
  poll();
})();
