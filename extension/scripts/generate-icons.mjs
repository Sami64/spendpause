import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';

const outDir = path.resolve(import.meta.dirname, '../public/icons');
fs.mkdirSync(outDir, { recursive: true });

function crc32(buf) {
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i++) {
    c ^= buf[i];
    for (let k = 0; k < 8; k++) {
      c = (c >>> 1) ^ (0xedb88320 & -(c & 1));
    }
  }
  return (c ^ 0xffffffff) >>> 0;
}

function makeChunk(type, data) {
  const len = Buffer.alloc(4);
  len.writeUInt32BE(data.length, 0);
  const typeBuf = Buffer.from(type, 'ascii');
  const crcBuf = Buffer.alloc(4);
  crcBuf.writeUInt32BE(crc32(Buffer.concat([typeBuf, data])), 0);
  return Buffer.concat([len, typeBuf, data, crcBuf]);
}

function roundedRectContains(x, y, left, top, right, bottom, radius) {
  const nearX = Math.max(left + radius, Math.min(right - radius, x));
  const nearY = Math.max(top + radius, Math.min(bottom - radius, y));
  return Math.hypot(x - nearX, y - nearY) <= radius;
}

function markColor(x, y) {
  if (!roundedRectContains(x, y, 0.035, 0.035, 0.965, 0.965, 0.20)) return null;
  const bubble = Math.hypot(x - 0.688, y - 0.552);
  if (bubble <= 0.212) {
    const pauseBar = y >= 0.45 && y <= 0.654 &&
      ((x >= 0.622 && x <= 0.651) || (x >= 0.724 && x <= 0.753));
    return pauseBar ? [255, 255, 255] : [8, 119, 70];
  }
  if (bubble <= 0.239) return [245, 244, 239];

  if (roundedRectContains(x, y, 0.13, 0.29, 0.79, 0.714, 0.11)) {
    const chip = roundedRectContains(x, y, 0.205, 0.37, 0.365, 0.405, 0.014);
    return chip ? [245, 244, 239] : [10, 34, 40];
  }
  return [245, 244, 239];
}

function createSpendPausePng(size) {
  const pixels = Buffer.alloc(size * size * 4);
  const samples = 4;

  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      const offset = (y * size + x) * 4;
      let coverage = 0;
      const channels = [0, 0, 0];
      for (let sy = 0; sy < samples; sy++) {
        for (let sx = 0; sx < samples; sx++) {
          const color = markColor(
            (x + (sx + 0.5) / samples) / size,
            (y + (sy + 0.5) / samples) / size,
          );
          if (!color) continue;
          for (let channel = 0; channel < 3; channel++) channels[channel] += color[channel];
          coverage++;
        }
      }
      if (!coverage) continue;
      for (let channel = 0; channel < 3; channel++) {
        pixels[offset + channel] = Math.round(channels[channel] / coverage);
      }
      pixels[offset + 3] = Math.round(255 * coverage / (samples * samples));
    }
  }

  const raw = Buffer.alloc(size * (size * 4 + 1));
  for (let y = 0; y < size; y++) {
    raw[y * (size * 4 + 1)] = 0; // filter type 0
    pixels.copy(raw, y * (size * 4 + 1) + 1, y * size * 4, (y + 1) * size * 4);
  }

  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(size, 0);
  ihdr.writeUInt32BE(size, 4);
  ihdr[8] = 8; // bit depth
  ihdr[9] = 6; // RGBA
  ihdr[10] = 0;
  ihdr[11] = 0;
  ihdr[12] = 0;

  const signature = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]);
  const compressed = zlib.deflateSync(raw);

  return Buffer.concat([
    signature,
    makeChunk('IHDR', ihdr),
    makeChunk('IDAT', compressed),
    makeChunk('IEND', Buffer.alloc(0)),
  ]);
}

for (const size of [16, 48, 128]) {
  const outPath = path.join(outDir, `icon-${size}.png`);
  fs.writeFileSync(outPath, createSpendPausePng(size));
  console.log(`Generated ${outPath} (${size}x${size})`);
}
