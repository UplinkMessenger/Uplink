// The two margins of the valley are animated in the painting's 1774 × 887
// coordinates. On portrait screens the whole layer follows the lower plate.
const W=1774,H=887,strip=406;
const TAU=Math.PI*2;

// Inset polygons preserve the white refracted edges of each crystal.
const facets=[
  [
    'M0 177L12 150 8 245 0 264Z M17 158L22 177 19 222 13 246Z',
    'M3 298L52 188 74 199 24 321 0 337Z M57 186L130 132 77 194Z',
    'M82 199L131 135 110 207 77 207Z M28 325L76 212 113 211 46 387Z',
    'M0 354L21 328 29 411 23 418 0 409Z M57 373L114 227 131 224 66 389 43 414Z',
    'M44 422L92 365 102 351 64 421 56 438Z M65 440L104 388 135 367 104 403 80 438Z',
    'M80 446L113 395 130 406 82 478Z M86 491L108 469 123 462 104 507Z M111 514L130 498 138 526 121 522Z',
    'M164 493L182 462 172 496Z M176 494L184 468 191 491Z M164 499L172 499 170 556 162 548Z',
    'M176 501L186 493 190 586 173 560Z M191 514L199 500 198 585 192 603Z M162 610L179 571 188 594 186 624 163 621Z',
    'M203 587L213 574 209 630 201 614Z M215 642L229 607 250 590 234 623 226 650Z M230 652L239 612 253 617 237 657Z',
    'M87 661L106 614 97 688Z M106 651L116 631 112 682 104 693Z M120 680L136 673 129 706 121 695Z'
  ],
  [
    'M1735 316L1758 261 1750 311 1738 338Z M1753 311L1762 260 1774 276 1774 313Z',
    'M1754 317L1774 314 1774 386 1753 414Z M1735 330L1746 356 1752 413 1736 445Z',
    'M1736 452L1751 428 1747 505 1739 532Z M1757 429L1774 395 1774 482 1753 513Z',
    'M1691 462L1693 438 1711 456Z M1691 467L1702 469 1723 550 1711 550Z M1703 464L1715 459 1735 546 1720 525Z',
    'M1720 432L1723 418 1731 434 1730 490Z M1656 532L1659 506 1675 524Z M1644 537L1655 539 1650 577Z M1656 542L1678 531 1684 562 1654 580Z',
    'M1563 662L1578 633 1574 657 1563 691Z M1574 663L1586 662 1585 701 1570 722Z M1588 672L1593 661 1594 713 1587 730Z',
    'M1532 700L1538 686 1546 701 1549 743 1532 751Z M1512 724L1515 718 1524 733 1523 752Z M1487 751L1490 740 1501 772 1490 776Z'
  ]
].map(paths=>new Path2D(paths.join(' ')));

// Make two seamless transparent tiles once. Colour, scale and drift differ
// between the distant dust and the brighter stars behind the polished faces.
export function starTile(random,near){
  const tile=document.createElement('canvas');
  const n=256;
  tile.width=tile.height=n;
  const c=tile.getContext('2d');
  if(!near){
    for(let x=0;x<n;x++){
      const y=n*.5+Math.sin(x*TAU/n)*35+Math.sin(x*TAU*2/n+1)*9;
      const tint=c.createLinearGradient(0,y-74,0,y+74);
      for(const [at,color] of [[0,'#6130ff00'],[.28,'#5d59ff68'],[.45,'#d687ffa0'],[.51,'#ffe0ffac'],[.56,'#90c3ffa1'],[.71,'#3ce6ff73'],[1,'#507fff00']])tint.addColorStop(at,color);
      c.fillStyle=tint;
      c.fillRect(x,0,1,n);
    }
  }
  for(let i=0;i<(near?65:580);i++){
    const x=random()*n,y=random()*n;
    const bright=near&&i%5===0;
    const r=bright?8:near?2.6:1.25;
    c.globalAlpha=(.38+random()*.62)*(near?1:.8);
    for(const dx of [x,x-n,x+n])for(const dy of [y,y-n,y+n]){
      if(dx<-r||dx>n+r||dy<-r||dy>n+r)continue;
      if(bright){
        const glow=c.createRadialGradient(dx,dy,0,dx,dy,r);
        glow.addColorStop(0,'#ffffff');glow.addColorStop(.28,'#8af0ff9c');glow.addColorStop(1,'#b784ff00');
        c.fillStyle=glow;c.fillRect(dx-r,dy-r,2*r,2*r);
        c.fillStyle='#ffffff';
        c.beginPath();
        for(let k=0;k<8;k++){
          const a=k*TAU/8,rad=k%2?1.3:5.7;
          c.lineTo(dx+rad*.72*Math.cos(a),dy+rad*Math.sin(a));
        }
        c.fill();
      }else{
        c.fillStyle=i%3?'white':'#c3faff';
        c.beginPath();c.arc(dx,dy,(.18+random()*.45)*r,0,TAU);c.fill();
      }
    }
  }
  return tile;
}

function galaxy(ctx,pane,layers,t){
  ctx.save();
  ctx.clip(facets[pane]);
  ctx.fillStyle='#1a136c55';
  ctx.fillRect(0,0,W,H);
  for(const [i,pattern] of layers.entries()){
    const scale=i ? .88 : .72;
    const phase=t%64/64;
    const dx=256*phase*(pane?-1:1),dy=-256*phase*(i?2:1);
    pattern.setTransform(new DOMMatrix().rotate(pane?18:-28).scale(scale).translate(dx,dy));
    ctx.fillStyle=pattern;
    ctx.globalAlpha=i ? .98 : .68;
    ctx.fillRect(0,0,W,H);
  }
  ctx.restore();
}


// Each flower is cut along its petals so a gust can move the head while
// the stem stays rooted. The rock and the rest of the valley never move.
const flowers=[
  [54,734,64,688,'M39 663Q54 665 61 675Q71 656 79 669L78 678Q92 678 79 686Q91 688 91 702Q83 693 74 692L78 706 68 701 56 705 56 693 47 694 35 681Q41 678 51 679Z'],
  [161,779,169,744,'M146 729Q152 727 158 731L155 717Q164 721 166 727L173 716Q179 719 178 730Q193 726 190 734L184 742Q193 743 198 752L186 751Q190 759 188 764Q180 754 169 753L154 761 158 749 150 748 158 743Q149 741 146 729Z'],
  [196,778,204,753,'M199 739L204 747 212 747 212 750 208 752 216 761 206 759 201 767 199 759 193 755 195 751 200 751Z'],
  [61,825,60,782,'M49 764Q58 766 61 772Q69 764 77 767L73 779Q81 777 84 785L74 790 75 795 62 790Q51 799 50 790L53 787 38 781 50 777Z'],
  [1628,701,1650,674,'M1627 678L1633 673 1627 667 1641 666 1639 659 1646 661 1651 656 1658 661 1654 671 1670 664 1666 673 1660 676 1666 682 1658 682 1652 691 1646 682 1637 691 1634 687 1639 680Z'],
  [1681,662,1705,635,'M1682 638L1690 632 1697 631 1695 620 1702 623 1708 618 1710 622 1723 615 1719 625 1712 631 1717 637 1708 642 1704 638 1692 650 1691 642 1683 645Z'],
  [1727,658,1742,628,'M1722 624L1730 619 1728 612 1738 616 1741 608 1746 614 1761 610 1754 622 1762 628 1755 633 1752 642 1741 638 1738 644 1732 641 1725 644 1728 633 1724 631 1732 624Z']
];

function cutBloom(plate,[rootX,rootY,x,y,d]){
  const sprite=document.createElement('canvas');
  sprite.width=sprite.height=72;
  const ctx=sprite.getContext('2d'),outline=new Path2D(d);
  ctx.translate(36-x,36-y);
  ctx.clip(outline);
  ctx.drawImage(plate,0,0,W,H);
  return {rootX,rootY,x,y,sprite,outline};
}

// A steady breeze ripples across the banks, with stronger occasional gusts.
export function wind(t,x){
  const phase=t%36-x/W*1.9;
  const wave=t-x*.003;
  let force=.26*Math.sin(wave*1.75)+.13*Math.sin(wave*2.75+x*.029);
  for(const peak of [2.2,14.7,27.5]){
    const dt=phase-peak;
    if(dt< -1.6||dt>3.6)continue;
    force+=.8*Math.exp(-dt*dt*1.6)+.35*Math.exp(-((dt-1.1)**2)*5)-.16*Math.exp(-((dt-2)**2)*3);
  }
  return force;
}

function meadow(bank,random){
  // Mossy banks, each defined by a polyline along the ground.
  const beds=bank?[
    [[1426,796],[1474,788],[1513,779],[1566,753]],
    [[1543,655],[1587,623],[1641,596],[1701,578],[1741,564]],
    [[1596,720],[1633,700],[1671,680],[1736,654],[1774,631]],
    [[1492,832],[1575,812],[1653,779],[1745,751]],
  ]:[
    [[0,476],[42,489],[95,519],[153,554]],
    [[160,646],[202,659],[252,678],[286,698]],
    [[0,712],[78,712],[153,746],[220,769],[316,784],[400,794]],
    [[0,814],[109,811],[166,808],[229,822],[346,807]],
  ];
  const blades=[];
  for(const [row,bed] of beds.entries()){
    for(let j=1;j<bed.length;j++){
      const [x0,y0]=bed[j-1],[x1,y1]=bed[j];
      const density=row>1 ? .78 : .58;
      for(let i=0;i<(x1-x0)*density;i++){
        const f=random(),x=x0+(x1-x0)*f,y=y0+(y1-y0)*f+random()*11+Math.sin(x*.14)*3;
        if(Math.sin(x*.44)+Math.cos(x*.23)<-.85)continue;
        const h=(4+random()**2*15)*(row===3?1.3:row===2?1:.74);
        const palette=row===3?['#374985','#624b96','#245c8a','#2a4083']:['#a5c2ba','#86975e','#e8ce88','#51877c','#739ab4'];
        blades.push({x,y,h,lean:random()*1.3-.65,colour:palette[Math.floor(random()*palette.length)],bud:random()<.065});
      }
    }
  }
  return blades;
}

function grass(ctx,blades,t){
  ctx.globalAlpha=.52;
  for(const {x,y,h,lean,colour,bud} of blades){
    const gust=wind(t,x),sway=gust*(.68+.15*Math.sin(x*.04-t*7)+.11*Math.cos(x*.3+t*4));
    const tilt=lean+sway;
    const u=x+h*Math.sin(tilt),v=y-h*Math.cos(tilt*.82);
    ctx.fillStyle=colour;
    ctx.beginPath();ctx.moveTo(x-1,y);
    ctx.quadraticCurveTo(x+lean*h*.16-1,y-h*.61,u,v);
    ctx.quadraticCurveTo(x+lean*h*.16+.7,y-h*.54,x+1,y);
    ctx.fill();
    if(bud){
      ctx.fillStyle='#ffcfed';
      ctx.beginPath();ctx.ellipse(u,v,1.4,2.2,tilt,0,TAU);ctx.fill();
    }
  }
  ctx.globalAlpha=1;
}

function breeze(ctx,blooms,t){
  for(const {rootX,rootY,x,y,sprite,outline} of blooms){
    const gust=wind(t-y*.0004,x);
    // Keep the head and its occlusion mask on every frame, including at
    // zero velocity. Dropping either reveals the painted bloom underneath.
    const drift=gust*(.16+.027*Math.sin(x+t*6.8));
    const len=rootY-y;
    const dx=len*Math.sin(drift),dy=len*(1-Math.cos(drift));
    // Reveal the shade of the foliage underneath each moving flower.
    ctx.fillStyle=y>757?'#161f52':x<400?'#3f4167':'#653968';
    ctx.fill(outline);
    ctx.beginPath();ctx.moveTo(rootX,rootY);
    ctx.quadraticCurveTo(rootX,rootY-len*.55,x+dx,y+dy);
    ctx.lineWidth=1.8;ctx.strokeStyle='#829477';ctx.stroke();
    ctx.save();
    ctx.translate(x+dx,y+dy);
    ctx.rotate(drift*.76);
    ctx.drawImage(sprite,-36,-36);
    ctx.restore();
  }
}

export function animateValley(host,reduce,hero,viewer){
  const plate=new Image();
  // Only animate the two painted bands when they are on screen, whether
  // the valley frames the devices or the core.
  function band(top,bottom){
    const el=document.createElement('span');
    el.style.cssText=`position:absolute;inset:${top}% 0 ${bottom}%`;
    host.append(el);
    return el;
  }
  const crystals=band(13,10),banks=band(49,3),visible=new Set();
  let seed=747;
  const random=()=>((seed=Math.imul(1664525,seed)+1013904223>>>0)/4294967296);
  let panels,frame,previous=0,time=0;
  function create(){
    const tiles=[starTile(random,false),starTile(random,true)];
    return [0,1].map(side=>{
      const el=document.createElement('canvas');
      const ctx=el.getContext('2d');
      const layers=tiles.map(tile=>ctx.createPattern(tile,'repeat'));
      const blades=meadow(side,random);
      const blooms=flowers.filter(f=>Number(f[0]>W/2)===side).map(f=>cutBloom(plate,f));
      host.append(el);
      return {ctx,side,layers,blades,blooms,el};
    });
  }
  function resize(){
    if(!panels)return;
    const ratio=Math.min(1.75,devicePixelRatio);
    const w=Math.ceil(host.clientWidth*strip/W*ratio);
    const h=Math.ceil(host.clientHeight*ratio);
    for(const {el,ctx,side} of panels){
      if(el.width===w&&el.height===h)continue;
      el.width=w;
      el.height=h;
      ctx.setTransform(el.width/strip,0,0,el.height/H,0,0);
      if(side)ctx.translate(strip-W,0);
    }
    paint();
  }
  function paint(){
    for(const {ctx,side,layers,blades,blooms} of panels){
      ctx.clearRect(0,0,W,H);
      if(visible.has(crystals))galaxy(ctx,side,layers,time);
      if(visible.has(banks)){
        grass(ctx,blades,time);
        breeze(ctx,blooms,time);
      }
    }
  }
  function tick(now){
    if(now-previous>=1000/30){
      if(previous)time+=Math.min(now-previous,100)/1000;
      previous=now;
      paint();
    }
    frame=requestAnimationFrame(tick);
  }
  function sync(){
    cancelAnimationFrame(frame);
    previous=0;
    if(document.hidden||reduce.matches||!visible.size||
       hero.classList.contains('scene-paused')||viewer.open)return;
    if(!plate.src)plate.src='/design/art/crystal-valley.webp';
    if(!plate.complete||!plate.naturalWidth)return;
    if(!panels){panels=create();resize()}
    frame=requestAnimationFrame(tick);
  }
  const observer=new MutationObserver(sync);
  const viewport=new IntersectionObserver(entries=>{
    for(const {target,isIntersecting} of entries){
      if(isIntersecting)visible.add(target);
      else visible.delete(target);
    }
    sync();
  // The sticky toolbar covers at least the top 64px on every breakpoint.
  },{rootMargin:'-60px 0px 24px'});
  viewport.observe(crystals);
  viewport.observe(banks);
  observer.observe(hero,{attributes:true,attributeFilter:['class']});
  observer.observe(viewer,{attributes:true,attributeFilter:['open']});
  new ResizeObserver(resize).observe(host);
  document.addEventListener('visibilitychange',sync);
  reduce.addEventListener('change',sync);
  plate.addEventListener('load',sync);
  sync();
}
