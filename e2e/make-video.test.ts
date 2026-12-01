// Writes a fake classroom camera feed (Y4M) for Chromium's fake webcam.
// Six students: cards 1-5 held up with answers A B C A D, card 6 not shown.
import { it } from 'vitest';
import { openSync, writeSync, closeSync } from 'node:fs';
import { renderScene, type CardPlacement } from '../test/render';
import { DEFAULT_FAMILY } from '../src/codes';
import { marginCellsFor, CARD_SIZES } from '../src/card-layout';

it.skipIf(!process.env.MAKE_VIDEO)('make fake camera video', () => {
  const W = 960, H = 540, FPS = 10, FRAMES = 40;
  const answers = [0, 1, 2, 0, 3];
  const fd = openSync(process.env.MAKE_VIDEO!, 'w');
  writeSync(fd, `YUV4MPEG2 W${W} H${H} F${FPS}:1 Ip A1:1 C420jpeg\n`);
  const chroma = Buffer.alloc((W / 2) * (H / 2) * 2, 128);
  for (let f = 0; f < FRAMES; f++) {
    const cards: CardPlacement[] = answers.map((answer, i) => ({
      card: i + 1,
      answer,
      cx: 130 + i * 175 + Math.sin(f / 6 + i) * 4,
      cy: 200 + (i % 2) * 150 + Math.cos(f / 5 + i) * 3,
      codePx: 62 - (i % 2) * 12,
      tilt: Math.sin(f / 8 + i * 2) * 6 + (i - 2) * 4,
      keystone: 0.04,
    }));
    const img = renderScene(W, H, cards, {
      seed: 1000 + f,
      family: DEFAULT_FAMILY,
      style: 'rounded',
      margin: marginCellsFor(CARD_SIZES.standard.cm),
      blurSigma: 0.8,
      noise: 5,
      gradient: 0.25,
      clutter: 8,
    });
    writeSync(fd, 'FRAME\n');
    writeSync(fd, Buffer.from(img.buffer, img.byteOffset, img.byteLength));
    writeSync(fd, chroma);
  }
  closeSync(fd);
}, 600_000);
