// Share the production form, subscriber count, consent links and news.js
// handlers. Only the frame and the art change between previews.
export const letters=[
  {id:'star-mail',title:'Star Mail'},
  {id:'postcard',title:'Postcard'},
  {id:'echo',title:'Echo'},
];
export const orbitLetter=letters.find(letter=>letter.id==='postcard');

const art={
  'star-mail':'<img class="mail-wing" alt="" width="552" height="368" src="/design/art/star-mail.webp">',
  postcard:`<span class="mail-stamp" aria-hidden="true">
    <img alt="" width="960" height="960" src="/design/art/hello.webp">
    <svg viewBox="0 0 94 60" fill="none" stroke="currentColor" stroke-width="2.5">
      <circle cx="66" cy="30" r="26"/><circle cx="66" cy="30" r="20" stroke-dasharray="2 3"/>
      <path d="M1 20q12-7 25 0t25 0M1 29q12-7 25 0t25 0M1 38q12-7 25 0t25 0"/>
    </svg>
  </span>`,
  echo:'<img class="mail-echo" alt="" width="960" height="960" src="/design/art/flight.webp">',
};

export function newsletter(source,{id}){
  const start=source.indexOf('<section class="news ');
  const end=source.indexOf('</section>',start);
  if(start<0||end<0||!art[id])throw Error('Missing Orbit newsletter or art');
  const form=source.slice(start,end)
    .replace('class="news u-sticker"','class="news"')
    .replace(/<span class="news-ic".*?<\/span>/,art[id])
    .replace('Get the newsletter</h2>','Get the <em>newsletter.</em></h2>')
    .replace('Now and then, unsubscribe any time. Sent with EmailOctopus; protected by reCAPTCHA', 'Unsubscribe anytime. Sent with EmailOctopus. Protected by reCAPTCHA')
    .replace('<span class="news-field">','<span class="news-field"><svg class="u-i" aria-hidden="true"><use href="#i-mail"/></svg>');
  return `<div class="rd-mail" data-letter="${id}">
    <div class="mail-sky" aria-hidden="true">
      <div class="mail-lights"></div>
      <div class="gt-clouds" id="clouds"><i></i><i></i></div>
    </div>
    ${form}</section>
  </div>`;
}
