// Films the app's motion: runs the films in apps/uplink/test/motion, then makes each one a GIF (real speed, then a
// quarter) and an MP4 in build/motion/.
//
//   node tool/motion/film.mjs                 every film
//   node tool/motion/film.mjs travel unread   those two
//   node tool/motion/film.mjs --cost          no pictures: what the frames of each film built, laid out and painted
import { execFileSync, spawnSync } from 'node:child_process'
import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync, statSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const app = path.join(root, 'apps/uplink')
const out = path.join(root, 'build/motion')
const only = process.argv.includes('--encode-only')
const cost = process.argv.includes('--cost')
// Its own folder for each run, so two can film at once.
const raw = path.join(out, only ? 'raw' : `raw-${process.pid}`)
const names = process.argv.slice(2).filter((a) => !a.startsWith('--'))

mkdirSync(raw, { recursive: true })
let failed = 0
if (!only) {
  const files = readdirSync(path.join(app, 'test/motion')).filter((f) => f.endsWith('_film.dart'))
    // A film is asked for by the name it is declared with, so only the files that declare one are compiled.
    .filter((f) => !names.length || names.some((n) => readFileSync(path.join(app, 'test/motion', f), 'utf8').includes(`'${n}'`)))
  if (!files.length) throw new Error(`No film is named ${names.join(', ')}`)
  const run = spawnSync('flutter', ['test', '--no-pub', ...files.map((f) => `test/motion/${f}`)], {
    cwd: app, stdio: 'inherit', env: { ...process.env, MOTION_FILM: raw, MOTION_ONLY: names.join(','), ...(cost ? { MOTION_COST: '1' } : {}) },
  })
  // The sample accounts write a folder each beside the app.
  for (const d of ['studio-slack', 'studio-discord']) rmSync(path.join(app, d), { recursive: true, force: true })
  // One that broke does not cost the others their film.
  failed = run.status ?? 1
}

if (cost) {
  const bill = readdirSync(raw).filter((f) => f.endsWith('.cost')).map((f) => {
    const { name, frames } = JSON.parse(readFileSync(path.join(raw, f), 'utf8'))
    const sum = (i) => frames.reduce((n, frame) => n + frame[i], 0)
    return { film: name, 'frames that worked': frames.filter((frame) => frame.some(Boolean)).length, built: sum(0), 'laid out': sum(1), painted: sum(2) }
  }).sort((a, b) => b.painted - a.painted)
  console.table(bill)
  rmSync(raw, { recursive: true, force: true })
  process.exit(failed)
}

const slow = 4
for (const f of readdirSync(raw).filter((f) => f.endsWith('.json'))) {
  const { name, width, height, frames, ms } = JSON.parse(readFileSync(path.join(raw, f), 'utf8'))
  const reel = path.join(raw, `${name}.rgba`)
  const input = ['-f', 'rawvideo', '-pix_fmt', 'rgba', '-s', `${width}x${height}`, '-r', String(1000 / ms), '-i', reel]
  const gif = path.join(out, `${name}.gif`), mp4 = path.join(out, `${name}.mp4`)
  const w = Math.min(width, 760)
  // Real speed, a short hold, then the same again slowed down, with a bar along the foot that says which.
  const graph = [
    `[0:v]format=rgb24,scale=${w}:-2:flags=lanczos,split=2[a][b]`,
    `[a]tpad=stop_mode=clone:stop_duration=0.5[real]`,
    `[b]setpts=${slow}*PTS,fps=25,drawbox=x=0:y=ih-3:w=iw:h=3:color=0x86edc5@0.9:t=fill,tpad=stop_mode=clone:stop_duration=0.6,fps=50[slow]`,
    `[real]fps=50[r];[r][slow]concat=n=2:v=1[all]`,
    `[all]split[x][y];[x]palettegen=max_colors=200:stats_mode=diff[p];[y][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle`,
  ].join(';')
  execFileSync('ffmpeg', ['-y', '-v', 'error', ...input, '-filter_complex', graph, gif])
  execFileSync('ffmpeg', ['-y', '-v', 'error', ...input, '-vf', 'pad=ceil(iw/2)*2:ceil(ih/2)*2', '-c:v', 'libx264', '-crf', '19',
    '-preset', 'slow', '-pix_fmt', 'yuv420p', '-movflags', '+faststart', mp4])
  rmSync(reel)
  // Six moments side by side, to check a film without playing it.
  if (process.argv.includes('--strip')) {
    execFileSync('ffmpeg', ['-y', '-v', 'error', '-i', mp4, '-vf', `select='not(mod(n,${Math.max(1, Math.floor(frames / 12))}))',scale=360:-2,tile=6x2:padding=6`,
      '-fps_mode', 'vfr', '-frames:v', '1', path.join(out, `${name}.png`)])
  }
  console.log(`${name}: ${frames} frames, gif ${(statSync(gif).size / 1024).toFixed(0)} KB, mp4 ${(statSync(mp4).size / 1024).toFixed(0)} KB`)
}
if (!only) rmSync(raw, { recursive: true, force: true })
process.exit(failed)
