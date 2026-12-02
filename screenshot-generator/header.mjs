// App Store "Header and Search Results" artwork — 5244x2950 (16:9), one
// universal image that survives 21:9 and 3:2 crops.
//
//   npm run header    render all phrase options + crop previews, open header-preview.html
//
// Settings: header.json. Look: header.css (brand values come from theme.css).
// Writes only to out/header/ — never touches the screenshot exports.
import { mkdirSync, writeFileSync, readFileSync, existsSync, copyFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { homedir } from 'node:os';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { execFileSync } from 'node:child_process';
import { readPngInfo, stripAlpha, decodePng } from './lib/png.mjs';

const ROOT = dirname(fileURLToPath(import.meta.url));
const CW = 5244, CH = 2950;
const OUT = join(ROOT, 'out', 'header');
const BUILD = join(ROOT, 'build', 'header');

// Crops the App Store applies on different devices (centred).
const CROPS = {
  '21x9': { x: 0, y: Math.round((CH - (CW * 9) / 21) / 2), w: CW, h: Math.round((CW * 9) / 21) },
  '3x2': { x: Math.round((CW - (CH * 3) / 2) / 2), y: 0, w: Math.round((CH * 3) / 2), h: CH },
};
// Everything important must sit inside both crops, plus breathing room.
const SAFE_MARGIN = 80;
const SAFE = {
  left: CROPS['3x2'].x + SAFE_MARGIN, right: CROPS['3x2'].x + CROPS['3x2'].w - SAFE_MARGIN,
  top: CROPS['21x9'].y + SAFE_MARGIN, bottom: CROPS['21x9'].y + CROPS['21x9'].h - SAFE_MARGIN,
};

const config = JSON.parse(readFileSync(join(ROOT, 'header.json'), 'utf8'));
const shotsDir = resolve(JSON.parse(readFileSync(join(ROOT, 'captions.json'), 'utf8')).inputDir.replace(/^~/, homedir()));
const shot = join(shotsDir, config.screenshot);

// ----------------------------------------------------------------- geometry
// Mirrors header.css (screen width 720, bezel 13, top 800) so the waves can
// converge exactly onto the text lines that emerge on the other side.
const SCREEN_W = 720, BEZEL = 13, PHONE_TOP = 800;
const PHONE_W = SCREEN_W + 2 * BEZEL;
const PHONE_H = (SCREEN_W * 2868) / 1320 + 2 * BEZEL;
const PHONE_LEFT = CW / 2 - PHONE_W / 2, PHONE_RIGHT = CW / 2 + PHONE_W / 2;
const DOC_LEFT = PHONE_RIGHT - 30;          // text emerges from behind the phone's right edge
const TEXT_X = 150;                         // first glyph, inside the fade-in
const LINE_Y = [1255, 1405, 1500, 1625, 1720]; // heading, 2 paragraphs, 2 bullets

function wavePaths() {
  // Voice comes in from the left as loose sine waves, swells, then each line
  // straightens onto the height of one text line as it reaches the phone.
  const start = 560, end = PHONE_LEFT + 160, settleFrom = PHONE_LEFT - 640;
  const centre = 1490;
  const smooth = (a, b, x) => { const t = Math.min(1, Math.max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t); };
  const specs = [
    { amp: 210, len: 520, phase: 0.2 }, { amp: 150, len: 380, phase: 1.7 },
    { amp: 240, len: 690, phase: 3.1, accent: true }, { amp: 120, len: 300, phase: 4.4 }, { amp: 180, len: 450, phase: 5.6 },
  ];
  return specs.map(({ amp, len, phase, accent }, j) => {
    let d = '';
    for (let x = start; x <= end; x += 8) {
      const swell = smooth(start, start + 700, x) * (0.75 + 0.25 * Math.sin(x / 210 + j));
      const wave = centre + swell * amp * Math.sin((2 * Math.PI * x) / len + phase);
      const s = smooth(settleFrom, PHONE_LEFT - 40, x);
      d += `${x === start ? 'M' : 'L'}${x} ${(wave * (1 - s) + LINE_Y[j] * s).toFixed(1)}`;
    }
    return `<path${accent ? ' class="accent"' : ''} d="${d}"/>`;
  }).join('');
}

// ------------------------------------------------------------------- frame
const esc = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
const phraseHtml = (s) => esc(s).replace(/\*(.+?)\*/g, '<em>$1</em>');
const docInline = (s) => esc(s).replace(/\*\*(.+?)\*\*/g, '<b>$1</b>');

function headerHtml(phrase) {
  const { heading, lines } = config.documentText;
  const doc = [`<div class="h" style="top:${LINE_Y[0]}px;left:${TEXT_X}px">${esc(heading)}</div>`,
    ...lines.map((l, k) => `<div class="p" style="top:${LINE_Y[k + 1]}px;left:${TEXT_X}px">${docInline(l)}</div>`)].join('');
  const guide = (c, color) => `<div style="left:${c.x}px;top:${c.y}px;width:${c.w}px;height:${c.h}px;border-color:${color}"></div>`;
  return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>MagicScribe header</title>
<link rel="stylesheet" href="../../header.css">
<script>if (location.search.includes('guides')) document.documentElement.classList.add('show-guides');</script>
</head><body>
  <div class="hd-bg"></div>
  <svg class="hd-waves" viewBox="0 0 ${CW} ${CH}" style="-webkit-mask-image:linear-gradient(90deg,transparent 480px,#000 1200px);mask-image:linear-gradient(90deg,transparent 480px,#000 1200px)">${wavePaths()}</svg>
  <div class="hd-doc" style="left:${DOC_LEFT}px;top:0;width:1720px;height:${CH}px">${doc}</div>
  <div class="grain"></div>
  <div class="hd-phone"><img src="${pathToFileURL(shot).href}" alt="" decoding="sync"><div class="island"></div></div>
  <div class="hd-phrase"><span>${phraseHtml(phrase)}</span></div>
  <div class="hd-guides">${guide(CROPS['21x9'], 'rgba(255,90,90,.9)')}${guide(CROPS['3x2'], 'rgba(90,200,255,.9)')}</div>
</body></html>`;
}

// -------------------------------------------------------------- validation
function validate() {
  const problems = [];
  if (!existsSync(shot)) problems.push(`screenshot ${config.screenshot} not found in ${shotsDir}`);
  config.phrases.forEach((p, i) => {
    const words = p.replace(/\*/g, '').trim().split(/\s+/).length;
    if (words > 5) problems.push(`phrase ${i + 1} is ${words} words — max 5`);
    if ((p.match(/\*[^*]+\*/g) || []).length > 2) problems.push(`phrase ${i + 1} has more than 2 highlights`);
    if (/\$|€|£|https?:|www\.|\.com|©|®|™/i.test(p)) problems.push(`phrase ${i + 1} contains a price, URL or trademark symbol`);
  });
  if (!(config.chosen >= 1 && config.chosen <= config.phrases.length)) problems.push(`"chosen" must be 1–${config.phrases.length}`);
  if (problems.length) { console.error(problems.map((p) => `  ✗ ${p}`).join('\n')); process.exit(1); }
}

/** Phone, phrase and the motif's key region must all sit inside both crops. */
async function checkSafeZone(page, n) {
  const boxes = await page.evaluate(() => {
    const r = (sel) => { const b = document.querySelector(sel).getBoundingClientRect(); return { left: b.left, right: b.right, top: b.top, bottom: b.bottom }; };
    const textRects = [...document.querySelectorAll('.hd-doc .h, .hd-doc .p')].map((el) => el.getBoundingClientRect());
    return {
      phone: r('.hd-phone'), phrase: r('.hd-phrase span'),
      text: { left: Math.min(...textRects.map((b) => b.left)), right: Math.max(...textRects.map((b) => b.right)), top: Math.min(...textRects.map((b) => b.top)), bottom: Math.max(...textRects.map((b) => b.bottom)) },
    };
  });
  const out = [];
  for (const [name, b] of Object.entries(boxes)) {
    if (b.left < SAFE.left || b.right > SAFE.right || b.top < SAFE.top || b.bottom > SAFE.bottom) {
      out.push(`option ${n}: ${name} (${[b.left, b.top, b.right, b.bottom].map(Math.round).join(', ')}) leaves the crop-safe zone (${[SAFE.left, SAFE.top, SAFE.right, SAFE.bottom].join(', ')})`);
    }
  }
  return out;
}

function phonePainted(path) {
  const img = decodePng(path);
  let dark = 0, total = 0;
  for (let y = PHONE_TOP + 300; y < PHONE_TOP + PHONE_H - 100; y += 60) for (let x = PHONE_LEFT + 60; x < PHONE_RIGHT - 60; x += 60) {
    const i = (y * img.width + x) * img.channels;
    if (img.data[i] < 40 && img.data[i + 1] < 40 && img.data[i + 2] < 48) dark++;
    total++;
  }
  return dark / total < 0.9;
}

// ----------------------------------------------------------------- render
async function render() {
  const { webkit } = await import('playwright');
  mkdirSync(BUILD, { recursive: true });
  mkdirSync(join(OUT, 'crops'), { recursive: true });
  const browser = await webkit.launch();
  const page = await browser.newPage({ viewport: { width: CW, height: CH }, deviceScaleFactor: 1 });
  const problems = [];
  for (const [i, phrase] of config.phrases.entries()) {
    const n = i + 1, html = join(BUILD, `option-${n}.html`);
    writeFileSync(html, headerHtml(phrase));
    await page.goto(pathToFileURL(html).href);
    await page.waitForFunction(() => [...document.images].every((img) => img.complete && img.naturalWidth > 0));
    await page.evaluate(async () => {
      await document.fonts.ready;
      await Promise.all([...document.images].map((img) => img.decode().catch(() => {})));
      await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
    });
    problems.push(...(await checkSafeZone(page, n)));
    const file = join(OUT, `header-option-${n}.png`);
    for (let attempt = 1; ; attempt++) {
      await page.screenshot({ path: file, type: 'png' });
      if (phonePainted(file)) break;
      if (attempt === 6) throw new Error(`option ${n}: phone screen still blank`);
      await page.waitForTimeout(500);
    }
    stripAlpha(file);
    const info = readPngInfo(file);
    if (info.width !== CW || info.height !== CH || info.colorType !== 2) throw new Error(`${file}: unexpected ${info.width}x${info.height} type ${info.colorType}`);
    for (const [name, c] of Object.entries(CROPS)) {
      const cropFile = join(OUT, 'crops', `option-${n}-${name}.png`);
      await page.screenshot({ path: cropFile, type: 'png', clip: { x: c.x, y: c.y, width: c.w, height: c.h } });
      stripAlpha(cropFile);
    }
    console.log(`✓ out/header/header-option-${n}.png  (+ 21:9 and 3:2 crops)`);
  }
  await browser.close();
  if (problems.length) {
    console.error('Safe-zone problems:\n' + problems.map((p) => `  ✗ ${p}`).join('\n'));
    process.exit(1);
  }
  console.log('✓ phone, phrase and motif text sit inside the 21:9 and 3:2 crops on every option');
  copyFileSync(join(OUT, `header-option-${config.chosen}.png`), join(OUT, 'header.png'));
  console.log(`✓ out/header/header.png = option ${config.chosen} (set "chosen" in header.json)`);
}

// ----------------------------------------------------------------- preview
function preview() {
  const opts = config.phrases.map((p, i) => {
    const n = i + 1;
    return `<section>
      <h2>Option ${n}: <span class="phrase">${phraseHtml(p)}</span>${n === config.chosen ? ' <small>(current header.png)</small>' : ''}</h2>
      <div class="full"><img src="out/header/header-option-${n}.png"><div class="g g219" style="top:${(CROPS['21x9'].y / CH) * 100}%;height:${(CROPS['21x9'].h / CH) * 100}%"></div><div class="g g32" style="left:${(CROPS['3x2'].x / CW) * 100}%;width:${(CROPS['3x2'].w / CW) * 100}%"></div></div>
      <div class="crops">
        <figure><img src="out/header/crops/option-${n}-21x9.png"><figcaption>21:9 crop</figcaption></figure>
        <figure><img src="out/header/crops/option-${n}-3x2.png"><figcaption>3:2 crop</figcaption></figure>
        <figure class="on light"><img src="out/header/header-option-${n}.png"><figcaption>on a light App Store page</figcaption></figure>
        <figure class="on dark"><img src="out/header/header-option-${n}.png"><figcaption>on a dark App Store page</figcaption></figure>
      </div>
    </section>`;
  }).join('');
  writeFileSync(join(ROOT, 'header-preview.html'), `<!doctype html><html><head><meta charset="utf-8"><title>MagicScribe header preview</title>
<style>
  body { margin: 0; padding: 32px 40px 60px; background: #0d0d14; color: #e8e8f0; font: 15px/1.5 -apple-system, system-ui, sans-serif; }
  h1 { font-size: 22px; margin: 0 0 4px; } h2 { font-size: 17px; margin: 40px 0 12px; } h2 small { color: #9a9ab0; font-weight: 400; }
  .phrase em { font-style: normal; color: #F6C752; } p { color: #9a9ab0; margin: 0 0 8px; max-width: 980px; }
  .full { position: relative; width: 1040px; } .full img { width: 100%; display: block; border-radius: 6px; }
  .g { position: absolute; pointer-events: none; } .g219 { left: 0; right: 0; border-top: 2px dashed #ff6b6b; border-bottom: 2px dashed #ff6b6b; }
  .g32 { top: 0; bottom: 0; border-left: 2px dashed #5ac8ff; border-right: 2px dashed #5ac8ff; }
  .crops { display: flex; gap: 16px; margin-top: 14px; flex-wrap: wrap; align-items: flex-end; }
  figure { margin: 0; } figure img { height: 170px; display: block; border-radius: 4px; } figcaption { font-size: 12px; color: #9a9ab0; margin-top: 4px; }
  .on { padding: 22px; border-radius: 10px; } .on img { height: 126px; border-radius: 10px; }
  .light { background: #f2f2f7; } .light figcaption { color: #555; } .dark { background: #000; }
</style></head><body>
  <h1>MagicScribe — App Store header (5244×2950)</h1>
  <p>Dashed lines show the crops: <span style="color:#ff6b6b">red = 21:9</span> (top/bottom trimmed), <span style="color:#5ac8ff">blue = 3:2</span> (sides trimmed). Pick a phrase by setting <code>"chosen"</code> in header.json, then re-run <code>npm run header</code> — the pick is copied to <code>out/header/header.png</code>.</p>
  ${opts}
</body></html>`);
}

validate();
await render();
preview();
if (!process.argv.includes('--no-open')) execFileSync('open', ['-a', 'Safari', join(ROOT, 'header-preview.html')]);
