// A suggestion for this visit. These short combinations fit in the name bar.
// A name is saved by the shared chat only once the visitor edits it or posts.
const starts=[
  'Astro','Luna','Cosmo','Moon','Comet','Star','Solar','Nova',
  'Orbit','Pluto','Sky','Mars','Venus','Saturn','Neon','Lunar',
  'Jade','Peach','Mint','Blue','Icy','Honey','Jelly','Cozy',
  'Tiny','Fuzzy','Lucky','Pixel','Sunny','Misty','Boba','Cloud'
];
const ends=[
  'Mochi','Puff','Bean','Otter','Bat','Moth','Fox','Kiwi',
  'Bun','Panda','Tofu','Cat','Frog','Owl','Crab','Bee',
  'Wisp','Taco','Roo','Coco','Yak','Bao','Cub','Mango',
  'Finch','Seal','Koala','Duck','Pup','Gecko','Lynx','Bunny'
];

export function visitorName(random=Math.random){
  const pick=list=>list[Math.floor(random()*list.length)];
  return pick(starts)+pick(ends);
}
