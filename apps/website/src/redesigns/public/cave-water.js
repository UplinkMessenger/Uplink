// The crystals are painted in a separate, responsive 2172 × 724 layer.
// Attach each drop to its tip so the water can pass below the canvas.
const tips=[
  // x, y, seconds between drops, initial time, size
  [39,418,6.3,3.7,.63], [151,677,3.1,.93,1], [267,507,5.1,2.8,.82],
  [459,543,7.6,1.55,.71], [1693,539,6.7,3.1,.77], [1739,616,5.4,.32,.83],
  [1975,496,4.9,1.24,.75], [2061,710,3.8,.16,1], [2130,534,6.5,4.9,.65]
];

export function crystalDrips(roof){
  // Fade into the foreground rocks, even in a short or narrow layout.
  let duration;
  const measure=()=>{
    const travel=roof.parentElement.clientHeight*.85-roof.clientHeight*.54;
    duration=Math.sqrt(Math.max(120,travel)/960);
  };
  measure();
  new ResizeObserver(measure).observe(roof.parentElement);
  const drops=tips.map(([x,y,period,offset,size])=>{
    const el=document.createElement('i');
    el.className='fx-drop';
    el.style.left=x/2172*100+'%';
    el.style.top=y/724*100+'%';
    roof.append(el);
    return {el,period,offset,size};
  });
  return t=>{
    for(const {el,period,offset,size} of drops){
      const age=(t+offset)%period;
      // Surface tension holds the bead for a moment before it detaches.
      const release=.75+size*.42;
      const flight=age-release;
      if(flight>duration){
        if(!el.hidden)el.hidden=true;
        continue;
      }
      el.hidden=false;
      const fill=Math.min(1,age/release);
      const radius=size*Math.sqrt(fill);
      const fall=Math.max(0,flight);
      const stretch=1+.48*fill**7+fall*1.45;
      const y=960*fall*fall;
      el.style.transform=`translate3d(-50%,${y}px,0) scale(${radius},${radius*stretch})`;
      el.style.opacity=String(Math.min(1,fill*4,(duration-fall)*6));
    }
  };
}

// Each ledge has an origin, a landing point and widths at either end.
// Painted in the 1774 × 887 coordinate space of the grotto illustration.
const falls=[
  [235,211,245,473,27,33],[282,495,299,601,31,37],
  [320,609,339,688,27,27],[365,696,378,729,29,33],[386,735,396,805,46,57],
  [1610,378,1607,605,14,20],[1586,613,1568,666,11,14],[1508,678,1496,747,25,27]
];
const tau=Math.PI*2;
const streamPaths=falls.map(([x,y,u,v,a,b])=>new Path2D(
  `M${x-a/2} ${y} Q${u-a/2} ${y+6} ${u-b/2} ${v} L${u+b/2} ${v} Q${u+a/2} ${y+6} ${x+a/2} ${y}Z`));

function cascades(ctx,t,jets){
  for(const [i,[x,y,u,v,a,b]] of falls.entries()){
    const h=v-y;
    const speed=1/(Math.sqrt(h/410)+.08);
    ctx.save();ctx.clip(streamPaths[i]);
    ctx.fillStyle='#80eaff';ctx.globalAlpha=.075+.04*Math.sin(t*2.2+i);
    ctx.fillRect(Math.min(x,u)-b,y,a+b+Math.abs(x-u),h);
    const point=(p,k)=>{
      // The lip spills out horizontally. Gravity increases the speed
      // down the wall while the stream fans out toward its landing.
      const q=1-(1-p)**2;
      return [x+q*(u-x)+k*(a+(b-a)*p),y+h*p*(.25+.75*p)];
    };
    for(const {lane,phase,rate,length,width} of jets[i]){
      const p=(t*rate*speed+phase)%1;
      const k=lane+.035*Math.sin(t*2+phase*19);
      const [sx,sy]=point(Math.max(0,p-length),k),[ex,ey]=point(p,k);
      ctx.strokeStyle=lane>0?'#ecffff':'#70ebff';
      ctx.lineWidth=width;ctx.globalAlpha=.58*Math.sin(p*Math.PI);
      ctx.beginPath();ctx.moveTo(sx,sy);ctx.lineTo(ex,ey);ctx.stroke();
    }
    ctx.restore();
    // Spray at the foot follows short parabolic arcs.
    ctx.fillStyle='#b1fdff';
    for(let j=0;j<15;j++){
      const s=(t*(1.35+j*.06)+j*.317)%1;
      const dx=Math.cos(j*8+i)*s*b*.76;
      ctx.globalAlpha=.65*(1-s);
      ctx.beginPath();ctx.arc(u+dx,v-(.44+.56*Math.sin(j)**2)*s*(1-s)*34,1.6-s,0,tau);ctx.fill();
    }
  }
}

export function makeWater(grotto,random){
  const jets=falls.map(([,,,v,a])=>Array.from({length:Math.round(a*.83)},()=>({
    lane:random()-.5,phase:random(),rate:.65+random()*.4,length:.05+random()*.16,width:.65+random()*1.5
  })));
  return (ctx,t)=>{
    ctx.save();
    ctx.lineCap='round';
    if(grotto)cascades(ctx,t,jets);
    else {
      // Condensation dripping from the luminous mushroom caps.
      for(const [x,y,len] of [[61,218,78],[148,194,110],[209,208,88],[1496,224,81],[1660,134,112],[1538,255,102]]){
        const p=(t*.48+x*.017)%1;
        ctx.globalAlpha=.9*Math.sin(p*Math.PI);ctx.fillStyle='#a6eaff';
        ctx.beginPath();ctx.ellipse(x,y+len*p*p,1.4,1+p*3,0,0,tau);ctx.fill();
      }
    }
    ctx.restore();
  };
}
