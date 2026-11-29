// Minimal PNG reader/writer (8-bit RGB/RGBA only) — enough to:
//  - check input screenshots' real size and whether any pixel is transparent
//  - strip the alpha channel from exported PNGs (App Store Connect rejects
//    screenshots containing an alpha channel; browsers always write RGBA).
import { readFileSync, writeFileSync } from 'node:fs';
import { inflateSync, deflateSync, crc32 } from 'node:zlib';

const SIGNATURE = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]);

export function readPngInfo(path) {
  const buf = readFileSync(path);
  if (!buf.subarray(0, 8).equals(SIGNATURE)) throw new Error(`${path} is not a PNG`);
  return {
    width: buf.readUInt32BE(16),
    height: buf.readUInt32BE(20),
    bitDepth: buf[24],
    colorType: buf[25], // 2 = RGB, 6 = RGBA
  };
}

export function decodePng(path) {
  const buf = readFileSync(path);
  const info = readPngInfo(path);
  if (info.bitDepth !== 8 || (info.colorType !== 2 && info.colorType !== 6)) {
    throw new Error(`${path}: only 8-bit RGB/RGBA PNGs are supported (got depth ${info.bitDepth}, type ${info.colorType})`);
  }
  const idat = [];
  for (let off = 8; off < buf.length; ) {
    const len = buf.readUInt32BE(off);
    const type = buf.toString('latin1', off + 4, off + 8);
    if (type === 'IDAT') idat.push(buf.subarray(off + 8, off + 8 + len));
    off += 12 + len;
  }
  const raw = inflateSync(Buffer.concat(idat));
  const channels = info.colorType === 6 ? 4 : 3;
  const stride = info.width * channels;
  const out = Buffer.alloc(stride * info.height);
  for (let y = 0; y < info.height; y++) {
    const filter = raw[y * (stride + 1)];
    const src = y * (stride + 1) + 1;
    const dst = y * stride;
    for (let x = 0; x < stride; x++) {
      const a = x >= channels ? out[dst + x - channels] : 0;
      const b = y > 0 ? out[dst + x - stride] : 0;
      const c = x >= channels && y > 0 ? out[dst + x - stride - channels] : 0;
      let v = raw[src + x];
      if (filter === 1) v += a;
      else if (filter === 2) v += b;
      else if (filter === 3) v += (a + b) >> 1;
      else if (filter === 4) {
        const p = a + b - c, pa = Math.abs(p - a), pb = Math.abs(p - b), pc = Math.abs(p - c);
        v += pa <= pb && pa <= pc ? a : pb <= pc ? b : c;
      }
      out[dst + x] = v & 0xff;
    }
  }
  return { ...info, channels, data: out };
}

/** Lowest alpha value in the image (255 = fully opaque; RGB images return 255). */
export function minAlpha(path) {
  const img = decodePng(path);
  if (img.channels === 3) return 255;
  let min = 255;
  for (let i = 3; i < img.data.length; i += 4) if (img.data[i] < min) min = img.data[i];
  return min;
}

function chunk(type, data) {
  const head = Buffer.alloc(8);
  head.writeUInt32BE(data.length, 0);
  head.write(type, 4, 'latin1');
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc32(Buffer.concat([head.subarray(4), data])) >>> 0, 0);
  return Buffer.concat([head, data, crc]);
}

/** Rewrites a PNG in place as 8-bit RGB (alpha dropped). */
export function stripAlpha(path) {
  const img = decodePng(path);
  if (img.channels === 3) return;
  const stride = img.width * 3;
  const raw = Buffer.alloc((stride + 1) * img.height);
  for (let y = 0; y < img.height; y++) {
    raw[y * (stride + 1)] = 0; // filter: none
    for (let x = 0; x < img.width; x++) {
      const s = (y * img.width + x) * 4, d = y * (stride + 1) + 1 + x * 3;
      raw[d] = img.data[s]; raw[d + 1] = img.data[s + 1]; raw[d + 2] = img.data[s + 2];
    }
  }
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(img.width, 0);
  ihdr.writeUInt32BE(img.height, 4);
  ihdr[8] = 8; ihdr[9] = 2; ihdr[10] = 0; ihdr[11] = 0; ihdr[12] = 0;
  writeFileSync(path, Buffer.concat([
    SIGNATURE, chunk('IHDR', ihdr), chunk('IDAT', deflateSync(raw, { level: 9 })), chunk('IEND', Buffer.alloc(0)),
  ]));
}
