// Each moving detail lives in its own island's painted coordinates.
export function turbines(){
  const rotor=(x,y,size)=>`<g transform="translate(${x},${y}) scale(${size})">
    <g class="rd-rotor">${[0,120,240].map(angle=>`<g transform="rotate(${angle})">
      <path d="M-3 -2 L-9 -30 Q-8 -59 0 -88 Q4 -90 5 -79 L5 -18 L3 0Z" fill="#fff4df" stroke="#8878ab" stroke-width="2"/>
      <path d="M-3 -5 L-9 -30 L0 -85 L-2 -30 L2 -5" fill="#a89bea"/>
      <path d="M-2 -76L0 -87L4 -83L5 -76Z" fill="#ff9385"/>
    </g>`).join('')}</g>
    <circle r="9" fill="#8a79b2" stroke="#ffe9da" stroke-width="2"/><circle r="4" cy="-2" fill="#fff4df"/>
  </g>`;
  return `<svg viewBox="0 0 627 627">${rotor(153,164,.76)}${rotor(395,86,1.16)}${rotor(504,203,.55)}</svg>`;
}

export function windsock(){
  return `<svg viewBox="0 0 627 627">
    <g transform="translate(151 151)">
      <path d="M0 82V0" stroke="#8972a1" stroke-width="6"/><path d="M2 82V0" stroke="#ffdeb1" stroke-width="2"/>
      <g class="rd-sock">
        <path d="M0 0L13 -14V14Z" stroke="#e0d6fb" stroke-width="2" fill="none"/>
        <path d="M13 -14Q50 -15 64 0L64 16Q43 9 13 14Z" fill="#fa6849"/>
        <path d="M30 -14L44 -11L43 12L29 12Z" fill="#fff9de"/>
        <g class="rd-tail">
          <path d="M61 -2L106 13V25L61 15Z" fill="#f86a52"/>
          <path d="M62 -2L77 3L75 18L60 15Z" fill="#fff9de"/>
          <path d="M61 11L106 22V26L61 16Z" fill="#723977" opacity=".47"/>
        </g>
        <ellipse cx="13" rx="5" ry="14" fill="#9b475d" stroke="#ffab78" stroke-width="2"/>
      </g>
    </g>
  </svg>`;
}

// Highlight streaks accelerate and dissolve below the lip of each falls.
export function falls(east=false){
  const flows=east ? [
    'M913 628 C980 635 1022 645 1038 693 S1030 908 1046 1110',
    'M954 634 C1026 643 1059 650 1060 701 S1044 876 1066 1040',
    'M980 624 Q1083 637 1080 704 T1072 990',
  ] : [
    'M252 191 Q258 193 258 211 L258 223 M279 228 L279 248 M310 249 Q321 252 318 273 V331',
    'M298 248 Q310 251 308 276 V333 M368 337 Q378 339 377 347 V402 M390 412 V553',
    'M305 347 Q330 351 323 382 L321 650',
    'M296 350 Q314 352 313 372 L306 645',
  ];
  return `<svg viewBox="0 0 ${east?'1374 1145':'627 627'}" class="rd-water" fill="none" stroke-linecap="round">
    ${flows.map((d,i)=>`<path d="${d}" stroke="${i%2?'#b3fdff':'#fff'}" stroke-width="${east?8:5}" stroke-dasharray="${east?'34 62 8 34':'15 29 4 21'}"/>`).join('')}
  </svg>`;
}
