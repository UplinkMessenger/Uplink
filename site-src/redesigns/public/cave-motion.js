import {starTile,wind} from './valley.js';
import {crystalDrips,makeWater} from './cave-water.js';

// All paths are in the original painting's coordinates, independent of
// screen size. The tips, bevels and reflected rim light stay stationary.
const rim=new Path2D([
  'M128 404L164 339 211 403 185 547 151 658 135 535Z M26 338L51 334 48 385 38 410 27 382Z',
  'M243 392L288 400 279 461 266 496 248 453Z M445 446L474 461 458 528 445 488Z',
  'M370 193L389 207 396 234 377 226Z M399 185L415 155 436 181 434 228 411 231Z M446 215L468 195 463 226 439 239Z',
  'M1496 222L1526 196 1544 221 1535 267 1496 275Z M1548 245L1570 231 1567 260 1543 270Z',
  'M1672 461L1719 454 1696 526Z M1736 447L1766 450 1750 513Z M1962 402L1989 376 1988 449 1975 485 1962 441Z',
  'M2004 397L2035 340 2088 441 2076 574 2061 688 2028 585Z M2092 348L2129 338 2105 414Z'
].join(' '));
const grottoGems=new Path2D([
  'M116 94L158 11 184 25 125 141 104 125Z M223 109L314 38 334 41 290 87Z',
  'M8 490L83 433 67 491 4 595Z M20 612L116 567 66 650 18 664Z',
  'M1559 39L1634 67 1705 185 1657 227 1591 106 1567 101Z M1555 176L1598 225 1610 292 1562 226Z',
  'M1658 593L1678 546 1720 591 1747 721 1704 729Z M1597 669L1643 716 1661 767 1601 713Z'
].join(' '));
const garden=new Path2D([
  'M20 507L92 435 165 523 184 679 142 723 27 612Z M79 1L150 5 112 103Z',
  'M1610 554L1695 449 1760 531 1653 715 1596 684Z M1471 693L1512 612 1537 703 1488 737Z',
  'M1268 0L1368 3 1321 130Z'
].join(' '));
const edge=new Path2D([
  'M61 219L84 173 109 223 89 290 62 255Z M98 262L130 229 109 287Z',
  'M156 548L228 493 166 580Z M182 568L226 505 198 623Z M768 444L810 432 790 493Z',
  'M1306 424L1338 443 1331 484Z M1652 487L1693 466 1660 567Z',
  'M2044 121L2121 53 2150 125 2131 202 2050 257Z M2001 199L2025 148 2046 229 2010 257Z'
].join(' '));

// Cut once, including the transparent pixels between petals. Replace the
// originals entirely so a passing gust cannot uncover duplicate flowers.
function plants(image){
  const rock=document.createElement('canvas');
  rock.width=2172;rock.height=724;
  const base=rock.getContext('2d');
  base.drawImage(image,0,0);
  const parts=[
    [80,136, 'M40 1H126L123 56 102 81 80 151 57 81Z'],
    [118,167,'M110 38H218V141L179 153 151 144 117 174 96 154 129 107Z'],
    [211,181,'M210 95L264 95 246 145 215 183 204 169Z'],
    [612,275,'M571 180H682L688 238 679 265 635 262 614 281 596 253 581 238Z'],
    [675,270,'M686 190H717L720 236 677 275 673 260Z'],
    [1984,251,'M1892 85H2005V204L1979 256 1965 235 1925 226 1897 167Z'],
    [2077,183,'M2008 44L2053 26 2104 53 2098 138 2078 187 2047 150 1999 152Z'],
    [2100,96,'M2102 0H2139L2131 57 2100 102 2091 75Z']
  ].map(([x,y,d])=>{
    const crop=new Path2D(d),leaf=document.createElement('canvas');
    leaf.width=220;leaf.height=206;
    const c=leaf.getContext('2d');
    c.translate(110-x,195-y);c.clip(crop);c.drawImage(image,0,0);
    base.save();base.clip(crop);
    base.clearRect(x-110,y-195,220,207);
    const shade=base.createLinearGradient(0,y-76,0,y);
    shade.addColorStop(0,'#2c466b00');shade.addColorStop(1,'#263d44');
    base.fillStyle=shade;base.fillRect(x-85,y-76,165,77);
    base.restore();
    return {leaf,x,y};
  });
  return {rock,parts};
}

function drawPlants(ctx,layer,t){
  // Only the meadow needs repainting. The original image remains in place
  // for the entire hanging rock face, including the lower crystals.
  ctx.drawImage(layer.rock,0,0,2172,305,0,0,2172,305);
  for(const {leaf,x,y} of layer.parts){
    const force=wind(t-y*.001,x*.82);
    ctx.save();ctx.translate(x,y);
    ctx.rotate(force*.096+.017*Math.sin(t*2.4+x));
    ctx.drawImage(leaf,-110,-195);ctx.restore();
  }
}

function makeLayer(parent,width,height,tiles){
  const canvas=document.createElement('canvas');
  const ctx=canvas.getContext('2d');
  parent.append(canvas);
  const patterns=tiles.map(tile=>ctx.createPattern(tile,'repeat'));
  function resize(){
    const w=parent.clientWidth,h=parent.clientHeight;
    const ratio=Math.min(1.5,devicePixelRatio,width/w);
    const nextW=Math.ceil(w*ratio),nextH=Math.ceil(h*ratio);
    if(canvas.width!==nextW)canvas.width=nextW;
    if(canvas.height!==nextH)canvas.height=nextH;
    ctx.setTransform(canvas.width/width,0,0,canvas.height/height,0,0);
  }
  resize();
  return {canvas,ctx,resize,width,height,patterns};
}

function galaxy(layer,path,t){
  const {ctx,width,height,patterns}=layer;
  ctx.save();ctx.clip(path);ctx.globalCompositeOperation='screen';
  for(const [i,pattern] of patterns.entries()){
    const phase=t%64/64;
    pattern.setTransform(new DOMMatrix().rotate(26).scale(i?1.4:.86).translate(-256*phase,256*phase*(i?2:1)));
    ctx.globalAlpha=i?1:.68;ctx.fillStyle=pattern;ctx.fillRect(0,0,width,height);
  }
  ctx.restore();
}

function sparks(ctx,coords,t){
  for(const [i,[x,y]] of coords.entries()){
    const v=(.5+.5*Math.sin(t*1.62+i*4.1))**5;
    const r=(6+i%4*2)*v;
    ctx.save();ctx.translate(x,y);ctx.rotate(.14*Math.sin(t+i));
    ctx.globalAlpha=v;ctx.fillStyle='#fff';ctx.shadowColor='#91ecff';ctx.shadowBlur=7;
    ctx.beginPath();ctx.moveTo(0,-r);ctx.quadraticCurveTo(0,0,r*.8,0);
    ctx.quadraticCurveTo(0,0,0,r);ctx.quadraticCurveTo(0,0,-r*.8,0);
    ctx.quadraticCurveTo(0,0,0,-r);ctx.fill();ctx.restore();
  }
}

export function animateCave(cave,reduced){
  const hero=document.querySelector('.rd-hero');
  const roof=cave.querySelector('.fx-roof'),image=roof.querySelector('img');
  const grotto=cave.dataset.scene==='grotto';
  const depth=cave.querySelector('.fx-depth'),floor=cave.querySelector('.fx-floor');
  const inView=new Set();
  let decoded=false,roofLost=false;
  let ledge,room,bridge,sprites,water,drips,seed=931,t=0,last=0,id;
  function draw(){
    if(!ledge)return;
    // Drops can travel below the roof long after the meadow scrolls out.
    if(inView.has(cave)||inView.has(roof))drips(t);
    if(inView.has(roof)&&!roofLost){
      ledge.ctx.clearRect(0,0,2172,724);
      drawPlants(ledge.ctx,sprites,t);
      galaxy(ledge,rim,t);
      sparks(ledge.ctx,[[165,469],[420,196],[268,452],[1530,232],[2058,489],[1972,405],[59,485],[1752,479]],t);
      if(!roof.classList.contains('has-meadow'))roof.classList.add('has-meadow');
    }
    if(inView.has(depth)){
      room.ctx.clearRect(0,0,1774,887);
      water(room.ctx,t);
      galaxy(room,grotto?grottoGems:garden,t+21);
      sparks(room.ctx,grotto?[[148,81],[1650,157],[1707,660],[34,531],[66,641]]:[[121,596],[1670,591],[1316,56],[95,503]],t);
    }
    if(inView.has(floor)){
      bridge.ctx.clearRect(0,0,2172,724);
      galaxy(bridge,edge,t+8);
      sparks(bridge.ctx,[[87,244],[2097,157],[1667,511],[199,568],[1327,448],[785,467]],t);
    }
  }
  const resize=new ResizeObserver(()=>{
    if(!ledge)return;
    for(const layer of [room,bridge,ledge])layer.resize();
    // An offscreen resize can clear the canvas while the scene is paused.
    if(!inView.has(roof))roof.classList.remove('has-meadow');
    draw();
  });
  function start(){
    const random=()=>((seed=Math.imul(1664525,seed)+1013904223>>>0)/4294967296);
    const tiles=[starTile(random,false),starTile(random,true)];
    water=makeWater(grotto,random);
    sprites=plants(image);
    room=makeLayer(depth,1774,887,tiles);
    bridge=makeLayer(floor,2172,724,tiles);
    ledge=makeLayer(roof,2172,724,tiles);
    drips=crystalDrips(roof);
    draw();
    ledge.canvas.addEventListener('contextlost',()=>{
      roofLost=true;
      roof.classList.remove('has-meadow');
    });
    ledge.canvas.addEventListener('contextrestored',()=>{
      roofLost=false;
      ledge.resize();
      draw();
    });
    for(const {canvas} of [room,bridge,ledge])resize.observe(canvas.parentElement);
  }
  function beat(now){
    if(now-last>=1000/30){
      if(last)t+=Math.min(now-last,100)/1000;
      draw();last=now;
    }
    id=requestAnimationFrame(beat);
  }
  function sync(){
    cancelAnimationFrame(id);last=0;
    if(document.hidden||!inView.size||!decoded||reduced.matches||
       hero.classList.contains('scene-paused')||document.querySelector('dialog[open]'))return;
    if(!ledge)start();
    else draw();
    id=requestAnimationFrame(beat);
  }
  const observer=new MutationObserver(sync);
  observer.observe(hero,{attributeFilter:['class']});
  for(const d of document.querySelectorAll('dialog'))observer.observe(d,{attributeFilter:['open']});
  // The roof and the lower bridge overlap different sections. Keep a
  // narrow margin for scroll, independent of the image preload distance.
  const viewport=new IntersectionObserver(entries=>{
    for(const {target,isIntersecting} of entries){
      if(isIntersecting)inView.add(target);
      else inView.delete(target);
    }
    sync();
  },{rootMargin:'24px 0px'});
  for(const part of [roof,depth,floor,cave])viewport.observe(part);
  reduced.addEventListener('change',sync);
  document.addEventListener('visibilitychange',sync);
  // naturalWidth becomes available after only a few bytes. Building the
  // flower cutouts then would permanently cache a blank image on slow loads.
  // A failed decode leaves the static ledge in place.
  // Calling decode before the native lazy image loads forces an early fetch.
  const ready=()=>image.decode().then(()=>{decoded=true;sync()},()=>{});
  if(image.complete&&image.naturalWidth)ready();
  else image.addEventListener('load',ready,{once:true});
}
