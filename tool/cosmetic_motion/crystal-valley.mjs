// Coordinates are in the approved 1536 x 1024 sheet. All flower heads and
// pendants come from design.png. The clean plate fills newly exposed areas.
import { createRequire } from 'node:module';
import { mkdirSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';
import { strict as assert } from 'node:assert';

const root = fileURLToPath(new URL('../../', import.meta.url));
const work = join(root, 'build/cosmetic_motion');
const art = join(root, 'tool/art/cosmetics/crystal-valley');
const { createCanvas, loadImage, Path2D, DOMMatrix } = createRequire(join(work, 'package.json'))('@napi-rs/canvas');
// Use the website's actual tiles and wind field in an offline canvas.
globalThis.Path2D = Path2D;
globalThis.document = {createElement: () => createCanvas(1, 1)};
const { starTile, wind } = await import('../../apps/website/src/redesigns/public/valley.js');
const [original, clean] = await Promise.all(['design', 'underlay'].map(name => loadImage(join(art, name+'.png'))));
const tau = 2 * Math.PI, {sin, cos, pow} = Math;
const clamp = n => Math.min(1, Math.max(0, n));
const ease = n => clamp(n)**2 * (3 - 2*clamp(n));
const wave = n => .5 + .5 * cos(tau*n);
const cycle = n => n - Math.floor(n);
const ctx = (w,h) => createCanvas(w,h).getContext('2d');
const path = d => new Path2D(d);
const frames = 120;
let seed = 747;
const random = () => (seed = Math.imul(1664525,seed)+1013904223 >>> 0)/4294967296;
const tiles = [starTile(random, false), starTile(random, true)];

// Use the original rails and gold hardware. Only substitute the text panel,
// swinging jewels' shadows and flower beds. Exclude the adjacent nameplate.
function background() {
  const c = ctx(1536,1024);
  c.drawImage(original, 0, 0);
  c.save();
  c.clip(path([
    'M660 190L705 190 708 182 714 181 721 185 771 200V295H660Z',
    'M86 781L104 781 119 817 148 832 185 850 258 874 275 922 86 924Z',
    'M510 922L516 893 609 844 670 835 694 797 694 923Z',
    'M901 489L942 490 975 509 992 491 1048 526 1064 580 923 579Z',
    'M1164 570L1171 521 1233 494 1251 511 1303 483 1316 518 1210 590Z',
    'M765 654H1505V859H765Z'
  ].join(' ')));
  c.drawImage(clean, 0, 0);
  c.restore();
  const pixels = c.getImageData(0,0,1536,1024), a = pixels.data;
  // Unmix the dark navy matte in linear coverage at the silhouette. The
  // name field stays opaque and dark, even when worn over white.
  const panel = path('M784 758L839 699H1400L1468 758 1405 820H841Z');
  // Hold out the shadows between the leaves and the dark grooves in
  // the quartz. Keying these by luminance alone reveals the UI below.
  const holdout = ctx(1536,1024);
  holdout.fill(panel);
  for (const d of [
    'M95 795L112 751 144 721 152 761 136 818 149 807 143 837 167 813 173 838 168 867 186 849 190 866 180 890 202 891 234 905 267 921 162 923 130 902 97 869Z',
    'M514 921L560 906 589 892 610 890 603 849 613 830 628 845 633 870 639 807 663 781 675 811 669 842 686 819 683 875 657 893 622 923Z',
    'M891 473L909 475 896 453 900 418 930 442 951 505 950 492 959 473 974 490 983 533 1006 547 1046 552 1071 564 1114 560 1156 564 1185 553 1217 547 1242 533 1250 490 1265 472 1274 492 1272 508 1294 442 1325 418 1330 453 1317 481 1338 469 1322 499 1290 524 1252 549 1215 571 1165 585 1113 591 1066 585 1011 573 958 544 918 514Z',
    'M690 160L703 160 704 186 696 181Z'
  ]) holdout.fill(path(d));
  const solid = holdout.getImageData(0,0,1536,1024).data;
  for (let y=0, i=0; y<1024; y++) for(let x=0; x<1536; x++, i+=4) {
    if (solid[i+3]===255) continue;
    const v = Math.max(a[i]-4, a[i+1]-7, a[i+2]-34);
    const alpha = Math.max(solid[i+3]/255,clamp((v-9)/194 + .45*ease((v-27)/80)));
    if(alpha===0) { a.fill(0,i,i+4); continue; }
    a[i] = (a[i] - 4*(1-alpha))/alpha;
    a[i+1] = (a[i+1] - 7*(1-alpha))/alpha;
    a[i+2] = (a[i+2] - 34*(1-alpha))/alpha;
    a[i+3] = alpha*255;
  }
  c.putImageData(pixels,0,0);
  return c.canvas;
}

const base = background();
// x,y are the stamens, followed by root offset, stem length and the
// silhouette in sheet coordinates. Give the stems different flexibilities.
const blossoms = [
  [122,898, 9,13,'M115 891L122 895Q127 885 126 897L130 898 126 901 129 905 122 904 117 907 118 901 113 899 118 896Z'],
  [157,863, -6,20,'M151 856L157 858 161 851 162 859 167 861 162 864 161 870 155 866 151 869Z'],
  [199,870, 4,26,'M193 868L196 866 195 863 200 866 203 860 204 867 209 867 206 871 202 871 199 875Z'],
  [218,884, -10,19,'M210 879Q215 878 217 882Q219 873 222 879L222 883Q232 884 221 887L219 892 216 887 210 888 213 884Z'],
  [214,903, 8,13,'M204 897Q207 894 211 898Q212 889 216 896L218 900Q226 898 223 903L220 904Q226 911 217 909L215 906Q212 914 210 909L209 906Q198 903 208 901Z'],
  [126,857, 11,33,'M103 845Q114 842 121 849Q119 841 126 833Q134 839 132 849Q138 842 149 847Q146 857 135 859Q144 862 144 875Q132 875 126 866Q121 875 107 873Q108 863 117 859Q107 856 103 845Z'],
  [171,890, 8,30,'M143 881Q153 876 164 881Q159 874 162 865Q175 867 178 881Q183 871 193 874Q192 883 184 887Q194 888 198 904Q186 906 178 898Q176 909 163 914Q157 904 163 896Q149 896 143 881Z'],
  [655,898,-9,18,'M647 895L652 894 651 889 656 894Q661 885 660 895L665 896 660 899 657 906 653 902 649 905 652 899Z'],
  [590,868,2,36,'M580 870L586 867Q580 857 590 864L593 859 594 866 599 865 597 869 592 871 590 875 588 870Z'],
  [568,883,10,20,'M559 884L563 882Q560 875 567 881Q572 871 572 880Q579 878 574 884L568 891 566 886Z'],
  [572,903,-5,14,'M560 901Q558 895 567 899Q570 892 573 896L574 898Q582 890 583 896L579 901Q588 907 576 907Q576 916 570 908Q558 917 563 905Z'],
  [657,862,-9,31,'M640 859Q642 854 650 855Q652 845 657 854Q665 840 666 854Q674 851 676 856L669 863Q677 868 670 871L660 868Q656 879 650 875L649 867Q637 867 640 859Z'],
  [615,889,-10,31,'M590 875Q601 871 609 879Q608 869 620 865Q629 873 625 883Q632 874 644 883Q640 895 625 895Q632 904 624 914Q613 910 611 899Q603 907 588 905Q590 893 602 889Q593 887 590 875Z'],
  [930,505,9,14,'M921 505L926 503 926 497 931 500 934 494 936 502 941 505 935 508 931 514 928 509Z'],
  [992,511,6,27,'M982 512L987 509 986 502 991 505Q996 496 997 507Q1008 505 999 514L1000 520 993 516 988 521 988 515Z'],
  [1041,539,-7,17,'M1032 536L1039 537 1038 530 1043 535 1047 530 1046 536 1051 537 1044 541 1040 546 1039 542 1034 542Z'],
  [962,525,13,21,'M947 525Q947 520 955 520Q952 511 961 517Q966 508 970 515L969 522 979 522Q977 528 972 529L974 538 965 534Q958 545 955 538L956 530Q950 531 947 525Z'],
  [1009,545,11,23,'M987 535Q998 534 1003 540Q998 530 1008 521Q1016 526 1016 536Q1021 530 1030 532Q1027 541 1020 545Q1031 545 1031 559Q1019 557 1014 553Q1013 563 1000 567Q996 558 1001 550Q989 548 987 535Z'],
  [1183,539,8,16,'M1173 537L1180 535 1179 530 1185 535 1188 529 1188 536 1194 539 1185 546 1183 542 1178 542Z'],
  [1231,510,-9,23,'M1221 511L1226 508Q1225 494 1233 505L1238 501 1238 509 1243 509 1239 515 1235 519 1230 516 1225 520 1226 515Z'],
  [1297,504,-10,15,'M1286 506L1292 501 1293 494 1298 498 1304 495 1303 503 1308 505 1301 508 1298 515 1293 509Z'],
  [1260,525,-10,21,'M1244 521Q1247 519 1253 520Q1250 510 1257 512L1262 516Q1270 508 1269 520L1277 523Q1274 531 1268 530Q1275 545 1261 534Q1248 541 1252 530Z'],
  [1214,545,-10,23,'M1196 532Q1205 529 1210 534Q1211 525 1221 521Q1227 531 1222 539Q1227 532 1239 535Q1236 547 1221 550Q1229 559 1222 566Q1213 563 1210 553Q1202 560 1193 560Q1195 547 1206 545Q1199 542 1196 532Z'],
  [1345,798,7,21,'M1326 784Q1336 783 1341 788Q1339 780 1347 775Q1356 780 1353 791Q1359 785 1366 790Q1362 802 1353 803Q1359 812 1350 820Q1338 813 1341 804Q1337 811 1321 811Q1324 799 1334 797Q1327 795 1326 784Z'],
  [1385,797,-9,16,'M1371 789Q1378 786 1385 792Q1390 784 1399 789L1394 796Q1405 804 1391 804Q1391 815 1383 811L1381 804Q1367 806 1371 798L1376 795Z'],
].map(([x,y,rx,len,d]) => {
  const c = ctx(68,68);
  c.translate(34-x,34-y);
  c.clip(path(d));
  c.drawImage(original,0,0);
  // Suppress dark pixels just outside the pale tips without dulling the pink veins.
  const data = c.getImageData(0,0,68,68);
  const px = data.data;
  for(let i=0; i<px.length; i+=4) px[i+3] *= ease((px[i]-83)/104);
  c.putImageData(data,0,0);
  return {x,y,rx,len,sprite:c.canvas};
});

// Crossfade two samples of the same wind through the wrap so displacement
// and velocity both match. The front reaches each stem at a different time.
function breeze(t,x) {
  const v = 5*t + .25, transition = ease((t-.72)/.28);
  return (1-transition)*wind(v,x) + transition*wind(v-5,x);
}

function garden(c,t,x0,x1,y0) {
  for(const {x,y,rx,len,sprite} of blossoms) {
    if(x<x0 || x>x1 || (y>650)!==y0) continue;
    const a = tau*t;
    const swing = .29*breeze(t,x) + .052*sin(a*2-x*.024) + .024*sin(a*5+y);
    // Rotation around the root plus a little torsion in the corolla.
    const dx = len*sin(swing) + rx*(1-cos(swing)), dy = len*(1-cos(swing))-rx*sin(swing);
    c.save();
    c.beginPath();
    c.moveTo(x+rx,y+len*.94);
    c.quadraticCurveTo(x+rx*.42+dx*.16,y+len*.35,x+dx,y+dy);
    c.lineWidth = len>19 ? 1.7 : 1;
    c.strokeStyle = '#9287a4';
    c.stroke();
    c.translate(x+dx,y+dy);
    c.rotate(.8*swing + .044*sin(a*3+x));
    c.scale(cos(.18*sin(a*2+y)+.65*swing), 1+.035*sin(3*a+x));
    c.shadowColor = '#180d42af';
    c.shadowBlur = 3;
    c.shadowOffsetY = 2;
    c.drawImage(sprite,-34,-34);
    c.restore();
  }
}

function glow(c,x,y,r,rgb,alpha) {
  const g=c.createRadialGradient(x,y,0,x,y,r);
  g.addColorStop(0,'rgba('+rgb+','+alpha+')');
  g.addColorStop(.35,'rgba('+rgb+','+alpha*.44+')');
  g.addColorStop(1,'rgba('+rgb+',0)');
  c.fillStyle=g;
  c.fillRect(x-r,y-r,2*r,2*r);
}

function glint(c,x,y,r,v,angle=0) {
  if(v<.015)return;
  c.save();
  c.translate(x,y);
  c.rotate(angle);
  c.globalCompositeOperation = 'screen';
  glow(c,0,0,Math.min(38,r*1.65),'117,151,255',v*.67);
  glow(c,0,0,r*.58,'147,250,255',v*.9);
  c.scale(.83,1);
  c.fillStyle = '#ffffff';
  c.globalAlpha = v;
  const h = r*(.22+.78*v);
  c.beginPath();c.moveTo(0,-h);
  // A tapered four-ray flare keeps the coloured heart of a jewel visible.
  const k=h*.021;
  c.bezierCurveTo(k,-k,k,-k,h,0);
  c.bezierCurveTo(k,k,k,k,0,h);
  c.bezierCurveTo(-k,k,-k,k,-h,0);
  c.bezierCurveTo(-k,-k,-k,-k,0,-h);
  c.fill();
  c.restore();
}

// Inset facets retain the original white edges. The near stars and distant
// nebula travel whole tile periods in five seconds, in opposing banks.
const banks = [
  [110,768,1,110,'M115 748L143 723 122 753Z M125 754L144 725 140 754Z M147 728L151 760 142 754Z M114 752L121 757 106 799 103 786Z M124 759L140 757 122 831 113 807Z M143 760L151 762 130 831 124 840Z M139 819L148 808 143 836 132 843Z M151 830L166 814 155 833Z M167 815L172 838 157 833Z M155 836L166 837 158 874 143 855Z M170 840L161 868 160 856Z M175 865L186 850 181 862Z M183 865L190 865 184 875 177 880Z'],
  [637,819,-1,90,'M641 807L660 783 649 807Z M652 809L662 784 664 809Z M665 785L674 811 667 808Z M640 811L647 813 636 854Z M650 814L665 811 654 853 639 870Z M667 812L674 814 664 849 658 849Z M606 847L614 831 617 848Z M616 831L628 845 620 849Z M605 851L616 851 619 865 611 873Z M619 852L628 849 631 877 624 877Z'],
  [928,461,1,95,'M901 420L918 448 903 451Z M904 421L929 441 920 448Z M897 451L899 424 902 451Z M898 455L903 455 917 488Z M906 453L920 450 942 510 925 493Z M923 450L930 445 946 496Z M951 491L959 474 958 490Z M961 475L973 489 961 490Z M952 494L959 494 964 512 955 519Z M961 493L973 492 978 528 969 512Z'],
  [1291,461,-1,95,'M1265 473L1273 490 1267 492Z M1262 474L1264 491 1252 488Z M1252 491L1263 494 1257 513 1247 524Z M1266 494L1273 492 1268 518 1262 512Z M1296 442L1322 420 1305 448Z M1308 449L1324 421 1321 449Z M1326 423L1329 449 1324 451Z M1295 446L1302 451 1279 501Z M1305 452L1319 453 1298 493 1282 511Z M1323 453L1328 453 1307 487Z'],
  [1404,763,-1,66,'M1364 767L1371 757 1369 769Z M1373 757L1377 769 1371 768Z M1364 770L1369 771 1361 792Z M1371 770L1377 770 1369 786Z M1400 744L1427 727 1408 750Z M1410 750L1428 729 1421 751Z M1429 733L1429 757 1423 752Z M1399 747L1405 752 1383 788Z M1407 754L1420 754 1392 789 1385 789Z M1423 755L1428 758 1401 787Z M1416 781L1443 768 1422 787Z']
].map(([x,y,dir,r,d])=>({x,y,dir,r,mask:path(d)}));

function galaxy(c,x,y,dir,r,mask,t) {
  c.save();
  c.clip(mask);
  c.fillStyle='#27117659';
  c.fillRect(x-r,y-r,2*r,2*r);
  c.globalCompositeOperation='screen';
  for(const [i,tile] of tiles.entries()) {
    const stars = c.createPattern(tile,'repeat');
    const phase = t+x*.00093;
    const scale = i?.51:.39;
    stars.setTransform(new DOMMatrix().translate(x,y).rotate(-dir*24).scale(scale)
      .translate(256*(dir*phase-.52),-256*(phase*(1+i)+.38)));
    c.globalAlpha = i?1:.92;
    c.fillStyle = stars;
    c.fillRect(x-r,y-r,2*r,2*r);
  }
  c.globalAlpha=1;
  const q=cycle(2*t+x*.0021);
  const dy=y+r*(1.2-q*2.4);
  const gleam=c.createLinearGradient(x,dy-19,x+dir*20,dy+19);
  for(const [at,color] of [[0,'#9263ff00'],[.38,'#65edff40'],[.5,'#ffecffba'],[.59,'#52f3ff73'],[1,'#6370ff00']])gleam.addColorStop(at,color);
  c.fillStyle=gleam;
  c.fillRect(x-r,y-r,2*r,2*r);
  c.restore();
}

const ornaments = [
  [715,180,714.5,227,48,'M715 178L729 214 761 227 729 239 715 277 700 239 666 227 700 214Z'],
  [858,695,858,759,67,'M858 692L878 740 926 759 877 778 858 829 838 778 789 759 838 740Z'],
  [1113,526,1113,565,40,'M1113 526L1126 554 1154 566 1125 578 1113 606 1101 578 1073 566 1101 554Z']
].map(([px,py,x,y,r,d])=>({px,py,x,y,r,shape:path(d)}));

function jewel(c,id,t) {
  const {px,py,x,y,r,shape}=ornaments[id];
  const a = tau*t;
  c.save();
  if(id<2) {
    // The attachment stays planted. Two modes of pendulum swing trail
    // the breeze, with smaller yaw from the swivel in the gold eyelet.
    const angle = id===0 ? -.12*breeze(cycle(t-.045),x) + .203*sin(3*a-.6)+.071*sin(4*a+1)+.023*sin(7*a)
      : .056*sin(2*a+.3)+.022*sin(5*a-.23);
    const yaw = id===0 ? .48*sin(2*a+.66)+.174*sin(5*a) : .24*sin(2*a-.44);
    c.translate(px,py);
    c.rotate(angle);
    c.scale(cos(yaw),1);
    c.translate(-px,-py);
    c.save();
    c.clip(shape);
    c.drawImage(original,0,0);
    c.restore();
  }
  const pulse = pow(wave(2*t+.27*id),3);
  c.save();
  c.clip(shape);
  c.globalCompositeOperation='screen';
  glow(c,x,y,r,'53,209,255',.2+.44*pulse);
  const q=cycle(2*t+.17*id);
  const s=x-r*1.65+q*3.3*r;
  const sheen=c.createLinearGradient(s-16,y-6,s+16,y+6);
  for(const [at,color] of [[0,'#cc93ff00'],[.33,'#a6f8ff33'],[.5,'#fffafeec'],[.62,'#ddbefd73'],[1,'#708bff00']])sheen.addColorStop(at,color);
  c.fillStyle=sheen;
  c.fillRect(x-r-3,y-r-4,2*r+6,2*r+8);
  c.restore();
  glint(c,x,y,r*.79,.13+.52*pulse,.08*sin(3*a));
  glint(c,x+r*.61,y,r*.27,pow(wave(2*t-.18+.17*id),9));
  glint(c,x-r*.63,y,r*.23,pow(wave(2*t-.82+.17*id),10));
  c.restore();
}

// A low aurora along the two lips of the plate. Keep the centre dark for
// live lettering. The travelling bead exits under the right-hand quartz.
function aurora(c,t) {
  c.save();
  c.clip(path('M789 759L845 705H1395L1457 759 1395 814H845Z'));
  c.globalCompositeOperation='screen';
  for(const dir of [1,-1]) {
    for(let n=0;n<3;n++) {
      const a=tau*(t*dir+n*.07);
      c.beginPath();
      for(let x=804;x<1428;x+=3) {
        const y=759+dir*(50+6*sin(x*.04-a)+9*cos(x*.017-a)+n*3-8*pow(wave((x-860)/590-t),6));
        c.lineTo(x,y);
      }
      c.strokeStyle=['#3f8fff65','#754dff55','#a362ff44'][n];
      c.shadowColor=n?'#9258ff':'#4bbaff';
      c.shadowBlur=9;
      c.lineWidth=1.3+n;
      c.stroke();
    }
  }
  c.shadowBlur=0;
  const p = cycle(t+.22);
  const v = ease(p*6)*ease((1-p)*7);
  for(let i=0;i<=22;i++) {
    const u=p-i*.0065;
    const x=856+u*542,y=796-5*sin(u*tau*2)+6*cos(u*tau);
    glow(c,x,y,9-i*.27,'100,175,255',.35*v*(1-i/22));
    if(i===0) glint(c,x,y,12,v,.16*sin(t*tau));
  }
  c.restore();
}

const scenes = {
  frame: {
    w:736,h:928,dx:-48,dy:-30,sx:1,sy:1,crop:[48,30,720,928],
    banks:[0,1],flowers:[70,700,true],jewel:0,
    sparks:[[118,712,14],[177,790,10],[652,758,15],[611,804,9],[144,722,11],[122,755,13],[167,815,9],[665,810,12],[618,850,8],[215,892,6],[570,860,7],[701,160,6]],
  },
  avatar: {
    // DressedFace places a 540 px portrait under this 768 px texture.
    // Leave a few pixels of overlap beyond the opening at every angle.
    w:768,h:768,dx:384-1112*1.10,dy:384-338*1.155,sx:1.10,sy:1.155,crop:[810,50,610,582],
    banks:[2,3],flowers:[890,1320,false],jewel:2,
    sparks:[[911,400,13],[957,448,9],[1315,397,14],[1267,445,11],[920,449,12],[961,492,7],[901,418,8],[1304,450,11],[1265,472,7],[1113,527,9],[1113,601,8]],
  },
  nameplate: {
    w:736,h:184,dx:-756,dy:-666,sx:1,sy:1,crop:[768,666,724,184],
    banks:[4],flowers:[1320,1420,true],jewel:1,
    sparks:[[1373,729,14],[1343,759,8],[1307,790,9],[1429,726,10],[1409,752,13],[1372,769,8],[858,687,5]],
  },
};

function draw(c,s,t) {
  const [x,y,w,h] = s.crop;
  c.clearRect(0,0,s.w,s.h);
  c.save();
  c.setTransform(s.sx,0,0,s.sy,s.dx,s.dy);
  c.imageSmoothingQuality='high';
  c.drawImage(base,x,y,w,h,x,y,w,h);
  if(s===scenes.nameplate) aurora(c,t);
  for(const k of s.banks) {
    const {x,y,dir,r,mask}=banks[k];
    galaxy(c,x,y,dir,r,mask,t);
  }
  for(const [j,[x,y,r]] of s.sparks.entries()) {
    const phase=t*(j%3===0?2:1)+j*.382;
    glint(c,x,y,r,pow(wave(phase),j%3===0?7:15),.14*sin(phase*tau));
  }
  garden(c,t,...s.flowers);
  jewel(c,s.jewel,t);
  c.restore();
}

for(const [name,scene] of Object.entries(scenes)) {
  const dir=join(work,name);
  mkdirSync(dir,{recursive:true});
  const c=ctx(scene.w,scene.h);
  for(let i=0;i<frames;i++) {
    if(process.argv.includes('--sample') && ![0,10,25,40,55,65,80,95,110,119].includes(i))continue;
    draw(c,scene,i/frames);
    writeFileSync(join(dir,String(i).padStart(3,'0')+'.png'),c.canvas.toBuffer('image/png'));
    if(!i) {
      const start=c.getImageData(0,0,scene.w,scene.h).data;
      draw(c,scene,1);
      const end=c.getImageData(0,0,scene.w,scene.h).data;
      const diff=start.reduce((n,v,i)=>n+(Math.abs(v-end[i])>1),0);
      assert(diff<32, name+' loop does not close, '+diff+' channels differ');
    }
  }
  console.log(name,scene.w,scene.h);
}
