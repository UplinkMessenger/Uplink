// The SDK reports messages from history as individual message events after
// uplink-ready. Wait for a short gap in that stream before drawing a snapshot.
// A post written since joining is live and never waits behind the timer.
export function roomUpdates(render, clock=globalThis){
  let timer, joined=0;
  function flush(){
    clock.clearTimeout(timer);
    timer=undefined;
    render();
  }
  return {
    get loading(){return timer!==undefined},
    join(at=Date.now()){joined=at;this.update(true)},
    update(catchUp){
      if(!catchUp)return flush();
      clock.clearTimeout(timer);
      timer=clock.setTimeout(flush,250);
    },
    received(at){this.update(at<joined)},
    // An edit or deletion carried with the history must not flush a
    // partially received batch. Live edits remain immediate.
    revised(){this.update(this.loading)},
  };
}

// Arrival order can differ from message order, especially after reconnecting.
// Use a stable sort for ties, keeping the SDK's order when times are equal.
export function snapshot(children,expanded,limit=9){
  const rows=Array.from(children).sort((a,b)=>Number(a.dataset.at)-Number(b.dataset.at));
  const latest=[];
  for(let i=rows.length-1;i>=0 && latest.length<limit;i--){
    if(!rows[i].querySelector('.hc-held'))latest.push(rows[i]);
  }
  return {latest,thread:expanded?rows:rows.slice(-limit)};
}
