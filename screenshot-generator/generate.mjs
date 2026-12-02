// MagicScribe App Store screenshot generator.
//
//   npm run preview   validate inputs, build frames + preview.html, open it
//   npm run export    the same, then render every frame to out/<width>x<height>/*.png (sizes: captions.json)
//
// Captions and frame order: captions.json. Look and feel: theme.css.
import { mkdirSync, writeFileSync, readFileSync, existsSync, rmSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { homedir } from 'node:os';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { execFileSync } from 'node:child_process';
import { readPngInfo, minAlpha, stripAlpha, decodePng } from './lib/png.mjs';

const ROOT = dirname(fileURLToPath(import.meta.url));
const W = 1320, H = 2868; // iPhone 6.9" App Store size
const BUILD = join(ROOT, 'build');
const OUT = process.env.OUT_DIR ? resolve(process.env.OUT_DIR) : join(ROOT, 'out'); // OUT_DIR = dry-run elsewhere

const config = JSON.parse(readFileSync(join(ROOT, 'captions.json'), 'utf8'));
const inputDir = resolve(config.inputDir.replace(/^~/, homedir()));
const frames = config.frames;
const N = frames.length;

// ---------------------------------------------------------------- validation
function validate() {
  const problems = [], warnings = [];
  for (const [i, f] of frames.entries()) {
    const path = join(inputDir, f.file);
    if (!existsSync(path)) { problems.push(`frame ${i + 1}: ${f.file} not found in ${inputDir}`); continue; }
    const info = readPngInfo(path);
    if (info.width !== W || info.height !== H) {
      // Never upscale — a soft screenshot reads as low quality on the store.
      problems.push(`frame ${i + 1}: ${f.file} is ${info.width}x${info.height}, needs exactly ${W}x${H} (recapture it; it won't be upscaled)`);
    } else if (minAlpha(path) < 255) {
      problems.push(`frame ${i + 1}: ${f.file} has transparent pixels — expected a raw, opaque capture`);
    }
    const lines = f.headline.split('\n');
    if (lines.length > 2) problems.push(`frame ${i + 1}: headline has ${lines.length} lines — max 2 (break lines with \\n)`);
    const highlights = (f.headline.match(/\*[^*]+\*/g) || []).length;
    if (highlights > 2) problems.push(`frame ${i + 1}: headline has ${highlights} highlighted phrases — max 2`);
    if (f.subheading && f.subheading.includes('\n')) problems.push(`frame ${i + 1}: subheading must be one line`);
    const words = f.headline.replace(/\*/g, '').trim().split(/\s+/).length;
    if (words > 5) warnings.push(`frame ${i + 1}: headline is ${words} words (aim for 5 or fewer)`);
  }
  for (const w of warnings) console.warn(`  ! ${w}`);
  if (problems.length) {
    console.error('Input problems:\n' + problems.map((p) => `  ✗ ${p}`).join('\n'));
    process.exit(1);
  }
  console.log(`✓ ${N} inputs OK (${W}x${H}, opaque)`);
}

// ------------------------------------------------------------ panorama art
// Everything below is drawn in panorama coordinates (N * 1320 wide) and each
// frame shows its own 1320px slice, so waves, glows and ripples run
// continuously from one screenshot into the next.
const PW = N * W;

function wavePaths() {
  // A few overlapping sine lines whose amplitude swells and fades along the
  // panorama, like a voice waveform seen from far away. Band is 600px tall,
  // centred on y=300; position/height scaling come from CSS variables.
  const lines = [
    { amp: 120, len: 900, phase: 0.0 },
    { amp: 90, len: 640, phase: 1.3 },
    { amp: 150, len: 1300, phase: 2.6, accent: true },
    { amp: 60, len: 480, phase: 4.1 },
  ];
  const envelope = (x) => 0.25 + 0.75 * Math.pow(Math.abs(Math.sin((Math.PI * x) / 2200)), 1.4) * (0.7 + 0.3 * Math.sin(x / 640));
  return lines.map(({ amp, len, phase, accent }) => {
    let d = '';
    for (let x = 0; x <= PW; x += 12) {
      const y = 300 + envelope(x + phase * 300) * amp * Math.sin((2 * Math.PI * x) / len + phase);
      d += `${x === 0 ? 'M' : 'L'}${x} ${y.toFixed(1)}`;
    }
    return `<path${accent ? ' class="accent"' : ''} d="${d}"/>`;
  }).join('');
}

function ripples() {
  // Faint concentric rings centred on the seams between frames, so each set
  // is shared by two neighbouring screenshots.
  let out = '';
  for (let k = 1; k < N; k++) {
    const cx = k * W, cy = k % 2 ? 1250 : 2150;
    for (let r = 180; r <= 1000; r += 135) out += `<circle cx="${cx}" cy="${cy}" r="${r}"/>`;
  }
  return out;
}

function glows() {
  const layers = [];
  for (let i = 0; i < N; i++) {
    const x = i * W + W / 2 + (i % 2 ? 260 : -260);
    layers.push(`radial-gradient(circle at ${x}px ${i % 2 ? 640 : 460}px, var(--glow-primary) 0, transparent var(--glow-radius))`);
    if (i % 2 === 0) layers.push(`radial-gradient(circle at ${(i + 1) * W}px 2350px, var(--glow-accent) 0, transparent calc(var(--glow-radius) * 0.7))`);
  }
  return layers.join(',\n      ');
}

// ------------------------------------------------------------------- frames
const escapeHtml = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
const withAccents = (s) => escapeHtml(s).replace(/\*(.+?)\*/g, '<em>$1</em>');
// One <span class="line"> per \n-separated line in captions.json — breaks are
// deliberate, never left to auto-wrap.
const headlineLines = (s) => s.split('\n').map((line) => `<span class="line">${withAccents(line)}</span>`).join('');

// Tiny waveform icon for the pill (bars, drawn in the pill's colour).
const WAVE_ICON = `<svg viewBox="0 0 24 24" aria-hidden="true">${[[2, 9, 6], [7, 5, 14], [12, 2, 20], [17, 6, 12], [22, 9, 6]]
  .map(([x, y, h]) => `<rect x="${x - 1.25}" y="${y}" width="2.5" height="${h}" rx="1.25"/>`).join('')}</svg>`;
const pillHtml = () => (config.pill ? `<div class="pill">${WAVE_ICON}<span>${escapeHtml(config.pill)}</span></div>` : '');

function frameHtml(i, f) {
  const shot = pathToFileURL(join(inputDir, f.file)).href;
  return `<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<title>Frame ${i + 1}</title>
<link rel="stylesheet" href="../theme.css">
<script>
  // preview.html loads frames with ?font=rounded etc. to compare fonts.
  const font = new URLSearchParams(location.search).get('font');
  if (font) document.documentElement.style.setProperty('--font-display', 'var(--font-option-' + font + ')');
</script>
</head><body>
  <div class="panorama" style="width:${PW}px; left:${-i * W}px">
    <div class="glows" style="background:
      ${glows()}"></div>
    <svg class="motif" viewBox="0 0 ${PW} ${H}" preserveAspectRatio="none"><g class="ripples">${ripples()}</g></svg>
    <svg class="waves" width="${PW}" viewBox="0 0 ${PW} 600" preserveAspectRatio="none">${wavePaths()}</svg>
  </div>
  <div class="grain"></div>
  <div class="header">
    ${pillHtml()}
    <h1 class="headline">${headlineLines(f.headline)}</h1>
    ${f.subheading ? `<p class="subheading">${withAccents(f.subheading)}</p>` : ''}
  </div>
  <div class="phone"><img src="${shot}" alt="" decoding="sync" loading="eager"><div class="island"></div></div>
</body></html>`;
}

const frameName = (i, f) => `${String(i + 1).padStart(2, '0')}-${f.file.replace(/^\d+-/, '').replace(/\.png$/, '')}`;

function build() {
  rmSync(BUILD, { recursive: true, force: true });
  mkdirSync(BUILD, { recursive: true });
  frames.forEach((f, i) => writeFileSync(join(BUILD, `${frameName(i, f)}.html`), frameHtml(i, f)));
  writeFileSync(join(ROOT, 'preview.html'), previewHtml());
  console.log(`✓ built ${N} frames → build/, preview → preview.html`);
}

// ------------------------------------------------------------------ preview
function previewHtml() {
  const scale = 0.22, fw = Math.round(W * scale), fh = Math.round(H * scale);
  const tile = (i, f, font = '', label = '') => `
    <figure>
      <div class="tile" style="width:${fw}px;height:${fh}px">
        <iframe src="build/${frameName(i, f)}.html${font ? `?font=${font}` : ''}" width="${W}" height="${H}" style="transform:scale(${scale})" loading="lazy"></iframe>
      </div>
      ${label ? `<figcaption>${label}</figcaption>` : ''}
    </figure>`;
  const fonts = [
    ['system', 'A · SF Pro (system — what the app uses)'],
    ['rounded', 'B · SF Pro Rounded'],
    ['serif', 'C · New York (serif)'],
  ];
  return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>MagicScribe — App Store frames preview</title>
<style>
  body { margin: 0; padding: 32px 40px 60px; background: #0d0d14; color: #e8e8f0; font: 15px/1.5 -apple-system, system-ui, sans-serif; }
  h1 { font-size: 22px; margin: 0 0 4px; } h2 { font-size: 16px; margin: 40px 0 6px; color: #fff; }
  p.note { margin: 0 0 16px; color: #9a9ab0; max-width: 900px; }
  .row { display: flex; gap: 18px; overflow-x: auto; padding-bottom: 12px; }
  .row.seamless { gap: 0; }
  figure { margin: 0; flex: none; } figcaption { margin-top: 8px; font-size: 13px; color: #b8b8cc; max-width: ${fw}px; }
  .tile { overflow: hidden; border-radius: 6px; background: #000; }
  .seamless .tile { border-radius: 0; }
  iframe { border: 0; transform-origin: 0 0; display: block; pointer-events: none; }
  ol { padding-left: 20px; color: #cfcfe0; } li { margin: 4px 0; } li b { color: #fff; } li span { color: #9a9ab0; }
</style></head><body>
  <h1>MagicScribe — App Store frames (exports: ${sizes.map((s) => `${s.width}×${s.height}`).join(", ")})</h1>
  <p class="note">Open in Safari for exact font rendering (exports render with WebKit). Edit <code>captions.json</code> / <code>theme.css</code>, re-run <code>npm run preview</code>, then <code>npm run export</code>.</p>

  <h2>1 · Font options — brand typeface isn't defined in the codebase</h2>
  <p class="note">The iOS app uses Apple's system font throughout; the website uses system font / Arial. Pick one by setting <code>--font-display</code> in theme.css. Exports currently use the theme's value.</p>
  ${fonts.map(([key, label]) => `<div class="row">${tile(0, frames[0], key, label)}${tile(1, frames[1], key)}${tile(2, frames[2], key)}</div>`).join('\n')}

  <h2>2 · All frames as they'll appear in the store (in order)</h2>
  <div class="row">${frames.map((f, i) => tile(i, f, '', `${i + 1}. ${f.file}`)).join('')}</div>

  <h2>3 · Seamless check — frames butted together to show the panorama flowing across</h2>
  <div class="row seamless">${frames.map((f, i) => tile(i, f)).join('')}</div>

  <h2>Captions</h2>
  <ol>${frames.map((f) => `<li><b>${escapeHtml(f.headline.replace(/\*/g, '')).replace(/\n/g, ' / ')}</b> — ${escapeHtml(f.subheading || '')} <span>(${f.file})</span></li>`).join('')}</ol>
</body></html>`;
}

// ------------------------------------------------------------------- export
/** False if the phone's screen area is still the empty bezel colour (screenshot not painted yet). */
function screenshotPainted(path) {
  const img = decodePng(path);
  // An unpainted <img> leaves the bezel's near-black showing through. Real
  // screenshots can be almost all one colour (e.g. a white welcome screen),
  // so test "is it still the dark empty frame", not "is it varied".
  // Sampled proportionally so it works at every export size.
  let dark = 0, total = 0;
  for (let fy = 0.35; fy < 0.97; fy += 0.03) for (let fx = 0.17; fx < 0.83; fx += 0.06) {
    const x = Math.floor(fx * img.width), y = Math.floor(fy * img.height);
    const i = (y * img.width + x) * img.channels;
    if (img.data[i] < 40 && img.data[i + 1] < 40 && img.data[i + 2] < 48) dark++;
    total++;
  }
  return dark / total < 0.9;
}

// Export sizes come from captions.json "sizes". The layout is always designed
// at 1320px wide; other sizes are the same layout zoomed in the browser and
// rendered natively at that resolution (sharp text/vectors, no resampling of
// the finished image). Height is extended or trimmed to the target's exact
// aspect ratio — the phone runs off the bottom edge, so it absorbs the
// fraction-of-a-percent difference.
const sizes = (config.sizes ?? [{ width: W, height: H }]).map(({ width, height }) => ({ width, height }));

async function exportPngs() {
  const { webkit } = await import('playwright');
  const browser = await webkit.launch();
  for (const size of sizes) await exportSize(browser, size);
  await browser.close();
}

async function exportSize(browser, { width, height }) {
  const scale = width / W;
  const dir = join(OUT, `${width}x${height}`);
  mkdirSync(dir, { recursive: true });
  const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: 1 });
  for (const [i, f] of frames.entries()) {
    const name = frameName(i, f);
    await page.goto(pathToFileURL(join(BUILD, `${name}.html`)).href);
    if (scale !== 1 || height / scale !== H) {
      await page.addStyleTag({ content: `html { zoom: ${scale}; } :root { --canvas-h: ${height / scale}px; }` });
    }
    // WebKit can report a large file:// image as loaded before it has been
    // decoded and painted, which captured an empty phone. Wait for load +
    // decode + two frames, then verify the pixels and retry if still blank.
    await page.waitForFunction(() => [...document.images].every((img) => img.complete && img.naturalWidth > 0));
    await page.evaluate(async () => {
      await document.fonts.ready;
      await Promise.all([...document.images].map((img) => img.decode().catch(() => {})));
      await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
    });
    const out = join(dir, `${name}.png`);
    for (let attempt = 1; ; attempt++) {
      await page.screenshot({ path: out, type: 'png' });
      if (screenshotPainted(out)) break;
      if (attempt === 6) throw new Error(`${name}: phone screen still blank after ${attempt} attempts`);
      await page.waitForTimeout(500);
    }
    stripAlpha(out); // App Store Connect rejects screenshots with an alpha channel
    const info = readPngInfo(out);
    if (info.width !== width || info.height !== height || info.colorType !== 2) throw new Error(`${out}: unexpected output ${info.width}x${info.height} type ${info.colorType}`);
    console.log(`✓ ${out}`);
  }
  await page.close();
}

// --------------------------------------------------------------- fit check
// Lines never auto-wrap, so a caption that's too long would run off the
// frame instead of reflowing. Measure every headline line, the subheading
// and the pill in the real renderer, plus the header block's total height
// (it must stay clear of the phone).
async function checkFit() {
  const { webkit } = await import('playwright');
  const browser = await webkit.launch();
  const page = await browser.newPage({ viewport: { width: W, height: H } });
  const problems = [];
  for (const [i, f] of frames.entries()) {
    await page.goto(pathToFileURL(join(BUILD, `${frameName(i, f)}.html`)).href);
    const r = await page.evaluate(async () => {
      await document.fonts.ready;
      const header = document.querySelector('.header');
      const avail = header.clientWidth;
      const w = (el) => (el ? el.getBoundingClientRect().width : 0);
      const content = [...header.children].reduce((sum, el) => {
        const cs = getComputedStyle(el);
        return sum + el.getBoundingClientRect().height + parseFloat(cs.marginTop) + parseFloat(cs.marginBottom);
      }, 0);
      return {
        avail, lines: [...document.querySelectorAll('.headline .line')].map(w),
        sub: w(document.querySelector('.subheading')), pill: w(document.querySelector('.pill')),
        content, room: header.clientHeight,
      };
    });
    r.lines.forEach((lw, n) => { if (lw > r.avail) problems.push(`frame ${i + 1}: headline line ${n + 1} is ${Math.round(lw)}px wide, only ${r.avail}px fits — shorten it or move the \\n`); });
    if (r.sub > r.avail) problems.push(`frame ${i + 1}: subheading is ${Math.round(r.sub)}px wide, only ${r.avail}px fits on one line — shorten it`);
    if (r.pill > r.avail) problems.push(`frame ${i + 1}: pill text is too long`);
    if (r.content > r.room) problems.push(`frame ${i + 1}: header is ${Math.round(r.content)}px tall but only ${r.room}px fits above the phone`);
  }
  await browser.close();
  return problems;
}

const command = process.argv[2] || 'preview';
validate();
build();
const fit = await checkFit();
if (fit.length) {
  console.error('Captions that don\'t fit:\n' + fit.map((p) => `  ✗ ${p}`).join('\n'));
  if (command === 'export') process.exit(1); // never export a frame with clipped text
} else {
  console.log('✓ all captions fit (≤2 headline lines, one-line subheadings)');
}
if (command === 'export') await exportPngs();
else if (command === 'preview' && !process.argv.includes('--no-open')) execFileSync('open', ['-a', 'Safari', join(ROOT, 'preview.html')]);
