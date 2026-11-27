import { readFileSync, writeFileSync } from "node:fs";
import pixelmatch from "pixelmatch";
import { PNG } from "pngjs";
import { clipToRender, type Rect, type RGBA } from "./compare";

export type Image = { width: number; height: number; data: Uint8Array };

export function readPng(path: string): Image {
  return PNG.sync.read(readFileSync(path));
}

export function pixel(image: Image, x: number, y: number): RGBA {
  const offset = (y * image.width + x) * 4;
  return [image.data[offset], image.data[offset + 1], image.data[offset + 2], image.data[offset + 3]];
}

/** Pixel bounds of `rect` (points) at `scale`, shifted by `offset` pixels and clipped to the image. */
function pixelBounds(image: Image, rect: Rect, scale: number, offset = { x: 0, y: 0 }): Bounds {
  const left = Math.max(0, Math.round(rect.x * scale) + offset.x);
  const top = Math.max(0, Math.round(rect.y * scale) + offset.y);
  const right = Math.min(image.width, Math.round((rect.x + rect.width) * scale) + offset.x);
  const bottom = Math.min(image.height, Math.round((rect.y + rect.height) * scale) + offset.y);
  return { left, top, right, bottom };
}

type Bounds = { left: number; top: number; right: number; bottom: number };

function mostCommon(image: Image, area: Bounds, hole?: Bounds): RGBA | undefined {
  const counts = new Map<number, number>();
  let best: number | undefined;
  for (let y = area.top; y < area.bottom; y++) {
    for (let x = area.left; x < area.right; x++) {
      if (hole && x >= hole.left && x < hole.right && y >= hole.top && y < hole.bottom) continue;
      const [r, g, b] = pixel(image, x, y);
      const key = ((r << 16) | (g << 8) | b) >>> 0;
      const count = (counts.get(key) ?? 0) + 1;
      counts.set(key, count);
      if (best === undefined || count > (counts.get(best) ?? 0)) best = key;
    }
  }
  return best === undefined ? undefined : [(best >> 16) & 255, (best >> 8) & 255, best & 255, 255];
}

/** The most common colour in the 2 px ring just outside `rect`: what the node is drawn on. */
function surrounding(image: Image, rect: Rect, scale: number, offset?: { x: number; y: number }): RGBA | undefined {
  const inner = pixelBounds(image, rect, scale, offset);
  const ring = { x: rect.x - 2 / scale, y: rect.y - 2 / scale, width: rect.width + 4 / scale, height: rect.height + 4 / scale };
  return mostCommon(image, pixelBounds(image, ring, scale, offset), inner) ?? mostCommon(image, inner);
}

/** Minimum summed RGB distance from the background for a pixel to count as glyph ink rather than noise. */
const inkThreshold = 24;

/**
 * The glyph colour in `rect`: the pixel farthest from the colour around it. At 2x, glyph stems cover whole pixels,
 * so that pixel carries the unblended text or icon colour. Undefined when nothing is drawn there.
 */
export function ink(image: Image, rect: Rect, scale: number, offset?: { x: number; y: number }): RGBA | undefined {
  const background = surrounding(image, rect, scale, offset);
  if (!background) return undefined;
  const { left, top, right, bottom } = pixelBounds(image, rect, scale, offset);
  let best: RGBA | undefined;
  let bestDistance = inkThreshold;
  for (let y = top; y < bottom; y++) {
    for (let x = left; x < right; x++) {
      const color = pixel(image, x, y);
      const distance = Math.abs(color[0] - background[0]) + Math.abs(color[1] - background[1]) + Math.abs(color[2] - background[2]);
      if (distance > bestDistance) [best, bestDistance] = [color, distance];
    }
  }
  return best;
}

/** Top-left of the opaque window inside a pen.dev export, which pads the frame for its drop shadow. */
export function opaqueOrigin(image: Image) {
  let left = image.width, top = image.height;
  for (let y = 0; y < image.height; y++) {
    for (let x = 0; x < image.width; x++) {
      if (image.data[(y * image.width + x) * 4 + 3] === 255) {
        if (x < left) left = x;
        if (y < top) top = y;
      }
    }
  }
  return { x: left, y: top };
}

/**
 * Diffs `rect` of both images with pixelmatch, writes the diff PNG and returns the mismatched share in percent.
 * Returns undefined, and writes nothing, when `rect` lies outside the app render.
 */
export function diffRegion(
  mock: Image, mockOffset: { x: number; y: number }, app: Image, rect: Rect, scale: number, output: string,
) {
  const visible = clipToRender(rect, { width: app.width / scale, height: app.height / scale });
  if (!visible) return undefined;
  const appBounds = pixelBounds(app, visible, scale);
  const width = appBounds.right - appBounds.left;
  const height = appBounds.bottom - appBounds.top;
  const crop = (image: Image, left: number, top: number) => {
    const data = new Uint8Array(width * height * 4);
    for (let y = 0; y < height; y++) {
      const sourceY = top + y;
      if (sourceY < 0 || sourceY >= image.height) continue;
      for (let x = 0; x < width; x++) {
        const sourceX = left + x;
        if (sourceX < 0 || sourceX >= image.width) continue;
        const from = (sourceY * image.width + sourceX) * 4;
        data.set(image.data.subarray(from, from + 4), (y * width + x) * 4);
      }
    }
    return data;
  };
  const expected = crop(mock, appBounds.left + mockOffset.x, appBounds.top + mockOffset.y);
  const actual = crop(app, appBounds.left, appBounds.top);
  const diff = new PNG({ width, height });
  const mismatched = pixelmatch(expected, actual, diff.data, width, height, { threshold: 0.1 });
  writeFileSync(output, PNG.sync.write(diff));
  return (100 * mismatched) / (width * height);
}
